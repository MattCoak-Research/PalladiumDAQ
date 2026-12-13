classdef test_MercuryITCControl < matlab.unittest.TestCase
    %TEST_MERCURYITCCONTROL Tests the Temperature Control tab on a simulated Mercury iTC: what the panel shows, which boxes are disabled in Auto, and that changes reach the instrument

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
        function ControlIsAddedWithTheInstrumentTest(testCase)
            [~, cont] = testCase.addITC();
            testCase.verifyNotEmpty(cont);
        end

        function PanelIsDisabledUntilTheInstrumentIsConnectedTest(testCase)
            pd = testCase.Programme;
            instr = pd.AddInstrument("MercuryITC", ConnectionType="Debug");
            cont = instr.GetRegisteredControlObjectsFromName("Temperature Control");
            cont = cont(1);
            testCase.verifyEqual(string(testCase.panelState(cont).SensorDropDown.Enable), "off");
        end

        function AutoStateDisablesItsBoxesTest(testCase)
            %Simulated defaults: heater Auto, flow Manual, set point Fixed, PID Auto
            [~, cont] = testCase.addITC();
            ps = testCase.panelState(cont);

            testCase.verifyEqual(string(ps.SensorDropDown.Enable), "on");
            testCase.verifyTrue(ps.HeaterToggle.Value);
            testCase.verifyEqual(string(ps.HeaterEditField.Enable), "off");
            testCase.verifyFalse(ps.FlowToggle.Value);
            testCase.verifyEqual(string(ps.FlowEditField.Enable), "on");
            testCase.verifyFalse(ps.SetPointToggle.Value);
            testCase.verifyEqual(string(ps.SetPointEditField.Enable), "on");
            testCase.verifyTrue(ps.PIDToggle.Value);
            for box = [ps.PEditField, ps.IEditField, ps.DEditField]
                testCase.verifyEqual(string(box.Enable), "off");
            end
        end

        function ToggleColoursAndTextFollowTheStateTest(testCase)
            [instr, cont] = testCase.addITC();
            ps = testCase.panelState(cont);
            testCase.verifyEqual(string(ps.HeaterToggle.Text), "Auto");
            testCase.verifyEqual(string(ps.FlowToggle.Text), "Manual");
            testCase.verifyEqual(string(ps.SetPointToggle.Text), "Fixed");
            autoColour = ps.HeaterToggle.BackgroundColor;
            manualColour = ps.FlowToggle.BackgroundColor;
            testCase.verifyNotEqual(autoColour, manualColour);

            sensors = instr.GetTemperatureSensorAddresses();
            instr.SetFlowAuto(sensors(1), true);
            cont.UpdateData();
            ps = testCase.panelState(cont);
            testCase.verifyEqual(string(ps.FlowToggle.Text), "Auto");
            testCase.verifyEqual(ps.FlowToggle.BackgroundColor, autoColour);
            testCase.verifyEqual(string(ps.FlowEditField.Enable), "off");
        end

        function PressingAToggleSendsTheCommandTest(testCase)
            %Press the Heat toggle (to Manual) as the user would, via its callback
            [instr, cont] = testCase.addITC();
            ps = testCase.panelState(cont);
            sensor = instr.GetTemperatureSensorAddresses();
            testCase.verifyTrue(instr.GetPIDControlEnabled(sensor(1)));

            ps.HeaterToggle.Value = false;
            ps.HeaterToggle.ValueChangedFcn(ps.HeaterToggle, []);

            testCase.verifyFalse(instr.GetPIDControlEnabled(sensor(1)));
            ps = testCase.panelState(cont);
            testCase.verifyEqual(string(ps.HeaterEditField.Enable), "on");
            testCase.verifyEqual(string(ps.HeaterToggle.Text), "Manual");
        end

        function EnteringValuesSendsThemTest(testCase)
            [instr, cont] = testCase.addITC();
            sensor = instr.GetTemperatureSensorAddresses();
            sensor = sensor(1);
            ev = @(v) Palladium.Events.ValueChangedEventData(v);

            cont.HeaterModeChanged([], ev(false));
            cont.HeaterValueChanged([], ev(25));
            cont.FlowValueChanged([], ev(40));
            cont.SetPointValueChanged([], ev(4.2));
            cont.PIDModeChanged([], ev(false));
            cont.PIDValueChanged([], ev(struct("Term", "P", "Value", 50)));

            s = instr.GetLoopStatus(sensor);
            testCase.verifyEqual([s.HeaterPercent, s.FlowPercent, s.SetPoint_K, s.P], [25, 40, 4.2, 50]);
            ps = testCase.panelState(cont);
            testCase.verifyEqual(ps.HeaterEditField.Value, 25);
            testCase.verifyEqual(ps.PEditField.Value, 50);
            testCase.verifyEqual(string(ps.PEditField.Enable), "on");
        end

        function FailedCommandIsRaisedAndPanelShowsTheTrueStateTest(testCase)
            [~, cont] = testCase.addITC();
            ev = @(v) Palladium.Events.ValueChangedEventData(v);

            testCase.verifyError(@() cont.HeaterValueChanged([], ev(150)), "MATLAB:validators:mustBeInRange");

            ps = testCase.panelState(cont);
            testCase.verifyEqual(ps.HeaterEditField.Value, 0.14, AbsTol=1e-12);
        end

        function PanelIsDisabledUntilMeasurementsStartAndAgainAfterStopTest(testCase)
            pd = testCase.Programme;
            instr = pd.AddInstrument("MercuryITC", ConnectionType="Debug");
            instr.Connect();
            cont = instr.GetRegisteredControlObjectsFromName("Temperature Control");
            cont = cont(1);
            cont.UpdateData();      %a status read before Start (e.g. by a script) does not enable it
            ps = testCase.panelState(cont);
            testCase.verifyEqual(string(ps.HeaterToggle.Enable), "off");
            testCase.verifyEqual(string(ps.FlowEditField.Enable), "off");

            cont.MeasurementsStarted([], []);
            cont.UpdateData();
            ps = testCase.panelState(cont);
            testCase.verifyEqual(string(ps.HeaterToggle.Enable), "on");
            testCase.verifyEqual(string(ps.FlowEditField.Enable), "on");

            cont.MeasurementsStopped([], []);
            ps = testCase.panelState(cont);
            testCase.verifyEqual(string(ps.HeaterToggle.Enable), "off");
            testCase.verifyEqual(string(ps.FlowEditField.Enable), "off");
            testCase.verifyEqual(string(ps.SensorDropDown.Enable), "off");
        end

        function QuickSweepStartsARampAndShowsItTest(testCase)
            %Simulated set point starts at 1.5 K: ramp to 5 K in 10 minutes
            [instr, cont] = testCase.addITC();
            sensor = instr.GetTemperatureSensorAddresses();

            cont.QuickRampStartRequested([], Palladium.Events.ValueChangedEventData(struct("Target_K", 5, "Time_min", 10)));

            s = instr.GetLoopStatus(sensor(1));
            testCase.verifyTrue(s.RampEnabled);
            testCase.verifyEqual(s.RampRate_KPerMin, 0.35, AbsTol=1e-9);
            ps = testCase.panelState(cont);
            testCase.verifySubstring(string(ps.QuickStatusLabel.Text), "Ramping to 5 K");
            testCase.verifyEqual(string(ps.QuickStopButton.Enable), "on");
        end

        function QuickSweepStopHoldsTheSetpointTest(testCase)
            [instr, cont] = testCase.addITC();
            sensor = instr.GetTemperatureSensorAddresses();
            cont.QuickRampStartRequested([], Palladium.Events.ValueChangedEventData(struct("Target_K", 5, "Time_min", 10)));

            cont.QuickRampStopRequested([], []);

            testCase.verifyFalse(instr.GetLoopStatus(sensor(1)).RampEnabled);
            ps = testCase.panelState(cont);
            testCase.verifyEqual(string(ps.QuickStatusLabel.Text), "");
            testCase.verifyEqual(string(ps.QuickStopButton.Enable), "off");
        end

        function QuickSweepFinishesAtTheTargetAndTurnsRampModeOffTest(testCase)
            [instr, cont] = testCase.addITC();
            sensor = instr.GetTemperatureSensorAddresses();
            cont.QuickRampStartRequested([], Palladium.Events.ValueChangedEventData(struct("Target_K", 2.5, "Time_min", 0.03)));
            pause(2.5);

            cont.UpdateData();

            s = instr.GetLoopStatus(sensor(1));
            testCase.verifyFalse(s.RampEnabled, "Ramp mode is turned off so later changes are not ramped");
            testCase.verifyEqual(s.SetPoint_K, 2.5, AbsTol=1e-9);
            ps = testCase.panelState(cont);
            testCase.verifySubstring(string(ps.QuickStatusLabel.Text), "Reached 2.5 K");
        end

        function ChangingTheSetpointDuringAQuickRampEndsItTest(testCase)
            [instr, cont] = testCase.addITC();
            sensor = instr.GetTemperatureSensorAddresses();
            cont.QuickRampStartRequested([], Palladium.Events.ValueChangedEventData(struct("Target_K", 5, "Time_min", 10)));

            cont.SetPointValueChanged([], Palladium.Events.ValueChangedEventData(3));

            s = instr.GetLoopStatus(sensor(1));
            testCase.verifyFalse(s.RampEnabled);
            testCase.verifyEqual(s.SetPoint_K, 3);
        end

        function QuickSweepNeedsStartLikeTheRestOfThePanelTest(testCase)
            pd = testCase.Programme;
            instr = pd.AddInstrument("MercuryITC", ConnectionType="Debug");
            cont = instr.GetRegisteredControlObjectsFromName("Temperature Control");
            cont = cont(1);
            ps = testCase.panelState(cont);
            for control = [ps.QuickStartButton, ps.QuickStopButton, ps.QuickTargetEditField, ps.QuickTimeEditField]
                testCase.verifyEqual(string(control.Enable), "off");
            end

            instr.Connect();
            cont.MeasurementsStarted([], []);
            cont.UpdateData();
            ps = testCase.panelState(cont);
            testCase.verifyEqual(string(ps.QuickStartButton.Enable), "on");
            testCase.verifyEqual(string(ps.QuickTargetEditField.Enable), "on");
            testCase.verifyEqual(string(ps.QuickStopButton.Enable), "off", "Nothing to stop yet");
        end

        function PressingStartRampSendsTheBoxValuesTest(testCase)
            [instr, cont] = testCase.addITC();
            sensor = instr.GetTemperatureSensorAddresses();
            ps = testCase.panelState(cont);
            ps.QuickTargetEditField.Value = 4;
            ps.QuickTimeEditField.Value = 5;

            ps.QuickStartButton.ButtonPushedFcn(ps.QuickStartButton, []);

            s = instr.GetLoopStatus(sensor(1));
            testCase.verifyTrue(s.RampEnabled);
            testCase.verifyEqual(s.RampRate_KPerMin, (4 - 1.5) / 5, AbsTol=1e-9);
        end

        function PropertyChangeIsLoggedWithTheNameAndNewValueTest(testCase)
            [instr, ~] = testCase.addITC();

            instr.Name = "MyITC";
            instr.Channel_1_Alias = "Sample";

            logFiles = dir(fullfile(TestHelpers.TestingPaths.DataFilesDir(), "Logs", "*.txt"));
            testCase.assertNotEmpty(logFiles);
            logText = strjoin(arrayfun(@(f) string(fileread(fullfile(f.folder, f.name))), logFiles), newline);
            testCase.verifySubstring(logText, "MyITC: Name = MyITC");
            testCase.verifySubstring(logText, "MyITC: Channel_1_Alias = Sample");
        end

        function TemperatureBoxesShowNoTrailingZerosTest(testCase)
            %51 K shows as "51 K", but the instrument's 4 decimals are still shown when used
            [~, cont] = testCase.addITC();
            ps = testCase.panelState(cont);
            for box = [ps.SetPointEditField, ps.QuickTargetEditField]
                testCase.verifyEqual(sprintf(box.ValueDisplayFormat, 51), '51 K');
                testCase.verifyEqual(sprintf(box.ValueDisplayFormat, 1.5), '1.5 K');
                testCase.verifyEqual(sprintf(box.ValueDisplayFormat, 1234.5678), '1234.5678 K');
            end
        end

        function SensorDropDownOffersTheCatalogueAndSwitchesTest(testCase)
            [~, cont] = testCase.addITC();
            ps = testCase.panelState(cont);
            testCase.verifyEqual(string(ps.SensorDropDown.Items), ["DB7.T1", "DB6.T1", "MB1.T1"]);

            cont.SensorChanged([], Palladium.Events.ValueChangedEventData("MB1.T1"));

            ps = testCase.panelState(cont);
            testCase.verifyEqual(string(ps.SensorDropDown.Value), "MB1.T1");
        end
    end

    %% Methods (Private)
    methods (Access = private)
        function [instr, cont] = addITC(testCase)
            %A simulated, connected Mercury iTC with its Temperature Control, showing its first status
            pd = testCase.Programme;
            instr = pd.AddInstrument("MercuryITC", ConnectionType="Debug");
            instr.Connect();
            cont = instr.GetRegisteredControlObjectsFromName("Temperature Control");
            cont = cont(1);
            cont.MeasurementsStarted([], []);       %as the Start button does
            cont.UpdateData();
        end

        function ps = panelState(~, cont)
            %The panel's components (private properties, read with struct)
            ps = struct(struct(cont).GUIView);
        end
    end
end
