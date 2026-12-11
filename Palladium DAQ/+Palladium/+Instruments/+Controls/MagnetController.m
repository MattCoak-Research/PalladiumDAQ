classdef MagnetController < Palladium.Core.InstrumentControlBase
    %MagnetController - Logic controller add-on object to be added on to an
    %Instrument object, where it will handle the logic of controlling a
    %superconducting magnet - an Oxford Mercury IPS120 or MercuryiPS.
    %
    %Needed from the instrument: SetState_Hold, SetState_RampToZero,
    %SetState_RampToSetPoint, SetRampRate_TeslaMin(Tmin), SetTargetField(T)
    %and GatherStatusStructForControlPanel.
    %
    %Optional, for a magnet with a persistent switch: the instrument has a
    %property HasPersistentSwitch (true if fitted) and a method
    %SetSwitchHeater(turnOn). A heater row is then added under the panel,
    %with On and Off buttons, the heater state and the magnet (persistent)
    %field, which the status struct gives as SwitchHeaterOn and
    %MagnetField_T. An instrument can also have a property FieldLimits_T,
    %the allowed range of the target field.

    %% Properties (Public)
    properties (Access = public)
        %Replaces the confirmation dialog, for tests: called as ConfirmFcn(message, title), returns true to go ahead. Empty = show the dialog
        ConfirmFcn = [];
    end

    %% Properties (Private)
    properties (Access = private)
        CountdownEnd = NaT;         %When the switch finishes opening or closing, during the countdown
        CountdownTimer = [];        %Timer ticking the countdown, while the switch is opening or closing
        CountdownWhat = "";         %"opening" or "closing", during the countdown
        HeaterOffButton = [];       %Button: turn the switch heater off
        HeaterOnButton = [];        %Button: turn the switch heater on
        HeaterStateLabel = [];      %Label showing the heater state
        LastStatus = struct();      %Status struct from the last UpdateData
        MagnetFieldLabel = [];      %Label showing the magnet (persistent) field
    end

    %% Constructor
    methods
        function this = MagnetController()
        end
    end

    %% Methods (Public)
    methods (Access = public)

        function CreateInstrumentControlGUI(this, controller, tab, instrRef)
            %Create grid and the magnet panel and position them in the
            %tab. A heater row is added if the instrument has a persistent
            %switch.
            hasSwitch = this.InstrumentHasSwitch(instrRef);
            if hasSwitch
                rowHeights = {10, '1x', 44, 10};
            else
                rowHeights = {10, '1x', 10};
            end
            grid = uigridlayout(tab, "ColumnWidth", {'fit', '1x'}, "RowHeight", rowHeights, 'RowSpacing', 2);

            %Create the App Designer custom GUI component and add it to the grid
            comp = Palladium.Instruments.Controls.MagnetControlPanel(grid);
            this.GUIView = comp;
            comp.Layout.Row = 2;
            comp.Layout.Column = 1;
            this.GUIView.SetName(instrRef.Name + " - Magnet Control");

            %Make a specific reference in the Instrument Class
            this.Instrument = instrRef;

            %The instrument's own field limits, if it has them
            if isprop(instrRef, "FieldLimits_T")
                comp.SetSetpointLimits(instrRef.FieldLimits_T);
            end

            if hasSwitch
                this.CreateHeaterRow(grid);
            end

            %Add a plotter as well underneath
            plotter = controller.AddNewPlotter(grid, Size="Medium");
            plotter.Layout.Row = 2;
            plotter.Layout.Column = 2;

            %Set default displayed axes for the plotter
            plotter.SetDefaultXAxis("Time (mins)");

            %Subscribe to events
            this.AddGuardedListener(comp, 'HoldCommandGiven', @(src,evnt)this.HoldCommandGiven(src,evnt));
            this.AddGuardedListener(comp, 'RampToZeroCommandGiven', @(src,evnt)this.RampToZeroCommandGiven(src,evnt));
            this.AddGuardedListener(comp, 'ToSetPointCommandGiven', @(src,evnt)this.ToSetPointCommandGiven(src,evnt));
            this.AddGuardedListener(comp, 'RampRateChanged', @(src,evnt)this.RampRateChanged(src,evnt));
            this.AddGuardedListener(comp, 'SetPointChanged', @(src,evnt)this.SetPointChanged(src,evnt));
        end

        function delete(this)
            %Stop the countdown timer
            this.StopCountdown();
        end

        function HoldCommandGiven(this, ~, ~)
            %Pass event-triggered function call through to the Instrument
            this.Instrument.SetState_Hold();
        end

        function RampRateChanged(this, ~, eventData)
            %Pass event-triggered function call through to the Instrument
            rampRate_Tmin = eventData.Value;
            this.Instrument.SetRampRate_TeslaMin(rampRate_Tmin);
        end

        function RampToZeroCommandGiven(this, ~, ~)
            %Pass event-triggered function call through to the Instrument, unless the switch is opening or closing
            this.ErrorIfSwitching();
            this.Instrument.SetState_RampToZero();
        end

        function RemoveControl(this, ~)
            %Stop the countdown and delete GUI objects
            this.StopCountdown();
            delete(this.GUIView);
            this.GUIView = [];
        end

        function SetPointChanged(this, ~, eventData)
            %Pass event-triggered function call through to the Instrument
            setPoint_T = eventData.Value;
            this.Instrument.SetTargetField(setPoint_T);
        end

        function SetSwitchHeater(this, turnOn)
            %Turn the persistent switch heater on or off, as the heater buttons do.
            %Turning it off is refused while the field is ramping. The
            %instrument itself refuses to turn it on unless the supply's
            %output matches the magnet current. Afterwards the heater
            %buttons are disabled, and To Set Point and To Zero refused,
            %while the switch opens or closes (the instrument's
            %GetSwitchTimes_s), with a countdown shown. Hold still works
            %
            %Inputs:
            %   turnOn - true to turn on (switch open), false to turn off

            arguments
                this
                turnOn (1,1) logical;
            end

            if ~turnOn && this.IsRamping()
                error("MagnetController:HeaterOffWhileRamping", "%s", "The switch heater cannot be turned off while the field is ramping. Hold first, and wait for the field to settle.");
            end

            this.ErrorIfSwitching();
            this.Instrument.SetSwitchHeater(turnOn);

            %Note the new state, so the status read below is not taken for a front-panel change
            this.LastStatus.SwitchHeaterOn = turnOn;

            %Show the new state straight away, then count down the switch time
            this.RefreshStatus();
            if ismethod(this.Instrument, "GetSwitchTimes_s")
                times = this.Instrument.GetSwitchTimes_s();
                if turnOn
                    this.StartCountdown(times.On, "opening");
                else
                    this.StartCountdown(times.Off, "closing");
                end
            end
        end

        function ToSetPointCommandGiven(this, ~, ~)
            %Pass event-triggered function call through to the Instrument, after a confirmation if the heater is off and the target differs from the magnet's field. Refused while the switch is opening or closing
            this.ErrorIfSwitching();
            if this.WouldRampLeadsOnly()
                msg = "The switch heater is off, so this ramps the power supply's output, not the field in the magnet. " + ...
                    "The magnet stays persistent at " + string(this.LastStatus.MagnetField_T) + " T. " + ...
                    "To change the field, turn the heater on first. Ramp the output anyway?";
                if ~this.Confirm(msg, "Switch heater is off")
                    return;
                end
            end
            this.Instrument.SetState_RampToSetPoint();
        end

        function Update(~)
            %Do nothing - wait for UpdateData which happens after the
            %Measure command
        end

        function UpdateData(this, ~, ~)
            this.RefreshStatus();
        end

        function UpdateDisplayedStatus(this, statusStruct)
            %Show a status struct. If the heater state differs from the last one without a command from here (switched on the supply's front panel), the switch-time countdown starts as for a button press
            this.DetectFrontPanelHeaterChange(statusStruct);
            this.LastStatus = statusStruct;
            this.GUIView.UpdateDisplayedStatus(statusStruct);
            this.UpdateHeaterRow(statusStruct);
        end

    end

    %% Methods (Private)
    methods (Access = private)

        function tf = Confirm(this, message, title)
            %Ask the user to confirm, with ConfirmFcn if set, else a dialog on the control's figure (Cancel by default).
            if ~isempty(this.ConfirmFcn)
                tf = this.ConfirmFcn(message, title);
                return;
            end

            fig = Palladium.Utilities.GUIUtils.FindUIFigure(this.GUIView);
            if isempty(fig)
                tf = true;
                return;
            end
            choice = uiconfirm(fig, message, title, "Options", ["Ramp anyway", "Cancel"], "DefaultOption", 2, "CancelOption", 2, "Icon", "warning");
            tf = string(choice) == "Ramp anyway";
        end

        function CreateHeaterRow(this, grid)
            %Build the switch heater row (grid row 3, under the panel).

            row = uigridlayout(grid, [1 6], "ColumnWidth", {'fit', 150, 90, 90, 'fit', '1x'}, "RowHeight", {'1x'}, "Padding", [10 2 10 2]);
            row.Layout.Row = 3;
            row.Layout.Column = 1;

            lbl = uilabel(row, "Text", "Switch heater:", "FontName", "Georgia", "FontSize", 16, "FontWeight", "bold");
            lbl.Layout.Column = 1;

            this.HeaterStateLabel = uilabel(row, "Text", "-", "FontName", "Georgia", "FontSize", 16, "HorizontalAlignment", "center");
            this.HeaterStateLabel.Layout.Column = 2;

            this.HeaterOnButton = uibutton(row, "push", "Text", "Heater On", "FontName", "Georgia", "FontSize", 14, ...
                "ButtonPushedFcn", @(~,~)this.HeaterButtonPushed(true));
            this.HeaterOnButton.Layout.Column = 3;

            this.HeaterOffButton = uibutton(row, "push", "Text", "Heater Off", "FontName", "Georgia", "FontSize", 14, ...
                "ButtonPushedFcn", @(~,~)this.HeaterButtonPushed(false));
            this.HeaterOffButton.Layout.Column = 4;

            this.MagnetFieldLabel = uilabel(row, "Text", "Magnet field (T): -", "FontName", "Georgia", "FontSize", 16);
            this.MagnetFieldLabel.Layout.Column = 5;
        end

        function DetectFrontPanelHeaterChange(this, newStatus)
            %Start the switch-time countdown if the heater changed state since the last status without a command from this control.
            %The first reading only sets the baseline. A change while a countdown
            %is already running is ignored
            if ~isfield(this.LastStatus, "SwitchHeaterOn") || ~isfield(newStatus, "SwitchHeaterOn") || this.IsSwitching() ...
                    || logical(newStatus.SwitchHeaterOn) == logical(this.LastStatus.SwitchHeaterOn) || ~ismethod(this.Instrument, "GetSwitchTimes_s")
                return;
            end

            times = this.Instrument.GetSwitchTimes_s();
            if newStatus.SwitchHeaterOn
                this.StartCountdown(times.On, "opening");
                stateWord = "on";
            else
                this.StartCountdown(times.Off, "closing");
                stateWord = "off";
            end
            Palladium.Logging.Logger.Log("Info", "Magnet Control: the switch heater was turned " + stateWord + " away from Palladium (the supply's front panel?). Counting down the switch time.");
        end

        function ErrorIfSwitching(this)
            %Refuse a command that must not happen while the switch is opening or closing.
            if this.IsSwitching()
                error("MagnetController:SwitchInTransition", "%s", "The persistent switch is still " + this.CountdownWhat + " (" + string(ceil(seconds(this.CountdownEnd - datetime("now")))) + " s left). Wait for it to finish before ramping or changing the heater. Hold is still available.");
            end
        end

        function FinishCountdown(this)
            %The switch time is up: enable the heater buttons and show the real state.
            this.StopCountdown();
            if ~isempty(this.GUIView) && isvalid(this.GUIView)
                this.SetHeaterButtonsEnabled(true);
                try
                    this.RefreshStatus();
                catch
                    %The next measurement tick will show the state
                end
            end
        end

        function HeaterButtonPushed(this, turnOn)
            %Heater button callback - errors are shown in the standard error dialog.
            try
                this.SetSwitchHeater(turnOn);
            catch err
                Palladium.Core.ErrorGuard.HandleError("Error setting the switch heater", err);
            end
        end

        function tf = InstrumentHasSwitch(~, instr)
            %True if the instrument has a persistent switch the control can drive.
            tf = isprop(instr, "HasPersistentSwitch") && instr.HasPersistentSwitch && ismethod(instr, "SetSwitchHeater");
        end

        function tf = IsSwitching(this)
            %True while the switch is opening or closing after a heater command.
            %Judged by the clock, not the timer: if the timer has died (it errored, or something deleted it) the countdown is finished a second after its end time, and the control is released
            tf = ~isempty(this.CountdownTimer);
            if tf && datetime("now") >= this.CountdownEnd + seconds(1)
                this.FinishCountdown();
                tf = false;
            end
        end

        function tf = IsRamping(this)
            %True if the last status read says the field is ramping.
            tf = isfield(this.LastStatus, "StatusString") && contains(string(this.LastStatus.StatusString), "Ramping", IgnoreCase=true);
        end

        function RefreshStatus(this)
            %Read the instrument's status and show it. Also releases the control if a countdown has overrun
            this.IsSwitching();
            statusStruct = this.Instrument.GatherStatusStructForControlPanel();
            this.UpdateDisplayedStatus(statusStruct);
        end

        function SetHeaterButtonsEnabled(this, enabled)
            %Enable or disable the heater buttons.
            for btn = [this.HeaterOnButton, this.HeaterOffButton]
                if ~isempty(btn) && isvalid(btn)
                    btn.Enable = enabled;
                end
            end
        end

        function StartCountdown(this, time_s, what)
            %Disable the heater buttons and count down time_s seconds, shown in the heater state label.
            if time_s <= 0 || isempty(this.HeaterStateLabel) || ~isvalid(this.HeaterStateLabel)
                return;
            end

            this.StopCountdown();
            this.CountdownWhat = what;
            this.CountdownEnd = datetime("now") + seconds(time_s);
            this.SetHeaterButtonsEnabled(false);
            this.TickCountdown();
            this.CountdownTimer = timer("ExecutionMode", "fixedRate", "Period", 0.25, "BusyMode", "drop", "TimerFcn", @(~,~)this.TickCountdown(), "ErrorFcn", @(~,~)this.FinishCountdown());
            start(this.CountdownTimer);
        end

        function StopCountdown(this)
            %Stop and delete the countdown timer, if running.
            t = this.CountdownTimer;
            this.CountdownTimer = [];
            if ~isempty(t) && isvalid(t)
                stop(t);
                delete(t);
            end
        end

        function TickCountdown(this)
            %Update the countdown label, or finish when the time is up.
            if isempty(this.HeaterStateLabel) || ~isvalid(this.HeaterStateLabel)
                this.StopCountdown();
                return;
            end

            remaining = seconds(this.CountdownEnd - datetime("now"));
            if remaining <= 0
                this.FinishCountdown();
                return;
            end

            this.HeaterStateLabel.Text = "Switch " + this.CountdownWhat + ": " + string(ceil(remaining)) + " s";
            this.HeaterStateLabel.BackgroundColor = [1 1 0.7];
        end

        function UpdateHeaterRow(this, statusStruct)
            %Show the heater state and magnet field, if the heater row exists.
            if isempty(this.HeaterStateLabel) || ~isvalid(this.HeaterStateLabel)
                return;
            end

            if isfield(statusStruct, "SwitchHeaterOn") && ~this.IsSwitching()
                if statusStruct.SwitchHeaterOn
                    this.HeaterStateLabel.Text = "ON (switch open)";
                    this.HeaterStateLabel.BackgroundColor = [1 0.85 0.6];
                else
                    this.HeaterStateLabel.Text = "OFF (switch closed)";
                    this.HeaterStateLabel.BackgroundColor = [0.8 0.93 0.8];
                end
            end

            if isfield(statusStruct, "MagnetField_T")
                this.MagnetFieldLabel.Text = "Magnet field (T): " + string(statusStruct.MagnetField_T);
            end
        end

        function tf = WouldRampLeadsOnly(this)
            %True if the heater is off and the set point differs from the magnet's field, so To Set Point would not change the field in the magnet.
            s = this.LastStatus;
            tf = isfield(s, "SwitchHeaterOn") && ~s.SwitchHeaterOn && isfield(s, "MagnetField_T") && isfield(s, "SetPoint_T") ...
                && abs(s.SetPoint_T - s.MagnetField_T) > 1e-4;
        end

    end

end
