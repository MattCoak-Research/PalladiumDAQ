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
        SensorChanged
        SetPointModeChanged
        SetPointValueChanged
    end

    %% Properties (Constant, Private)
    properties (Constant, Access = private)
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

            states = ["off", "on"];
            state = states(double(logical(isEnabled)) + 1);
            for control = [comp.SensorDropDown, comp.HeaterToggle, comp.FlowToggle, comp.SetPointToggle, comp.PIDToggle]
                control.Enable = state;
            end
            if ~isEnabled
                for edit = [comp.HeaterEditField, comp.FlowEditField, comp.SetPointEditField, comp.PEditField, comp.IEditField, comp.DEditField]
                    edit.Enable = "off";
                end
            end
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

            comp.Position = [1 1 560 250];

            comp.GridLayout = uigridlayout(comp, [6 6]);
            comp.GridLayout.ColumnWidth = {'fit', 90, 120, 20, 'fit', 110};
            comp.GridLayout.RowHeight = {30, 36, 36, 36, 36, '1x'};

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
            comp.SetPointEditField = comp.MakeEdit(5, 3, [0 2000], "%.4f K", @(v)notify(comp, "SetPointValueChanged", Palladium.Events.ValueChangedEventData(v)));

            comp.MakeLabel("P", 3, 5);
            comp.PEditField = comp.MakeEdit(3, 6, [0 Inf], "%g", @(v)comp.NotifyPID("P", v));
            comp.MakeLabel("I", 4, 5);
            comp.IEditField = comp.MakeEdit(4, 6, [0 Inf], "%g", @(v)comp.NotifyPID("I", v));
            comp.MakeLabel("D", 5, 5);
            comp.DEditField = comp.MakeEdit(5, 6, [0 Inf], "%g", @(v)comp.NotifyPID("D", v));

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

    end

end
