classdef MercuryITCController < Palladium.Core.InstrumentControlBase
    %MercuryITCController - Instrument Control for a Mercury iTC's temperature control loops.
    %Adds a Temperature Control tab with a panel on the left laid out as the
    %instrument's front panel "Control Loop Configuration" screen (sensor,
    %heater, gas flow, set point and PID, each with an Auto/Manual toggle),
    %and a plotter on the right. What the panel shows is read from the
    %instrument each measurement tick, so it follows changes made on the
    %front panel (the panel is disabled until measurements are started, and
    %again when they stop); what the user changes is sent to the instrument at once,
    %and the panel then shows the instrument's state.
    %
    %Needed from the instrument: GetTemperatureSensorAddresses,
    %GetLoopStatus(sensorAddress), EnablePIDControl, DisablePIDControl,
    %SetHeaterPercent, SetFlowAuto, SetFlowPercent, SetSetpointSweep,
    %SetTemperatureSetpoint, SetPIDAuto and SetPIDValue (all taking the
    %sensor address first), and for the Quick Sweep section
    %SetRampEnabled, StartTemperatureRamp and StopTemperatureRamp.
    %
    %Quick Sweep ramps the set point to a target in a given time with the
    %instrument's ramp mode. The controller keeps the ramp it started, to
    %show the time left, and when the set point reaches the target it turns
    %ramp mode off (the set point stays at the target), so later set point
    %changes are not ramped. A change to the set point made here also turns
    %ramp mode off first, so it takes effect at once, as it did before.

    %% Properties (Private)
    properties (Access = private)
        IsRunning = false;          %True while measurements are running: the panel can send commands only then
        SelectedSensor = "";        %Address of the sensor whose loop is shown, e.g. "DEV:MB1.T1:TEMP"
        QuickRamp = [];             %The ramp Quick Sweep started: struct with Sensor, Target_K, Started (datetime) and Duration_min - empty if none
        RampModeOn = false;         %True if the instrument said, at the last status read, that the selected loop is in ramp mode
    end

    %% Methods (Public)
    methods (Access = public)

        function CreateInstrumentControlGUI(this, controller, tab, instrRef)
            %Create the grid with the control panel and a plotter, in the tab.
            grid = uigridlayout(tab, "ColumnWidth", {'fit', '1x'}, "RowHeight", {10, '1x', 10}, 'RowSpacing', 2);

            comp = Palladium.Instruments.Controls.MercuryITCControlPanel(grid);
            this.GUIView = comp;
            comp.Layout.Row = 2;
            comp.Layout.Column = 1;
            comp.SetName(instrRef.Name + " - Temperature Control");

            this.Instrument = instrRef;

            %A plotter on the right
            plotter = controller.AddNewPlotter(grid, Size="Medium");
            plotter.Layout.Row = 2;
            plotter.Layout.Column = 2;
            plotter.SetDefaultXAxis("Time (mins)");

            %Subscribe to events
            this.AddGuardedListener(comp, 'SensorChanged', @(src,evnt)this.SensorChanged(src,evnt));
            this.AddGuardedListener(comp, 'HeaterModeChanged', @(src,evnt)this.HeaterModeChanged(src,evnt));
            this.AddGuardedListener(comp, 'HeaterValueChanged', @(src,evnt)this.HeaterValueChanged(src,evnt));
            this.AddGuardedListener(comp, 'FlowModeChanged', @(src,evnt)this.FlowModeChanged(src,evnt));
            this.AddGuardedListener(comp, 'FlowValueChanged', @(src,evnt)this.FlowValueChanged(src,evnt));
            this.AddGuardedListener(comp, 'SetPointModeChanged', @(src,evnt)this.SetPointModeChanged(src,evnt));
            this.AddGuardedListener(comp, 'SetPointValueChanged', @(src,evnt)this.SetPointValueChanged(src,evnt));
            this.AddGuardedListener(comp, 'PIDModeChanged', @(src,evnt)this.PIDModeChanged(src,evnt));
            this.AddGuardedListener(comp, 'PIDValueChanged', @(src,evnt)this.PIDValueChanged(src,evnt));
            this.AddGuardedListener(comp, 'QuickRampStartRequested', @(src,evnt)this.QuickRampStartRequested(src,evnt));
            this.AddGuardedListener(comp, 'QuickRampStopRequested', @(src,evnt)this.QuickRampStopRequested(src,evnt));
        end

        function FlowModeChanged(this, ~, eventData)
            %Gas flow switched to Auto (true) or Manual (false).
            this.ApplyAndRefresh(@() this.Instrument.SetFlowAuto(this.SelectedSensor, logical(eventData.Value)));
        end

        function FlowValueChanged(this, ~, eventData)
            %Manual gas flow entered, in %.
            this.ApplyAndRefresh(@() this.Instrument.SetFlowPercent(this.SelectedSensor, eventData.Value));
        end

        function HeaterModeChanged(this, ~, eventData)
            %Heater switched to Auto (PID control on, true) or Manual (false).
            if eventData.Value
                this.ApplyAndRefresh(@() this.Instrument.EnablePIDControl(this.SelectedSensor));
            else
                this.ApplyAndRefresh(@() this.Instrument.DisablePIDControl(this.SelectedSensor));
            end
        end

        function HeaterValueChanged(this, ~, eventData)
            %Manual heater power entered, in %.
            this.ApplyAndRefresh(@() this.Instrument.SetHeaterPercent(this.SelectedSensor, eventData.Value));
        end

        function PIDModeChanged(this, ~, eventData)
            %PID values taken from the PID table (Auto, true) or the loop's own (Manual, false).
            this.ApplyAndRefresh(@() this.Instrument.SetPIDAuto(this.SelectedSensor, logical(eventData.Value)));
        end

        function PIDValueChanged(this, ~, eventData)
            %One of P, I and D entered.
            this.ApplyAndRefresh(@() this.Instrument.SetPIDValue(this.SelectedSensor, eventData.Value.Term, eventData.Value.Value));
        end

        function QuickRampStartRequested(this, ~, eventData)
            %Start pressed in Quick Sweep: ramp the set point to the target in the time given.
            request = eventData.Value;
            sensor = this.SelectedSensor;
            this.ApplyAndRefresh(@() this.StartRamp(sensor, request.Target_K, request.Time_min));
        end

        function QuickRampStopRequested(this, ~, ~)
            %Stop pressed in Quick Sweep: hold the set point where it has got to.
            this.QuickRamp = [];
            this.ApplyAndRefresh(@() this.Instrument.StopTemperatureRamp(this.SelectedSensor));
        end

        function RemoveControl(this, ~)
            %Delete GUI objects
            delete(this.GUIView);
            this.GUIView = [];
        end

        function SensorChanged(this, ~, eventData)
            %A different sensor chosen in the drop-down, to show its loop.
            this.SelectedSensor = this.SensorToAddress(eventData.Value);
            this.RefreshStatus();
        end

        function SetPointModeChanged(this, ~, eventData)
            %Set point switched to follow the sweep table (true) or be fixed (false).
            this.EndRampModeIfOn();
            this.ApplyAndRefresh(@() this.Instrument.SetSetpointSweep(this.SelectedSensor, logical(eventData.Value)));
        end

        function SetPointValueChanged(this, ~, eventData)
            %Fixed set point entered, in K.
            this.EndRampModeIfOn();
            this.ApplyAndRefresh(@() this.Instrument.SetTemperatureSetpoint(this.SelectedSensor, eventData.Value));
        end

        function Update(~)
            %Do nothing - wait for UpdateData which happens after the
            %Measure command
        end

        function UpdateData(this, ~, ~)
            this.RefreshStatus();
        end

    end

    %% Methods (Protected)
    methods (Access = protected)

        function OnMeasurementsStarted(this)
            %The instrument is connected and being read: the panel can send commands (it is enabled by the first status read)
            this.IsRunning = true;
        end

        function OnMeasurementsStopped(this)
            %The instrument is not being read: disable the panel, so nothing is sent to it
            this.IsRunning = false;
            if ~isempty(this.GUIView) && isvalid(this.GUIView)
                this.GUIView.SetPanelEnabled(false);
            end
        end

    end

    %% Methods (Private)
    methods (Access = private)

        function names = AddressToSensor(~, addresses)
            %"DEV:MB1.T1:TEMP" to "MB1.T1".
            names = extractBetween(string(addresses), "DEV:", ":TEMP");
            names = reshape(names, size(addresses));
        end

        function ApplyAndRefresh(this, action)
            %Run an instrument command, then show the instrument's state - also if it failed, so the panel does not show a change that was refused. A failure is still raised.
            if this.SelectedSensor == ""
                error("MercuryITCController:NoSensor", "%s", "No temperature sensor is available - the instrument's device list is read when it connects.");
            end

            try
                action();
            catch err
                try
                    this.RefreshStatus();
                catch
                    %Report the original error
                end
                rethrow(err);
            end
            this.RefreshStatus();
        end

        function EndRampModeIfOn(this)
            %Turn ramp mode off if the loop is in it, so a set point change made here happens at once. Forgets any quick ramp.
            if this.RampModeOn && this.SelectedSensor ~= ""
                this.QuickRamp = [];
                this.Instrument.SetRampEnabled(this.SelectedSensor, false);
                this.RampModeOn = false;
            end
        end

        function text = FormatMinutes(~, minutesLeft)
            %Minutes as e.g. "12 min" or "1 h 05 min".
            whole = ceil(minutesLeft);
            if whole >= 60
                text = sprintf("%d h %02d min", floor(whole / 60), mod(whole, 60));
            else
                text = sprintf("%d min", whole);
            end
        end

        function RefreshStatus(this)
            %Read the instrument's sensors and the loop of the selected one, and show them.
            if isempty(this.GUIView) || ~isvalid(this.GUIView)
                return;
            end

            addresses = this.Instrument.GetTemperatureSensorAddresses();
            if isempty(addresses)
                this.SelectedSensor = "";
                this.GUIView.SetSensors(strings(1, 0));
                this.GUIView.SetPanelEnabled(false);
                return;
            end

            if ~any(addresses == this.SelectedSensor)
                this.SelectedSensor = addresses(1);
            end
            this.GUIView.SetSensors(this.AddressToSensor(addresses), this.AddressToSensor(this.SelectedSensor));

            status = this.Instrument.GetLoopStatus(this.SelectedSensor);
            this.GUIView.UpdateDisplayedStatus(status);
            this.UpdateQuickRamp(status);
            this.GUIView.SetPanelEnabled(this.IsRunning);
        end

        function address = SensorToAddress(~, sensorName)
            %"MB1.T1" to "DEV:MB1.T1:TEMP".
            address = "DEV:" + string(sensorName) + ":TEMP";
        end

        function StartRamp(this, sensor, target_K, time_min)
            %Ramp a sensor's set point to a target in a time, and remember the ramp for the time left display.
            info = this.Instrument.StartTemperatureRamp(sensor, target_K, time_min);
            this.QuickRamp = struct("Sensor", sensor, "Target_K", target_K, "Started", datetime("now"), "Duration_min", info.Duration_min);
        end

        function UpdateQuickRamp(this, status)
            %Show the state of the quick ramp, and finish it when the set point has reached the target.
            this.RampModeOn = isfield(status, "RampEnabled") && status.RampEnabled;
            ramp = this.QuickRamp;

            if isempty(ramp) || ramp.Sensor ~= this.SelectedSensor
                if this.RampModeOn
                    this.GUIView.ShowQuickRamp(false, "Ramp mode is on, at " + sprintf("%.4g", status.RampRate_KPerMin) + " K/min - set point changes are ramped");
                else
                    this.GUIView.ShowQuickRamp(false, "");
                end
                return;
            end

            if ~this.RampModeOn
                %Ramp mode was turned off elsewhere, e.g. on the front panel
                this.QuickRamp = [];
                this.GUIView.ShowQuickRamp(false, "Ramp stopped at " + sprintf("%.8g", status.SetPoint_K) + " K");
            elseif abs(status.SetPoint_K - ramp.Target_K) <= 2e-3 && minutes(datetime("now") - ramp.Started) >= ramp.Duration_min - 1/60
                %Reached the target (and the time is up - in case the set point reads as the target from the start):
                %hold it, and turn ramp mode off so later changes are not ramped
                this.QuickRamp = [];
                this.Instrument.StopTemperatureRamp(this.SelectedSensor);
                this.RampModeOn = false;
                this.GUIView.ShowQuickRamp(false, "Reached " + sprintf("%.8g", ramp.Target_K) + " K");
            else
                left_min = max(ramp.Duration_min - minutes(datetime("now") - ramp.Started), 0);
                this.GUIView.ShowQuickRamp(true, "Ramping to " + sprintf("%.8g", ramp.Target_K) + " K - set point " + sprintf("%.8g", status.SetPoint_K) + " K, about " + this.FormatMinutes(left_min) + " left");
            end
        end


    end

end
