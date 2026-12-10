classdef test_Keithley2450 < matlab.unittest.TestCase
    %TEST_KEITHLEY2450 Tests the Keithley 2450 driver's Sweep Control limits and default VISA address
    %The voltage limit is the most the instrument will output: 210 V, the
    %overvoltage protection level, or 42 V without the interlock. The
    %driver is given a fake connection (FakeDeviceHandle) with set replies,
    %through the RecordingKeithley2450 test subclass.

    %% Properties (TestParameter)
    properties (TestParameter)
        %The queries and replies for each command set: protection level, then interlock (engaged, not engaged)
        Language = struct( ...
            "SCPI", struct("Name", "SCPI", "OVPQuery", "SOUR:VOLT:PROT?", "OVP40", "PROT40", "OVPNone", "NONE", ...
                "InterlockQuery", "OUTP:INT:TRIP?", "Engaged", "1", "NotEngaged", "0"), ...
            "TSP", struct("Name", "TSP", "OVPQuery", "print(smu.source.getattribute(smu.FUNC_DC_VOLTAGE, smu.ATTR_SRC_PROTECT_LEVEL))", ...
                "OVP40", "smu.PROTECT_40V", "OVPNone", "smu.PROTECT_NONE", ...
                "InterlockQuery", "print(smu.interlock.tripped)", "Engaged", "smu.ON", "NotEngaged", "smu.OFF"));
    end

    %% Methods (TestClassSetup)
    methods (TestClassSetup)
        function pathSetup(testCase)
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(fileparts(mfilename("fullpath")), "..", "data", "Instrument Testing")));
        end
    end

    %% Methods (Test)
    methods (Test)
        function VoltageLimitTest(testCase, Language)
            %They used to be fixed at 50 V, whatever the instrument allowed
            limit = @(ovp, interlock) testCase.voltageLimit(Language, ovp, interlock);

            testCase.verifyEqual(limit(Language.OVPNone, Language.Engaged), 210, "The 2450's maximum");
            testCase.verifyEqual(limit(Language.OVP40, Language.Engaged), 40, "The protection level");
            testCase.verifyEqual(limit(Language.OVPNone, Language.NotEngaged), 42, "Limited without the interlock");
            testCase.verifyEqual(limit(Language.OVP40, Language.NotEngaged), 40, "The lower of the two");
        end

        function SweepLimitsTest(testCase)
            %Voltage from GetSourceVoltageLimit, current the 2450's 1.05 A.
            %Connected in Debug mode, which sets the source and measure modes
            instr = InstrumentTestingInstruments.RecordingKeithley2450();
            instr.Connection_Type = Palladium.Enums.ConnectionType.Debug;
            evalc("instr.Connect()");
            instr.SetSourceModeForTest("Current");
            [units, limits] = instr.GetSweepUnitsString();
            testCase.verifyEqual(units, "A");
            testCase.verifyEqual(limits, [-1.05, 1.05]);

            %In Debug mode, as when not connected: the most it can source
            instr.SetSourceModeForTest("Voltage");
            [units, limits] = instr.GetSweepUnitsString();
            testCase.verifyEqual(units, "V");
            testCase.verifyEqual(limits, [-210, 210]);
        end

        function UnreadableLimitFallsBackTest(testCase)
            %A reply that can't be read gives the 2450's maximum, with a warning
            instr = InstrumentTestingInstruments.RecordingKeithley2450();
            instr.Language = instr.LanguageType("SCPI");
            connection = InstrumentTestingInstruments.FakeDeviceHandle();
            connection.QueryResponses("SOUR:VOLT:PROT?") = "garbled";
            instr.SetDeviceHandleForTest(connection);

            evalc("limit = instr.GetSourceVoltageLimit();");

            testCase.verifyEqual(limit, 210);
        end

        function MeasureWithOutputOffIn4WireIsNaNWithoutAnErrorTest(testCase)
            %The instrument can't read with the output off in 4-wire or Ohms mode, so the query asks it not to try (it prints SKIPPED) - once a sweep Control had turned the output off, every tick used to make an error
            instr = InstrumentTestingInstruments.RecordingKeithley2450();
            instr.Language = instr.LanguageType("TSP");
            connection = InstrumentTestingInstruments.FakeDeviceHandle();
            connection.QueryResponse = sprintf("SKIPPED	0	0	0");
            instr.SetDeviceHandleForTest(connection);

            evalc("dataRow = instr.Measure();");

            testCase.verifyEqual(dataRow, [NaN, NaN, 0]);
            testCase.verifySubstring(connection.QueriedCommands(end), "smu.source.output == smu.OFF", "The check is made on the instrument");

            %Reading again once the output is on
            connection.QueryResponse = sprintf("1.5e-5	2	0	0");
            testCase.verifyEqual(instr.Measure(), [1.5e-5, 2, 0]);
        end

        function MeasureSaysOnceThatReadingIsSkippedTest(testCase)
            instr = InstrumentTestingInstruments.RecordingKeithley2450();
            instr.Language = instr.LanguageType("TSP");
            connection = InstrumentTestingInstruments.FakeDeviceHandle();
            connection.QueryResponse = sprintf("SKIPPED	0	0	0");
            instr.SetDeviceHandleForTest(connection);
            Palladium.Logging.Logger.ResetForTest();
            testCase.addTeardown(@() Palladium.Logging.Logger.ResetForTest());

            output = evalc("instr.Measure(); instr.Measure(); instr.Measure();");

            testCase.verifyEqual(count(output, "output is off"), 1);
        end

        function RefreshModesReadsTheInstrumentAgainTest(testCase)
            %The modes are read when connecting, and went out of date when a sweep Control changed them - so the compliance level was asked for the wrong function
            instr = InstrumentTestingInstruments.RecordingKeithley2450();
            instr.Language = instr.LanguageType("TSP");
            instr.SetSourceModeForTest("Voltage");
            connection = InstrumentTestingInstruments.FakeDeviceHandle();
            connection.QueryResponses("print(smu.source.func)") = "smu.FUNC_DC_CURRENT";
            connection.QueryResponses("print(smu.measure.func)") = "smu.FUNC_DC_VOLTAGE";
            connection.QueryResponses("print(smu.measure.unit)") = "smu.UNIT_VOLT";
            instr.SetDeviceHandleForTest(connection);

            instr.RefreshModes();

            testCase.verifyEqual(instr.SourceMode, instr.SourceType("Current"));
            testCase.verifyEqual(instr.MeasMode, instr.MeasType("Voltage"));
        end

        function ActiveBufferIsNotedAndPutBackTest(testCase)
            %A reset (e.g. by the Double Gate Sweep) sets the front panel's buffer to defbuffer1: the buffer in use is kept on the instrument before, and put back after
            instr = InstrumentTestingInstruments.RecordingKeithley2450();
            instr.Language = instr.LanguageType("TSP");
            connection = InstrumentTestingInstruments.FakeDeviceHandle();
            instr.SetDeviceHandleForTest(connection);

            instr.RememberActiveBuffer();
            instr.RestoreActiveBuffer();

            testCase.verifyEqual(connection.WrittenCommands(1), "palladiumPreviousActiveBuffer = display.activebuffer");
            testCase.verifySubstring(connection.WrittenCommands(2), "display.activebuffer = palladiumPreviousActiveBuffer");
            testCase.verifySubstring(connection.WrittenCommands(2), "pcall", "Putting it back can't raise an error on the instrument");
            testCase.verifySubstring(connection.WrittenCommands(2), "~= nil", "Nothing happens if no buffer was noted");
        end

        function ActiveBufferIsLeftAloneInSCPITest(testCase)
            %The sweep needs TSP; in SCPI there is no variable to hold the buffer, so nothing is sent
            instr = InstrumentTestingInstruments.RecordingKeithley2450();
            instr.Language = instr.LanguageType("SCPI");
            connection = InstrumentTestingInstruments.FakeDeviceHandle();
            instr.SetDeviceHandleForTest(connection);

            instr.RememberActiveBuffer();
            instr.RestoreActiveBuffer();

            testCase.verifyEmpty(connection.WrittenCommands);
        end

        function DefaultVISAAddressIsAPatternTest(testCase)
            %Not one particular instrument's address, as it was
            instr = Palladium.Instruments.Keithley2450();
            testCase.verifyEqual(string(instr.VISA_Address), "USB0::0x05E6::0x2450::SERIALNUMBER::0::INSTR");
        end
    end

    %% Methods (Private)
    methods (Access = private)
        function limit = voltageLimit(~, language, ovpReply, interlockReply)
            %GetSourceVoltageLimit, with the instrument giving these replies
            instr = InstrumentTestingInstruments.RecordingKeithley2450();
            instr.Language = instr.LanguageType(language.Name);
            connection = InstrumentTestingInstruments.FakeDeviceHandle();
            connection.QueryResponses(language.OVPQuery) = ovpReply;
            connection.QueryResponses(language.InterlockQuery) = interlockReply;
            instr.SetDeviceHandleForTest(connection);
            limit = instr.GetSourceVoltageLimit();
        end
    end
end
