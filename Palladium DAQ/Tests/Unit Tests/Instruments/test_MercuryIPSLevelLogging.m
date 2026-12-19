classdef test_MercuryIPSLevelLogging < matlab.unittest.TestCase
    %TEST_MERCURYIPSLEVELLOGGING Tests that the MercuryiPS writes its helium and nitrogen levels to the log file on the first reading after connecting and every 10 minutes after (LogLevelsToLogFile), without disturbing the measurements
    %The driver is given a fake connection (FakeDeviceHandle), through the
    %RecordingMercuryIPS test subclass. The log text is read from what the
    %Logger prints

    %% Methods (TestClassSetup)
    methods (TestClassSetup)
        function pathSetup(testCase)
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(fileparts(mfilename("fullpath")), "..", "data", "Instrument Testing")));
        end
    end

    %% Methods (Test)
    methods (Test)
        function IsOnByDefaultTest(testCase)
            instr = testCase.makeInstrument();
            testCase.verifyTrue(instr.LogLevelsToLogFile);
        end

        function FirstReadingLogsBothLevelsTest(testCase)
            instr = testCase.makeInstrument();

            out = evalc("instr.Measure();");

            testCase.verifySubstring(out, "helium level 63.2 %, nitrogen level 81.0 %");
        end

        function LevelsAreNotLoggedAgainWithinTenMinutesTest(testCase)
            instr = testCase.makeInstrument();
            evalc("instr.Measure();");

            out = evalc("instr.Measure(); instr.Measure();");

            testCase.verifyEmpty(strfind(out, "helium level"));
        end

        function LevelsAreLoggedAgainAfterTenMinutesTest(testCase)
            instr = testCase.makeInstrument();
            evalc("instr.Measure();");
            instr.LastLevelLog = datetime("now") - minutes(11);

            out = evalc("instr.Measure();");

            testCase.verifySubstring(out, "helium level 63.2 %");
        end

        function SwitchedOffLogsNothingAndReadsNothingTest(testCase)
            [instr, connection] = testCase.makeInstrument();
            instr.LogLevelsToLogFile = false;

            out = evalc("instr.Measure();");

            testCase.verifyEmpty(strfind(out, "helium level"));
            testCase.verifyFalse(any(contains(connection.QueriedCommands, "LVL")), "The level meter is not read");
        end

        function UnreadableLevelIsReportedOnceAndMeasuringCarriesOnTest(testCase)
            [instr, connection] = testCase.makeInstrument();
            connection.QueryResponses("READ:DEV:DB1.L1:LVL:SIG:HEL:LEV") = "STAT:DEV:DB1.L1:LVL:SIG:HEL:LEV:N/A";

            out = evalc("row = instr.Measure();");
            testCase.verifySubstring(out, "helium level unavailable, nitrogen level 81.0 %");
            testCase.verifySubstring(out, "could not read a level for the log file");
            testCase.verifyNumElements(row, 3, "The data row is unaffected");

            instr.LastLevelLog = datetime("now") - minutes(11);
            out = evalc("instr.Measure();");
            testCase.verifySubstring(out, "helium level unavailable");
            testCase.verifyEmpty(strfind(out, "could not read a level"), "The warning is given once");
        end

        function SimulatedInstrumentLogsNoLevelsTest(testCase)
            instr = Palladium.Instruments.MercuryIPS();
            instr.Connection_Type = Palladium.Enums.ConnectionType.Debug;
            instr.Connect();
            testCase.addTeardown(@() instr.Disconnect());

            out = evalc("instr.Measure();");

            testCase.verifyEmpty(strfind(out, "helium level"), "Simulated zeros are not logged as levels");
        end
    end

    %% Methods (Private)
    methods (Access = private)
        function [instr, connection] = makeInstrument(~)
            instr = InstrumentTestingInstruments.RecordingMercuryIPS();
            connection = InstrumentTestingInstruments.FakeDeviceHandle();
            instr.SetDeviceHandleForTest(connection);
            p = "DEV:GRPZ:PSU:";
            connection.QueryResponses("READ:" + p + "SIG:PFLD") = "STAT:" + p + "SIG:PFLD:1.0000T";
            connection.QueryResponses("READ:" + p + "SIG:FLD") = "STAT:" + p + "SIG:FLD:1.0000T";
            connection.QueryResponses("READ:" + p + "SIG:CURR") = "STAT:" + p + "SIG:CURR:5.0000A";
            connection.QueryResponses("READ:DEV:DB1.L1:LVL:SIG:HEL:LEV") = "STAT:DEV:DB1.L1:LVL:SIG:HEL:LEV:63.2%";
            connection.QueryResponses("READ:DEV:DB1.L1:LVL:SIG:NIT:LEV") = "STAT:DEV:DB1.L1:LVL:SIG:NIT:LEV:81.0%";
        end
    end
end
