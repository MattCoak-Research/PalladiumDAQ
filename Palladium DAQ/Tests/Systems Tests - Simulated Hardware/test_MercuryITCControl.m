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
