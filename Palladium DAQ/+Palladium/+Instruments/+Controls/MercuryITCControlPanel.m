classdef MercuryITCControlPanel < matlab.ui.componentcontainer.ComponentContainer
    %MercuryITCControlPanel - The GUI of the Mercury iTC's Temperature Control tab, laid out as the instrument's front panel "Control Loop Configuration" screen.
    %A Sensor drop-down, then rows for Heat (%), Flow (%) and Set Point, each
    %with an Auto/Manual (set point: Fixed/Sweep) toggle button and a value
    %box, and PID (H) with P, I and D on the right. A toggle in its Auto
    %state is coloured and the value box beside it is disabled, as on the
    %instrument, where it shows the loop's actual output instead.
    %
    %The panel only raises events for what the user does - the
    %MercuryITCController applies them to the instrument, then gives the
    %panel the instrument's true state with UpdateDisplayedStatus. Every
    %event carries a ValueChangedEventData: Value is the new mode (true for
    %Auto, or for Sweep) from a toggle, the new number from a value box, the
    %sensor name from the drop-down, and for a PID box a struct with fields
    %Term ("P", "I" or "D") and Value.
    %
    %Below them is a Quick Sweep section: a target temperature and the
    %time to take to reach it, with Start and Stop buttons. It raises
    %QuickRampStartRequested (Value is a struct with fields Target_K and
    %Time_min) and QuickRampStopRequested; the controller carries these out
    %with the instrument's ramp mode and reports back with ShowQuickRamp.
    %
    %This is written in code, not App Designer, as it has no component
    %tree that needs designing by hand.

    %% Events
    events
        FlowModeChanged
        FlowValueChanged
        HeaterModeChanged
        HeaterValueChanged
        PIDModeChanged
        PIDValueChanged
        QuickRampStartRequested
        QuickRampStopRequested
        SensorChanged
        SetPointModeChanged
        SetPointValueChanged
    end

    %% Properties (Constant, Private)
    properties (Constant, Access = private)
        ActionColor = [0.7647 0.8706 0.749];    %Background of a button that sets a value going, as the Magnet Control's Set buttons
        AutoColor = [0.7647 0.8706 0.749];      %Background of a toggle in its Auto state (as the Magnet Control's buttons)
        ManualColor = [0.96 0.96 0.96];         %Background of a toggle in its Manual state
        FontName = "Georgia";
        FontSize = 16;
    end

    %% Properties (Private)
    properties (Access = private, Transient, NonCopyable)
        GridLayout                  matlab.ui.container.GridLayout
        TitleLabel                  matlab.ui.control.Label
        SensorDropDown              matlab.ui.control.DropDown
        HeaterToggle                matlab.ui.control.StateButton
        HeaterEditField             matlab.ui.control.NumericEditField
        FlowToggle                  matlab.ui.control.StateButton
        FlowEditField               matlab.ui.control.NumericEditField
        SetPointToggle              matlab.ui.control.StateButton
        SetPointEditField           matlab.ui.control.NumericEditField
        PIDToggle                   matlab.ui.control.StateButton
        PEditField                  matlab.ui.control.NumericEditField
        IEditField                  matlab.ui.control.NumericEditField
        DEditField                  matlab.ui.control.NumericEditField
        QuickSweepLabel             matlab.ui.control.Label
        QuickTargetEditField        matlab.ui.control.NumericEditField
        QuickTimeEditField          matlab.ui.control.NumericEditField
        QuickStartButton            matlab.ui.control.Button
        QuickStopButton             matlab.ui.control.Button
        QuickStatusLabel            matlab.ui.control.Label
    end

    %% Properties (Private)
    properties (Access = private)
        PanelEnabled = false;       %True while the panel can send commands (see SetPanelEnabled)
        QuickRampActive = false;    %True while a quick ramp is running, so it can be stopped
    end

    %% Methods (Public)
    methods (Access = public)

        function name = GetSelectedSensor(comp)
            %The sensor shown in the drop-down, e.g. "MB1.T1" ("" if none is available).
            name = string(comp.SensorDropDown.Value);
            if name == "(no sensor)"
                name = "";
            end
        end

        function SetName(comp, nameString)
            %Set the title.
            comp.TitleLabel.Text = nameString;
        end

        function SetPanelEnabled(comp, isEnabled)
            %Enable or disable the whole panel, e.g. while the instrument has not given its state.
            %Enabling only enables the drop-down and toggles - which value
            %boxes can be edited is set by UpdateDisplayedStatus, from each
            %toggle's state
            %
            %Inputs:
            %   isEnabled - true to enable

            comp.PanelEnabled = logical(isEnabled);
            states = ["off", "on"];
            state = states(double(logical(isEnabled)) + 1);
            for control = [comp.SensorDropDown, comp.HeaterToggle, comp.FlowToggle, comp.SetPointToggle, comp.PIDToggle, comp.QuickStartButton]
                control.Enable = state;
            end
            if ~isEnabled
                for edit = [comp.HeaterEditField, comp.FlowEditField, comp.SetPointEditField, comp.PEditField, comp.IEditField, comp.DEditField]
                    edit.Enable = "off";
                end
            end
            comp.UpdateQuickSweepEnabled();
        end

        function SetSensors(comp, sensorNames, selected)
            %Set the sensors in the drop-down (e.g. ["MB1.T1" "DB6.T1"]) and the one selected.
            %
            %Inputs:
            %   sensorNames - the sensors to offer
            %   selected    - the one to show (optional - kept if still offered)

            arguments
                comp
                sensorNames (1,:) string
                selected (1,1) string = ""
            end

            if isempty(sensorNames)
                comp.SensorDropDown.Items = {'(no sensor)'};
                comp.SensorDropDown.Value = '(no sensor)';
                return;
            end

            %Only when changed, as setting the items closes the drop-down if the user has it open
            if ~isequal(string(comp.SensorDropDown.Items), sensorNames)
                comp.SensorDropDown.Items = cellstr(sensorNames);
            end
            if selected ~= "" && any(sensorNames == selected)
                comp.SensorDropDown.Value = char(selected);
            end
        end

        function ShowQuickRamp(comp, isActive, text)
            %Show whether a quick ramp is running, with a line of text about it.
            %The Stop button can be pressed only while one is running
            %
            %Inputs:
            %   isActive - true while a ramp is running
            %   text     - e.g. "Ramping to 10 K - 12 min left"

            comp.QuickRampActive = logical(isActive);
            comp.QuickStatusLabel.Text = string(text);
            comp.UpdateQuickSweepEnabled();
        end

        function UpdateDisplayedStatus(comp, status)
            %Show the loop's state: each toggle, its value box and whether that is editable.
            %
            %Inputs:
            %   status - struct with fields HeaterAuto, HeaterPercent, FlowAuto,
            %            FlowPercent, SetPointSweep, SetPoint_K, PIDAuto, P, I, D
            %            (as from MercuryITC.GetLoopStatus)

            comp.ShowMode(comp.HeaterToggle, status.HeaterAuto, "Auto", "Manual");
            comp.ShowValue(comp.HeaterEditField, status.HeaterPercent, ~status.HeaterAuto);

            comp.ShowMode(comp.FlowToggle, status.FlowAuto, "Auto", "Manual");
            comp.ShowValue(comp.FlowEditField, status.FlowPercent, ~status.FlowAuto);

            %Set point: Sweep is the "automatic" state, with the value following the table
            comp.ShowMode(comp.SetPointToggle, status.SetPointSweep, "Sweep", "Fixed");
            comp.ShowValue(comp.SetPointEditField, status.SetPoint_K, ~status.SetPointSweep);

            comp.ShowMode(comp.PIDToggle, status.PIDAuto, "Auto", "Manual");
            comp.ShowValue(comp.PEditField, status.P, ~status.PIDAuto);
            comp.ShowValue(comp.IEditField, status.I, ~status.PIDAuto);
            comp.ShowValue(comp.DEditField, status.D, ~status.PIDAuto);
        end

    end

    %% Methods (Protected)
    methods (Access = protected)

        function setup(comp)
            %Create the components.

            comp.Position = [1 1 560 400];

            comp.GridLayout = uigridlayout(comp, [10 6]);
            comp.GridLayout.ColumnWidth = {'fit', 90, 120, 20, 'fit', 110};
            comp.GridLayout.RowHeight = {30, 36, 36, 36, 36, 34, 36, 36, 'fit', '1x'};

            comp.TitleLabel = uilabel(comp.GridLayout, "Text", "Mercury iTC - Temperature Control", ...
                "HorizontalAlignment", "center", "FontName", comp.FontName, "FontSize", 18, "FontWeight", "bold");
            comp.TitleLabel.Layout.Row = 1;
            comp.TitleLabel.Layout.Column = [1 6];

            %Sensor row, with PID (H) on the right
            comp.MakeLabel("Sensor", 2, 1);
            comp.SensorDropDown = uidropdown(comp.GridLayout, "Items", {'(no sensor)'}, "FontName", comp.FontName, "FontSize", comp.FontSize, ...
                "ValueChangedFcn", @(~,~)comp.OnSensorChanged());
            comp.SensorDropDown.Layout.Row = 2;
            comp.SensorDropDown.Layout.Column = [2 3];

            comp.MakeLabel("PID (H)", 2, 5);
            comp.PIDToggle = comp.MakeToggle(2, 6, @(src)notify(comp, "PIDModeChanged", comp.ModeEventData(src)));

            %Heat, Flow and Set Point rows, with P, I and D on the right
            comp.MakeLabel("Heat (%)", 3, 1);
            comp.HeaterToggle = comp.MakeToggle(3, 2, @(src)notify(comp, "HeaterModeChanged", comp.ModeEventData(src)));
            comp.HeaterEditField = comp.MakeEdit(3, 3, [0 100], "%.2f", @(v)notify(comp, "HeaterValueChanged", Palladium.Events.ValueChangedEventData(v)));

            comp.MakeLabel("Flow (%)", 4, 1);
            comp.FlowToggle = comp.MakeToggle(4, 2, @(src)notify(comp, "FlowModeChanged", comp.ModeEventData(src)));
            comp.FlowEditField = comp.MakeEdit(4, 3, [0 100], "%.2f", @(v)notify(comp, "FlowValueChanged", Palladium.Events.ValueChangedEventData(v)));

            comp.MakeLabel("Set Point", 5, 1);
            comp.SetPointToggle = comp.MakeToggle(5, 2, @(src)notify(comp, "SetPointModeChanged", comp.ModeEventData(src)));
            comp.SetPointEditField = comp.MakeEdit(5, 3, [0 2000], "%.8g K", @(v)notify(comp, "SetPointValueChanged", Palladium.Events.ValueChangedEventData(v)));

            comp.MakeLabel("P", 3, 5);
            comp.PEditField = comp.MakeEdit(3, 6, [0 Inf], "%g", @(v)comp.NotifyPID("P", v));
            comp.MakeLabel("I", 4, 5);
            comp.IEditField = comp.MakeEdit(4, 6, [0 Inf], "%g", @(v)comp.NotifyPID("I", v));
            comp.MakeLabel("D", 5, 5);
            comp.DEditField = comp.MakeEdit(5, 6, [0 Inf], "%g", @(v)comp.NotifyPID("D", v));

            %Quick Sweep: ramp to a target in a given time
            comp.QuickSweepLabel = uilabel(comp.GridLayout, "Text", "Quick Sweep", "HorizontalAlignment", "center", ...
                "FontName", comp.FontName, "FontSize", comp.FontSize, "FontWeight", "bold");
            comp.QuickSweepLabel.Layout.Row = 6;
            comp.QuickSweepLabel.Layout.Column = [1 6];

            comp.MakeLabel("Target", 7, 2).HorizontalAlignment = "center";      %Beneath the Set Point toggle, with the target (K) box to its right
            comp.QuickTargetEditField = comp.MakeEdit(7, 3, [0 2000], "%.8g K", @(~)[]);
            comp.QuickTargetEditField.Value = 10;
            comp.MakeLabel("Time (min)", 7, 5);
            comp.QuickTimeEditField = comp.MakeEdit(7, 6, [0 Inf], "%g", @(~)[]);
            comp.QuickTimeEditField.LowerLimitInclusive = "off";
            comp.QuickTimeEditField.Value = 10;

            comp.QuickStartButton = uibutton(comp.GridLayout, "push", "Text", "Start ramp", "FontName", comp.FontName, "FontSize", comp.FontSize, ...
                "Tooltip", "Ramp the set point to the target in the time given, then hold it there (the instrument's ramp mode)", ...
                "ButtonPushedFcn", @(~,~)comp.OnQuickStart());
            comp.QuickStartButton.BackgroundColor = comp.ActionColor;
            comp.QuickStartButton.Layout.Row = 8;
            comp.QuickStartButton.Layout.Column = [2 3];
            comp.QuickStopButton = uibutton(comp.GridLayout, "push", "Text", "Stop", "FontName", comp.FontName, "FontSize", comp.FontSize, ...
                "Tooltip", "Stop the ramp and hold the set point where it has got to", ...
                "ButtonPushedFcn", @(~,~)notify(comp, "QuickRampStopRequested"));
            comp.QuickStopButton.Layout.Row = 8;
            comp.QuickStopButton.Layout.Column = [5 6];

            comp.QuickStatusLabel = uilabel(comp.GridLayout, "Text", "", "HorizontalAlignment", "center", "WordWrap", "on", ...
                "FontName", comp.FontName, "FontSize", 14);
            comp.QuickStatusLabel.Layout.Row = 9;
            comp.QuickStatusLabel.Layout.Column = [1 6];

            %Until the instrument has given its state
            comp.SetPanelEnabled(false);
        end

        function update(~)
            %Nothing to update from properties.
        end

    end

    %% Methods (Private)
    methods (Access = private)

        function edit = MakeEdit(comp, row, column, limits, displayFormat, onChange)
            %A number box that calls onChange(newValue) when the user enters a value.
            edit = uieditfield(comp.GridLayout, "numeric", "Limits", limits, "ValueDisplayFormat", displayFormat, ...
                "HorizontalAlignment", "center", "FontName", comp.FontName, "FontSize", comp.FontSize);
            edit.ValueChangedFcn = @(src, ~)onChange(src.Value);
            edit.Layout.Row = row;
            edit.Layout.Column = column;
        end

        function lbl = MakeLabel(comp, text, row, column)
            lbl = uilabel(comp.GridLayout, "Text", text, "FontName", comp.FontName, "FontSize", comp.FontSize, "HorizontalAlignment", "right");
            lbl.Layout.Row = row;
            lbl.Layout.Column = column;
        end

        function toggle = MakeToggle(comp, row, column, onChange)
            %A toggle button that calls onChange(button) when pressed.
            toggle = uibutton(comp.GridLayout, "state", "Text", "Manual", "FontName", comp.FontName, "FontSize", comp.FontSize);
            toggle.ValueChangedFcn = @(src, ~)onChange(src);
            toggle.Layout.Row = row;
            toggle.Layout.Column = column;
        end

        function evt = ModeEventData(~, toggle)
            %Event data for a toggle press: true if it was switched to Auto (or Sweep).
            evt = Palladium.Events.ValueChangedEventData(logical(toggle.Value));
        end

        function NotifyPID(comp, term, value)
            %Raise PIDValueChanged for one of P, I and D.
            notify(comp, "PIDValueChanged", Palladium.Events.ValueChangedEventData(struct("Term", term, "Value", value)));
        end

        function OnQuickStart(comp)
            %Start pressed: ask for a ramp to the target in the time given.
            notify(comp, "QuickRampStartRequested", Palladium.Events.ValueChangedEventData( ...
                struct("Target_K", comp.QuickTargetEditField.Value, "Time_min", comp.QuickTimeEditField.Value)));
        end

        function OnSensorChanged(comp)
            notify(comp, "SensorChanged", Palladium.Events.ValueChangedEventData(comp.GetSelectedSensor()));
        end

        function ShowMode(comp, toggle, isAuto, autoText, manualText)
            %Put a toggle in its Auto (coloured) or Manual state.
            toggle.Value = logical(isAuto);
            if isAuto
                toggle.Text = autoText;
                toggle.BackgroundColor = comp.AutoColor;
            else
                toggle.Text = manualText;
                toggle.BackgroundColor = comp.ManualColor;
            end
        end

        function ShowValue(~, edit, value, editable)
            %Show a value, and allow the user to edit it only if editable. A value the box can't hold (outside its limits) leaves it as it was.
            try
                if isnan(value) || edit.Value ~= value
                    edit.Value = value;
                end
            catch
                %Leave the box as it was
            end
            if editable
                edit.Enable = "on";
            else
                edit.Enable = "off";
            end
        end

        function UpdateQuickSweepEnabled(comp)
            %Stop can be pressed while a ramp is running, and the target and time boxes whenever the panel can send commands.
            %Start is left to SetPanelEnabled
            states = ["off", "on"];
            comp.QuickStopButton.Enable = states(double(comp.PanelEnabled && comp.QuickRampActive) + 1);
            comp.QuickTargetEditField.Enable = states(double(comp.PanelEnabled) + 1);
            comp.QuickTimeEditField.Enable = states(double(comp.PanelEnabled) + 1);
        end

    end

end
