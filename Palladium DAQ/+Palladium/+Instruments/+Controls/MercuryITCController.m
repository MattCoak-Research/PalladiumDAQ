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
    %sensor address first).

    %% Properties (Private)
    properties (Access = private)
        IsRunning = false;          %True while measurements are running: the panel can send commands only then
        SelectedSensor = "";        %Address of the sensor whose loop is shown, e.g. "DEV:MB1.T1:TEMP"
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
            this.ApplyAndRefresh(@() this.Instrument.SetSetpointSweep(this.SelectedSensor, logical(eventData.Value)));
        end

        function SetPointValueChanged(this, ~, eventData)
            %Fixed set point entered, in K.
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

            this.GUIView.UpdateDisplayedStatus(this.Instrument.GetLoopStatus(this.SelectedSensor));
            this.GUIView.SetPanelEnabled(this.IsRunning);
        end

        function address = SensorToAddress(~, sensorName)
            %"MB1.T1" to "DEV:MB1.T1:TEMP".
            address = "DEV:" + string(sensorName) + ":TEMP";
        end


    end

end
