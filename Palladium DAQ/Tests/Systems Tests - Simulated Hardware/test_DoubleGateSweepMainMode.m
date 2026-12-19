classdef test_DoubleGateSweepMainMode < matlab.unittest.TestCase
    %TEST_DOUBLEGATESWEEPMAINMODE Tests the Double 2450 Gate Sweep control's Main instrument modes - source voltage and measure current (the original), or source current and measure voltage - with simulated Keithley 2450s

    %% Properties
    properties
        ConfigPath;     %Test config, relative to the Palladium.m folder
        Programme;      %The Palladium instance under test, with its GUI
    end

    %% Methods (TestClassSetup)
    methods (TestClassSetup)
        function fixturesSetup(testCase)
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(fileparts(mfilename('fullpath')), "..", "Helpers")));
            testCase.applyFixture(TestHelpers.ProgrammeOutputFixture);
            testCase.ConfigPath = fullfile("Tests", "TestingConfig.json");
        end
    end

    %% Methods (TestMethodSetup)
    methods (TestMethodSetup)
        function setup(testCase)
            pd = Palladium(ConfigFilePath=testCase.ConfigPath);
            testCase.addTeardown(@() pd.Close());
            testCase.Programme = pd;

            %Errors are answered, and counted - none are expected
            Palladium.Logging.Logger.TestDialogResponse("set", "Ignore");
            testCase.addTeardown(@() Palladium.Logging.Logger.TestDialogResponse("set", ""));
            testCase.addTeardown(@() testCase.verifyEqual(Palladium.Logging.Logger.TestDialogResponse("count"), 0, "No error dialogues"));
        end
    end

    %% Methods (Test)
    methods (Test)
        function CurrentModeCommandsTest(testCase)
            %Source current: the measure function is set first, the
            %current is sourced with the voltage limit, and the measure
            %range is the voltage limit
            gs = testCase.headlessControl();
            gs.SetMode("SourceIMeasureV");
            gs.BiasCurrent_A = 1e-6;
            gs.ComplianceVoltage_V = 2;
            gs.NPLC = 0.1;
            gs.MainFourWire = true;
            gs.AutoZero = false;
            gs.SourceReadback = true;

            testCase.verifyEqual(gs.MainFunctionCommands(), ["smu.measure.func = smu.FUNC_DC_VOLTAGE"; "smu.source.func = smu.FUNC_DC_CURRENT"]);
            testCase.verifyEqual(gs.MainLevelCommands(801), [
                "smu.measure.autorange = smu.OFF"
                "smu.measure.range = " + nts(2)
                "smu.source.autorange = smu.OFF"
                "smu.source.range = " + nts(1e-6)
                "smu.source.level = " + nts(1e-6)
                "smu.source.vlimit.level = " + nts(2)
                "smu.measure.nplc = " + nts(0.1)
                "smu.measure.autozero.enable = smu.OFF"
                "smu.measure.autozero.once()"
                "smu.source.readback = smu.ON"
                "smu.measure.sense = smu.SENSE_4WIRE"
                "digio.line[6].mode = digio.MODE_DIGITAL_IN"
                "smu.source.output = smu.ON"
                "measBuffer = buffer.make(801)"]);
        end

        function CurrentModeSmallestRangeTest(testCase)
            %A zero bias uses the smallest current range, 10 nA
            gs = testCase.headlessControl();
            gs.SetMode("SourceIMeasureV");
            gs.BiasCurrent_A = 0;
            cmds = gs.MainLevelCommands(10);
            testCase.verifyTrue(any(cmds == "smu.source.range = " + nts(10e-9)));
        end

        function GuiFieldLimitsTest(testCase)
            %The fields only take what their tooltips say the 2450 can be
            %set to - the Main's bias and limit following the mode
            pd = testCase.Programme;
            main = pd.AddInstrument("Keithley2450", ConnectionType="Debug");
            cont = pd.AddInstrumentControl(main, "Double 2450 Gate Sweep");
            warning("off", "MATLAB:structOnObject");
            testCase.addTeardown(@() warning("on", "MATLAB:structOnObject"));
            gui = struct(struct(cont).GUIView);

            %Gate
            testCase.verifyEqual(gui.CompliancemAEditField_2.Limits, [1e-6 1050], "AbsTol", 1e-12);
            testCase.verifyEqual(gui.BaselineVEditField.Limits, [-210 210]);
            testCase.verifyEqual(gui.PulseWidthsEditField.Limits, [1e-3 Inf]);
            testCase.verifyEqual(gui.NPLCEditField.Limits, [0.01 10]);

            %Main, source V
            testCase.verifyEqual(gui.BiasVEditField.Limits, [-210 210]);
            testCase.verifyEqual(gui.CompliancemAEditField.Limits, [1e-6 1050], "AbsTol", 1e-12);

            %Main, source I
            testCase.changeMode(gui, "SourceIMeasureV");
            testCase.verifyEqual(gui.BiasVEditField.Limits, [-1.05e6 1.05e6], "RelTol", 1e-12);
            testCase.verifyEqual(gui.CompliancemAEditField.Limits, [0.02 210]);

            %A value outside is refused, the edge is taken
            testCase.verifyError(@() set(gui.CompliancemAEditField, "Value", 0.001), ?MException);
            testCase.verifyError(@() set(gui.BaselineVEditField, "Value", 211), ?MException);
            testCase.verifyError(@() set(gui.NPLCEditField, "Value", 20), ?MException);
            gui.CompliancemAEditField.Value = 0.02;
            gui.BaselineVEditField.Value = -210;

            %Back to source V: its own limits, and the values it had
            testCase.changeMode(gui, "SourceVMeasureI");
            testCase.verifyEqual(gui.BiasVEditField.Limits, [-210 210]);
            testCase.verifyEqual(gui.CompliancemAEditField.Limits, [1e-6 1050], "AbsTol", 1e-12);
            testCase.verifyError(@() set(gui.CompliancemAEditField, "Value", 0), ?MException);
        end

        function GuiModeChangeTest(testCase)
            %Changing the drop-down relabels the fields, shows each
            %mode's own remembered values, and sets the control's mode
            pd = testCase.Programme;
            main = pd.AddInstrument("Keithley2450", ConnectionType="Debug");
            cont = pd.AddInstrumentControl(main, "Double 2450 Gate Sweep");
            warning("off", "MATLAB:structOnObject");
            testCase.addTeardown(@() warning("on", "MATLAB:structOnObject"));
            gui = struct(struct(cont).GUIView);
            testCase.verifyEqual(cont.MainMode, "SourceVMeasureI", "Voltage mode is the default");
            testCase.verifyEqual(gui.BiasVEditFieldLabel.Text, 'Bias (V)');
            testCase.verifyEqual(gui.CompliancemAEditFieldLabel.Text, 'Compliance (mA)');

            gui.BiasVEditField.Value = 2;
            gui.CompliancemAEditField.Value = 0.5;
            testCase.changeMode(gui, "SourceIMeasureV");
            testCase.verifyEqual(cont.MainMode, "SourceIMeasureV");
            testCase.verifyEqual(string(gui.BiasVEditFieldLabel.Text), "Bias (" + char(181) + "A)");
            testCase.verifyEqual(gui.CompliancemAEditFieldLabel.Text, 'Compliance (V)');
            testCase.verifyEqual(gui.BiasVEditField.Value, 0, "Current mode starts from zero bias, not the voltage");
            testCase.verifyEqual(gui.CompliancemAEditField.Value, 1);
            testCase.verifyEqual(gui.CompliancemAEditField.Limits, Palladium.Instruments.Controls.Keithley2450_Double_GateSweep.VoltageLimitRange_V, "The voltage limit field only takes what the 2450 can be set to");
            testCase.verifyEqual(gui.CompliancemAEditField.Limits, [0.02 210]);

            gui.BiasVEditField.Value = 5;
            testCase.changeMode(gui, "SourceVMeasureI");
            testCase.verifyEqual(cont.MainMode, "SourceVMeasureI");
            testCase.verifyEqual(gui.BiasVEditField.Value, 2, "Voltage mode's own values are back");
            testCase.verifyEqual(gui.CompliancemAEditField.Value, 0.5);
            testCase.verifyEqual(gui.CompliancemAEditField.Limits, [1e-6 1050], "AbsTol", 1e-12, "The current limit (mA) has its own range, not the voltage limit's");
        end

        function GuiTooltipsTest(testCase)
            %Every edit field has a tooltip, and the Main's bias and limit
            %ones follow the mode, each giving the limits of what it takes
            pd = testCase.Programme;
            main = pd.AddInstrument("Keithley2450", ConnectionType="Debug");
            cont = pd.AddInstrumentControl(main, "Double 2450 Gate Sweep");
            warning("off", "MATLAB:structOnObject");
            testCase.addTeardown(@() warning("on", "MATLAB:structOnObject"));
            gui = struct(struct(cont).GUIView);
            tip = @(name) strjoin(string(gui.(name).Tooltip), " ");

            fields = ["BiasVEditField", "CompliancemAEditField", "CompliancemAEditField_2", "BaselineVEditField", "StepSizeVEditField", ...
                "NoofStepsEditField", "PulseWidthsEditField", "OffTimesEditField", "NPLCEditField", "MinVEditField", "MaxVEditField"];
            for name = fields
                testCase.verifyNotEqual(strlength(tip(name)), 0, name + " has a tooltip (voltage mode)");
            end
            testCase.verifySubstring(tip("BiasVEditField"), "bias voltage, -210 V to 210 V");
            testCase.verifySubstring(tip("CompliancemAEditField"), "current compliance limit, 0.000001 mA to 1050 mA");
            testCase.verifySubstring(tip("OffTimesEditField"), "gap between points");
            testCase.verifyEqual(contains(tip("OffTimesEditField"), "clamped"), false, "Nothing clamps the off time - the field's minimum is its limit");
            testCase.verifySubstring(tip("PulseWidthsEditField"), "1 ms minimum");

            testCase.changeMode(gui, "SourceIMeasureV");
            for name = fields
                testCase.verifyNotEqual(strlength(tip(name)), 0, name + " has a tooltip (current mode)");
            end
            testCase.verifySubstring(tip("BiasVEditField"), "bias current");
            testCase.verifySubstring(tip("CompliancemAEditField"), "voltage compliance limit, 0.02 V to 210 V");

            testCase.changeMode(gui, "SourceVMeasureI");
            testCase.verifySubstring(tip("CompliancemAEditField"), "current compliance limit", "Back to the voltage mode's tooltips");
        end

        function GuiSenseModeIsSentWithTheRunTest(testCase)
            %The 2 Wire / 4 Wire drop-down (4 Wire by default) sets how the Main instrument senses, in the commands sent when the sweep is configured
            pd = testCase.Programme;
            main = pd.AddInstrument("Keithley2450", ConnectionType="Debug");
            pd.AddInstrument("Keithley2450", ConnectionType="Debug");
            cont = pd.AddInstrumentControl(main, "Double 2450 Gate Sweep");
            warning("off", "MATLAB:structOnObject");
            testCase.addTeardown(@() warning("on", "MATLAB:structOnObject"));
            view = struct(cont).GUIView;
            wires = findobj(struct(view).GridLayout2, "Tag", "WiresDropDown");
            testCase.assertNotEmpty(wires, "The drop-down is there");
            testCase.verifyTrue(wires.Value, "4 Wire is the default");
            testCase.verifyTrue(cont.MainFourWire);

            %Run the (simulated) sweep from the GUI, and wait for it to finish
            wires.Value = false;
            pd.Start();
            view.RunSweep();
            testCase.verifyTrue(testCase.waitUntil(@() ~cont.MainFourWire), "Run sends the 2 Wire choice to the control");
            testCase.verifyTrue(any(strcmp(cont.MainLevelCommands(801), "smu.measure.sense = smu.SENSE_2WIRE")), "and its configuration commands set 2 wire sensing");
            testCase.verifyTrue(testCase.waitUntil(@() string(struct(view).NPLCEditField.Enable) == "on"), "The sweep finishes, ready to Run again");
        end

        function HeadersTest(testCase)
            %Current mode renames the Main instrument's two columns, in
            %the same positions
            gs = testCase.headlessControl();
            testCase.verifyEqual(gs.GetHeaderNames(), ["Gate_Voltage_V", "Current_A", "Gate_Leakage_Current_A", "Bias_Voltage_V", "Time_s", "Time_Gate_Instr_s"]);

            gs.SetMode("SourceIMeasureV");
            testCase.verifyEqual(gs.GetHeaderNames(), ["Gate_Voltage_V", "Voltage_V", "Gate_Leakage_Current_A", "Bias_Current_A", "Time_s", "Time_Gate_Instr_s"]);
        end

        function InvalidCurrentModeSettingsTest(testCase)
            %Settings outside the instrument's limits are rejected before
            %anything is sourced
            gs = testCase.headlessControl();
            gs.SetMode("SourceIMeasureV");
            gs.ValidateSweepSettings();     %The defaults are fine

            gs.ComplianceVoltage_V = 300;
            testCase.verifyError(@() gs.ValidateSweepSettings(), "Keithley2450_Double_GateSweep:NothingSourced");

            %The voltage limit's range is 0.02 V to 210 V (Reference Manual)
            gs.ComplianceVoltage_V = 0.001;
            testCase.verifyError(@() gs.ValidateSweepSettings(), "Keithley2450_Double_GateSweep:NothingSourced");
            gs.ComplianceVoltage_V = 0.02;
            gs.ValidateSweepSettings();     %The smallest limit is allowed

            gs.ComplianceVoltage_V = 1;
            gs.BiasCurrent_A = 2;
            testCase.verifyError(@() gs.ValidateSweepSettings(), "Keithley2450_Double_GateSweep:NothingSourced");

            gs.BiasCurrent_A = 0.2;
            gs.ComplianceVoltage_V = 30;    %Over 21 V, the most the 2450 can source above 105 mA
            testCase.verifyError(@() gs.ValidateSweepSettings(), "Keithley2450_Double_GateSweep:NothingSourced");
        end

        function RunCurrentModeColumnsTest(testCase)
            %A simulated sweep in current mode has voltage and bias
            %current columns in place of current and bias voltage
            gs = testCase.headlessControl();
            gs.SetMode("SourceIMeasureV");
            gs.NumPulses = 10;
            gs.PulseWidth_s = 0.001;
            gs.FileSettings.SaveSweepFile = false;

            [sweepData, data] = gs.Run();

            testCase.verifySize(sweepData, [11, 6]);
            testCase.verifyTrue(isfield(data, "Voltage_V") && isfield(data, "Bias_Current_A"));
            testCase.verifyFalse(isfield(data, "Current_A") || isfield(data, "Bias_Voltage_V"));
        end

        function RunVoltageModeColumnsTest(testCase)
            %The default mode's columns are unchanged
            gs = testCase.headlessControl();
            gs.NumPulses = 10;
            gs.PulseWidth_s = 0.001;
            gs.FileSettings.SaveSweepFile = false;

            [sweepData, data] = gs.Run();

            testCase.verifySize(sweepData, [11, 6]);
            testCase.verifyTrue(isfield(data, "Current_A") && isfield(data, "Bias_Voltage_V"));
            testCase.verifyFalse(isfield(data, "Voltage_V") || isfield(data, "Bias_Current_A"));
        end

        function StateAfterAStoppedSweepIsDescribedTest(testCase)
            %When a sweep is stopped before it finishes, the buffers' readings and the instruments' errors say why
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(fileparts(mfilename("fullpath")), "..", "Unit Tests", "data", "Instrument Testing")));
            main = InstrumentTestingInstruments.RecordingKeithley2450();
            gate = InstrumentTestingInstruments.RecordingKeithley2450();
            mainConnection = InstrumentTestingInstruments.FakeDeviceHandle();
            mainConnection.QueryResponses("print(measBuffer.n)") = "0";
            mainConnection.QueryResponses("print(eventlog.getcount(eventlog.SEV_ERROR))") = "1";
            mainConnection.QueryResponses("print(eventlog.next(eventlog.SEV_ERROR))") = sprintf("5078	Cannot make measurements	2	0	0	0");
            gateConnection = InstrumentTestingInstruments.FakeDeviceHandle();
            gateConnection.QueryResponses("print(gateBuffer.n)") = "801";
            gateConnection.QueryResponses("print(eventlog.getcount(eventlog.SEV_ERROR))") = "0";
            main.SetDeviceHandleForTest(mainConnection);
            gate.SetDeviceHandleForTest(gateConnection);
            main.Language = main.LanguageType("TSP");
            gate.Language = gate.LanguageType("TSP");
            gs = Palladium.Instruments.Controls.Keithley2450_Double_GateSweep(Instrument=main, SecondInstrument=gate);

            description = gs.DescribeInstrumentsAfterStop();

            testCase.verifySubstring(description, "measBuffer holds 0 readings");
            testCase.verifySubstring(description, "5078 Cannot make measurements");
            testCase.verifySubstring(description, "gateBuffer holds 801 readings, no instrument errors logged");
        end

        function VoltageModeCommandsUnchangedTest(testCase)
            %The default mode sends the commands it always has, in the
            %same order
            gs = testCase.headlessControl();
            gs.Bias_V = 0.5;
            gs.Compliance2450_A = 1e-4;
            gs.NPLC = 0.01;
            gs.MainFourWire = false;
            gs.AutoZero = true;
            gs.SourceReadback = false;

            testCase.verifyEqual(gs.MainFunctionCommands(), "smu.source.func = smu.FUNC_DC_VOLTAGE");
            testCase.verifyEqual(gs.MainLevelCommands(801), [
                "smu.source.autorange = smu.OFF"
                "smu.source.range = " + nts(0.5)
                "smu.source.level = " + nts(0.5)
                "smu.source.ilimit.level = " + nts(1e-4)
                "smu.measure.func = smu.FUNC_DC_CURRENT"
                "smu.measure.autorange = smu.OFF"
                "smu.measure.range = " + nts(1e-4)
                "smu.measure.nplc = " + nts(0.01)
                "smu.measure.autozero.enable = smu.ON"
                "smu.source.readback = smu.OFF"
                "smu.measure.sense = smu.SENSE_2WIRE"
                "digio.line[6].mode = digio.MODE_DIGITAL_IN"
                "smu.source.output = smu.ON"
                "measBuffer = buffer.make(801)"]);
        end
    end

    %% Methods (Private)
    methods (Access = private)
        function changeMode(~, gui, mode)
            %Choose a mode in the GUI's drop-down as the user would
            %(setting Value alone does not run its callback)
            previous = gui.ModeDropDown.Value;
            gui.ModeDropDown.Value = mode;
            gui.ModeDropDown.ValueChangedFcn(gui.ModeDropDown, struct("PreviousValue", previous, "Value", mode));
        end

        function ok = waitUntil(~, condition)
            %True once the condition holds, checking for up to 10 s while MATLAB handles the timers and callbacks
            ok = false;
            deadline = tic;
            while toc(deadline) < 10
                if condition()
                    ok = true;
                    return;
                end
                pause(0.1);
            end
        end

        function gs = headlessControl(testCase)
            %A control with a simulated Main and Gate, driven without a GUI
            pd = testCase.Programme;
            main = pd.AddInstrument("Keithley2450", ConnectionType="Debug");
            gate = pd.AddInstrument("Keithley2450", ConnectionType="Debug");
            main.Connect();     %Puts the Debug instruments in simulation mode
            gate.Connect();
            gs = Palladium.Instruments.Controls.Keithley2450_Double_GateSweep(Instrument=main, SecondInstrument=gate);
        end
    end
end

function s = nts(value)
%The number as it is sent in a command
s = Palladium.Core.Instrument.NumberToCommandString(value);
end
