classdef test_MagnetControl < matlab.unittest.TestCase
    %TEST_MAGNETCONTROL Tests the Magnet Control tab on a simulated MercuryiPS: the switch heater row, the heater guards and the field limits
    %The control is added with the instrument by default (a Mercury IPS
    %with a persistent switch, the HasPersistentSwitch default).

    %% Properties
    properties
        Programme;      %The Palladium instance under test, with its GUI
    end

    %% Methods (TestClassSetup)
    methods (TestClassSetup)
        function fixturesSetup(testCase)
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(fileparts(mfilename('fullpath')), "..", "Helpers")));
            testCase.applyFixture(TestHelpers.ProgrammeOutputFixture);
            warning("off", "MATLAB:structOnObject");
            testCase.addTeardown(@() warning("on", "MATLAB:structOnObject"));
        end
    end

    %% Methods (TestMethodSetup)
    methods (TestMethodSetup)
        function setup(testCase)
            pd = Palladium(ConfigFilePath=fullfile("Tests", "TestingConfig.json"));
            testCase.addTeardown(@() pd.Close());
            testCase.Programme = pd;
        end
    end

    %% Methods (Test)
    methods (Test)
        function HeaterRowIsShownWithASwitchTest(testCase)
            [~, cont] = testCase.addMagnet(true);
            testCase.verifyNotEmpty(testCase.toggleOf(cont));
            testCase.verifyNotEmpty(findobj(struct(struct(cont).GUIView).GridLayout_StatusInfo, "Tag", "MagnetFieldLabel"));
        end

        function HeaterRowIsHiddenWithoutASwitchTest(testCase)
            [~, cont] = testCase.addMagnet(false);
            testCase.verifyEmpty(testCase.toggleOf(cont));
            testCase.verifyEmpty(findobj(struct(struct(cont).GUIView).GridLayout_StatusInfo, "Tag", "MagnetFieldLabel"));
            evalc("cont.UpdateData()");        %still updates, without the heater row
        end

        function HeaterStateIsShownAfterSettingItTest(testCase)
            [~, cont] = testCase.addMagnet(true);

            evalc("cont.SetSwitchHeater(true)");
            testCase.waitFor(1.5);        %the simulated switch time (1 s) counts down first
            testCase.verifyEqual(string(testCase.toggleOf(cont).Text), "Heater ON");

            evalc("cont.SetSwitchHeater(false)");
            testCase.waitFor(1.5);
            testCase.verifyEqual(string(testCase.toggleOf(cont).Text), "Heater OFF");
        end

        function SwitchTimeCountsDownAndDisablesTheControlTest(testCase)
            [~, cont] = testCase.addMagnet(true);
            testCase.verifyEqual(string(testCase.toggleOf(cont).Enable), "on");

            evalc("cont.SetSwitchHeater(true)");

            %During the (simulated 1 s) switch time: countdown shown, toggle disabled, ramps and further heater commands refused, Hold allowed
            toggle = testCase.toggleOf(cont);
            testCase.verifyEqual(string(toggle.Enable), "off");
            testCase.verifySubstring(toggle.Text, "Opening");
            testCase.verifyError(@() cont.SetSwitchHeater(false), "MagnetController:SwitchInTransition");
            testCase.verifyError(@() cont.ToSetPointCommandGiven([], []), "MagnetController:SwitchInTransition");
            testCase.verifyError(@() cont.RampToZeroCommandGiven([], []), "MagnetController:SwitchInTransition");
            out = evalc("cont.HoldCommandGiven([], [])");
            testCase.verifySubstring(out, "Hold");

            %Afterwards everything is back
            testCase.waitFor(1.6);
            testCase.verifyEqual(string(testCase.toggleOf(cont).Enable), "on");
            testCase.verifyEmpty(struct(cont).CountdownTimer);
            testCase.verifyEqual(string(testCase.toggleOf(cont).Text), "Heater ON");
            testCase.verifyTrue(testCase.toggleOf(cont).Value);
            evalc("cont.ToSetPointCommandGiven([], [])");
        end

        function FrontPanelHeaterChangeStartsTheCountdownTest(testCase)
            %The first status only sets the baseline; a later change of heater state that this control did not command starts the countdown
            [~, cont] = testCase.addMagnet(true);
            cont.UpdateDisplayedStatus(testCase.statusStruct("Hold", false, 0, 0));
            testCase.verifyEmpty(struct(cont).CountdownTimer);

            evalc("cont.UpdateDisplayedStatus(testCase.statusStruct(""Hold"", true, 0, 0))");

            ps = struct(cont);
            testCase.verifyNotEmpty(ps.CountdownTimer);
            testCase.verifyEqual(string(testCase.toggleOf(cont).Enable), "off");
            testCase.verifySubstring(testCase.toggleOf(cont).Text, "Opening");

            testCase.waitFor(1.6);
            testCase.verifyEqual(string(testCase.toggleOf(cont).Enable), "on");
        end

        function GuiHeaterCommandIsNotTakenForAFrontPanelChangeTest(testCase)
            %One countdown only, started by the command (the status read straight after it shows the new state)
            [~, cont] = testCase.addMagnet(true);
            evalc("cont.UpdateData()");
            out = evalc("cont.SetSwitchHeater(true)");
            testCase.verifyFalse(contains(out, "away from Palladium"));
            testCase.verifyNotEmpty(struct(cont).CountdownTimer);
        end

        function ControlIsReleasedIfTheTimerDiesTest(testCase)
            %If the countdown timer is killed mid-count, the next status update after the end time frees the control (it must never stay locked)
            [~, cont] = testCase.addMagnet(true);
            evalc("cont.SetSwitchHeater(true)");
            t = struct(cont).CountdownTimer;
            stop(t);
            delete(t);

            testCase.waitFor(2.3);      %the simulated switch time is 1 s
            evalc("cont.UpdateData()");

            testCase.verifyEqual(string(testCase.toggleOf(cont).Enable), "on");
            testCase.verifyEmpty(struct(cont).CountdownTimer);
            evalc("cont.ToSetPointCommandGiven([], [])");
        end

        function RemovingTheControlStopsTheCountdownTest(testCase)
            [instr, cont] = testCase.addMagnet(true);
            evalc("cont.SetSwitchHeater(true)");
            t = struct(cont).CountdownTimer;
            testCase.verifyTrue(isvalid(t));

            testCase.Programme.RemoveInstrumentControl(instr, "Magnet Control");

            testCase.verifyFalse(isvalid(t));
        end

        function HeaterCannotBeTurnedOffWhileRampingTest(testCase)
            [instr, cont] = testCase.addMagnet(true);
            evalc("instr.SetSwitchHeater(true)");
            cont.UpdateDisplayedStatus(testCase.statusStruct("Ramping To Set Point", true, 1, 2));

            testCase.verifyError(@() cont.SetSwitchHeater(false), "MagnetController:HeaterOffWhileRamping");
            testCase.verifyTrue(instr.GetSwitchHeaterOn(), "The heater was left on");
        end

        function RampWithHeaterOffAsksForConfirmationTest(testCase)
            [~, cont] = testCase.addMagnet(true);
            cont.ConfirmFcn = @(msg, title) testCase.recordAndAnswer(msg, false);
            cont.UpdateDisplayedStatus(testCase.statusStruct("Hold", false, 2, 5));

            out = evalc("cont.ToSetPointCommandGiven([], [])");

            testCase.verifyEmpty(out, "Declined, so no ramp command");
            testCase.verifyNotEmpty(testCase.Asked);
            testCase.verifySubstring(testCase.Asked(1), "2");

            cont.ConfirmFcn = @(msg, title) testCase.recordAndAnswer(msg, true);
            out = evalc("cont.ToSetPointCommandGiven([], [])");
            testCase.verifySubstring(out, "ramping to set point");
        end

        function RampWithHeaterOnOrNothingToChangeDoesNotAskTest(testCase)
            [~, cont] = testCase.addMagnet(true);
            cont.ConfirmFcn = @(msg, title) testCase.recordAndAnswer(msg, false);

            cont.UpdateDisplayedStatus(testCase.statusStruct("Hold", true, 2, 5));
            out = evalc("cont.ToSetPointCommandGiven([], [])");
            testCase.verifySubstring(out, "ramping to set point");

            cont.UpdateDisplayedStatus(testCase.statusStruct("Hold", true, 2, 2));
            out = evalc("cont.ToSetPointCommandGiven([], [])");
            testCase.verifySubstring(out, "ramping to set point");

            testCase.verifyEmpty(testCase.Asked);
        end

        function ButtonsAreDisabledUntilMeasurementsStartAndAgainAfterStopTest(testCase)
            [~, cont] = testCase.addMagnet(true, false);
            panel = struct(struct(cont).GUIView);
            buttons = [panel.ToSetpointButton, panel.RampToZeroButton, panel.HoldButton, panel.SetSetPointButton, panel.SetRampRateButton, testCase.toggleOf(cont)];
            for b = buttons
                testCase.verifyEqual(string(b.Enable), "off");
            end
            testCase.verifyEqual(string(panel.SetpointTEditField.Enable), "on", "Number entry stays enabled");

            cont.MeasurementsStarted([], []);
            for b = buttons
                testCase.verifyEqual(string(b.Enable), "on");
            end

            cont.MeasurementsStopped([], []);
            for b = buttons
                testCase.verifyEqual(string(b.Enable), "off");
            end
        end

        function HeaterTooltipExplainsTheStateAndWhatClickingDoesTest(testCase)
            [~, cont] = testCase.addMagnet(true);
            toggle = testCase.toggleOf(cont);
            offTip = string(strjoin(string(toggle.Tooltip), newline));
            testCase.verifySubstring(offTip, "heater is OFF");
            testCase.verifySubstring(offTip, "PERSISTENT");
            testCase.verifySubstring(offTip, "Clicking turns the heater ON");

            evalc("cont.SetSwitchHeater(true)");
            testCase.waitFor(1.5);

            onTip = string(strjoin(string(toggle.Tooltip), newline));
            testCase.verifySubstring(onTip, "heater is ON");
            testCase.verifySubstring(onTip, "DRIVEN");
            testCase.verifySubstring(onTip, "Clicking turns the heater OFF");
        end

        function CommandButtonsHaveTooltipsTest(testCase)
            [~, cont] = testCase.addMagnet(false);
            panel = struct(struct(cont).GUIView);
            for button = [panel.HoldButton, panel.ToSetpointButton, panel.RampToZeroButton, panel.SetSetPointButton, panel.SetRampRateButton]
                testCase.verifyNotEmpty(char(strjoin(string(button.Tooltip), "")), button.Text + " has a tooltip");
            end
            testCase.verifySubstring(string(strjoin(string(panel.RampToZeroButton.Tooltip), newline)), "as fast as possible");
        end

        function PressingTheToggleSwitchesTheHeaterTest(testCase)
            [instr, cont] = testCase.addMagnet(true);
            toggle = testCase.toggleOf(cont);
            toggle.Value = true;
            evalc("toggle.ValueChangedFcn(toggle, [])");
            testCase.verifyTrue(instr.GetSwitchHeaterOn());
            testCase.waitFor(1.5);
            testCase.verifyEqual(string(toggle.Text), "Heater ON");
        end

        function RefusedHeaterCommandPutsTheToggleBackTest(testCase)
            %Turning the heater off while ramping is refused: the toggle returns to ON
            [instr, cont] = testCase.addMagnet(true);
            evalc("instr.SetSwitchHeater(true)");
            cont.UpdateDisplayedStatus(testCase.statusStruct("Ramping To Set Point", true, 1, 2));
            toggle = testCase.toggleOf(cont);
            toggle.Value = false;
            try
                evalc("toggle.ValueChangedFcn(toggle, [])");
            catch
            end
            testCase.verifyTrue(toggle.Value);
            testCase.verifyEqual(string(toggle.Text), "Heater ON");
        end

        function StatusFlagsAreGreyUntilInEffectTest(testCase)
            [~, cont] = testCase.addMagnet(true);
            panel = struct(struct(cont).GUIView).GridLayout_StatusInfo;
            quiet = [0.7 0.7 0.7];
            flags = ["Flag_Clamped", "Flag_RateLimited", "Flag_Quench"];
            for tag = flags
                testCase.verifyEqual(findobj(panel, "Tag", char(tag)).FontColor, quiet);
            end

            s = testCase.statusStruct("Clamped", true, 0, 0);
            s.Clamped = true; s.RateLimited = true; s.Quench = false;
            cont.UpdateDisplayedStatus(s);

            testCase.verifyNotEqual(findobj(panel, "Tag", "Flag_Clamped").FontColor, quiet);
            testCase.verifyNotEqual(findobj(panel, "Tag", "Flag_RateLimited").FontColor, quiet);
            testCase.verifyEqual(findobj(panel, "Tag", "Flag_Quench").FontColor, quiet);
        end

        function SetpointBoxUsesTheInstrumentsFieldLimitsTest(testCase)
            [instr, cont] = testCase.addMagnet(true);
            ps = struct(struct(cont).GUIView);
            testCase.verifyEqual(ps.SetpointTEditField.Limits, instr.FieldLimits_T);
        end
    end

    %% Properties (Private)
    properties (Access = private)
        Asked = strings(0, 1);      %Messages ConfirmFcn was given
    end

    %% Methods (Private)
    methods (Access = private)
        function [instr, cont] = addMagnet(testCase, hasSwitch, started)
            %A simulated MercuryIPS with its Magnet Control, with its buttons enabled as after Start (unless started is false)
            if nargin < 3
                started = true;
            end
            pd = testCase.Programme;
            instr = pd.AddInstrument("MercuryIPS", ConnectionType="Debug");
            instr.Connect();                    %Debug connection: simulated data
            pd.RemoveInstrumentControl(instr, "Magnet Control");
            instr.HasPersistentSwitch = hasSwitch;
            cont = pd.AddInstrumentControl(instr, "Magnet Control");
            testCase.Asked = strings(0, 1);
            if started
                cont.MeasurementsStarted([], []);
            end
        end

        function tf = hasLabel(testCase, text)
            fig = testCase.Programme.View.GetUIFigureHandle();
            labels = findall(fig, "Type", "uilabel");
            tf = any(string({labels.Text}) == text);
        end

        function toggle = toggleOf(~, cont)
            %The switch heater toggle on the control's panel (empty if none)
            toggle = struct(cont).GUIView.GetHeaterToggle();
        end

        function waitFor(~, duration_s)
            %Wait with drawnow, which lets the countdown timer run while a uifigure exists (pause does not, when run from a script)
            tStart = tic;
            while toc(tStart) < duration_s
                drawnow;
            end
        end

        function tf = recordAndAnswer(testCase, msg, answer)
            testCase.Asked(end+1, 1) = string(msg);
            tf = answer;
        end

        function s = statusStruct(~, statusString, heaterOn, magnetField, setPoint)
            s = struct("Current_A", 0, "Field_T", 0, "RampRate_Tmin", 0.1, "SetPoint_T", setPoint, "StatusString", statusString, ...
                "MagnetField_T", magnetField, "SwitchHeaterOn", heaterOn, "Clamped", false, "RateLimited", false, "Quench", false);
        end
    end
end
