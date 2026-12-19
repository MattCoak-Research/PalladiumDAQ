classdef test_MercuryIPSPersistentSwitch < matlab.unittest.TestCase
    %TEST_MERCURYIPSPERSISTENTSWITCH Tests the MercuryiPS's persistent switch heater commands, the status struct the Magnet Control shows, and the clamped-to-hold step before a ramp
    %Commands from the MercuryiPS Operator's Manual (MAN-NS-0012),
    %chapter 12 (Table 13: SIG:SWHT checked, SIG:SWHN forced, SIG:PFLD,
    %ACTN). The driver is given a fake connection (FakeDeviceHandle),
    %through the RecordingMercuryIPS test subclass.

    %% Methods (TestClassSetup)
    methods (TestClassSetup)
        function pathSetup(testCase)
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(fileparts(mfilename("fullpath")), "..", "data", "Instrument Testing")));
        end
    end

    %% Methods (Test)
    methods (Test)
        function HeaterOnAndOffUseTheCheckedCommandTest(testCase)
            [instr, connection] = testCase.makeInstrument();

            instr.SetSwitchHeater(true);
            instr.SetSwitchHeater(false);

            testCase.verifyEqual(connection.QueriedCommands, ["SET:DEV:GRPZ:PSU:SIG:SWHT:ON", "SET:DEV:GRPZ:PSU:SIG:SWHT:OFF"]);
        end

        function ForcedHeaterOnUsesSWHNTest(testCase)
            [instr, connection] = testCase.makeInstrument();

            instr.SetSwitchHeaterOn_Forced();

            testCase.verifyEqual(connection.QueriedCommands, "SET:DEV:GRPZ:PSU:SIG:SWHN:ON");
        end

        function RefusedHeaterOnRaisesErrorTest(testCase)
            %The supply replies INVALID when the output current does not match the magnet's
            [instr, connection] = testCase.makeInstrument();
            connection.QueryResponses("SET:DEV:GRPZ:PSU:SIG:SWHT:ON") = "STAT:SET:DEV:GRPZ:PSU:SIG:SWHT:ON:INVALID";

            testCase.verifyError(@() instr.SetSwitchHeater(true), "MercuryIPS:InvalidResponse");
        end

        function UnreadableNumberReplyNamesTheReplyTest(testCase)
            %A text reply where a number was expected (e.g. a misplaced ON) should say which reply, not just the bare text
            [instr, connection] = testCase.makeInstrument();
            connection.QueryResponses("READ:DEV:GRPZ:PSU:SIG:PFLD") = "STAT:DEV:GRPZ:PSU:SIG:PFLD:ON";

            try
                instr.GetPersistentField();
                testCase.verifyFail("Expected an error");
            catch err
                testCase.verifyEqual(string(err.identifier), "MercuryIPS:SIValueParseFailed");
                testCase.verifySubstring(string(err.message), "STAT:DEV:GRPZ:PSU:SIG:PFLD:ON");
            end
        end

        function StatusStructHasMagnetFieldAndHeaterTest(testCase)
            [instr, connection] = testCase.makeInstrument();
            testCase.setReplies(connection, ACTN="HOLD", SWHT="OFF", PFLD="7.5000T", FLD="0.0012T");

            s = instr.GatherStatusStructForControlPanel();

            testCase.verifyEqual(s.MagnetField_T, 7.5, AbsTol=1e-12);
            testCase.verifyEqual(s.Field_T, 0.0012, AbsTol=1e-12);
            testCase.verifyFalse(s.SwitchHeaterOn);
            testCase.verifyEqual(s.StatusString, "Hold");
        end

        function HeaterOnIsReadAsOnTest(testCase)
            [instr, connection] = testCase.makeInstrument();
            testCase.setReplies(connection, ACTN="RTOS", SWHT="ON", PFLD="1.0000T", FLD="1.0000T");

            s = instr.GatherStatusStructForControlPanel();

            testCase.verifyTrue(s.SwitchHeaterOn);
            testCase.verifyEqual(s.StatusString, "Ramping To Set Point");
        end

        function WithoutASwitchTheHeaterIsNotReadTest(testCase)
            %A magnet with no switch: no heater or persistent field in the status, and no SIG:SWHT or SIG:PFLD query that might error every tick
            [instr, connection] = testCase.makeInstrument();
            instr.HasPersistentSwitch = false;
            testCase.setReplies(connection, ACTN="HOLD", SWHT="ON", PFLD="1.0000T", FLD="1.0000T");

            s = instr.GatherStatusStructForControlPanel();

            testCase.verifyFalse(isfield(s, "SwitchHeaterOn"));
            testCase.verifyFalse(isfield(s, "MagnetField_T"));
            testCase.verifyFalse(any(contains(connection.QueriedCommands, ["SWHT", "PFLD"])));
        end

        function ClampedSupplyIsPutInHoldBeforeRampingTest(testCase)
            %RTOS is not recognised while clamped (the state at power-up)
            [instr, connection] = testCase.makeInstrument();
            connection.QueryResponses("READ:DEV:GRPZ:PSU:ACTN") = "STAT:DEV:GRPZ:PSU:ACTN:CLMP";

            instr.SetState_RampToSetPoint();

            testCase.verifyEqual(connection.QueriedCommands(end-1:end), ["SET:DEV:GRPZ:PSU:ACTN:HOLD", "SET:DEV:GRPZ:PSU:ACTN:RTOS"]);
        end

        function UnclampedSupplyIsNotPutInHoldTest(testCase)
            [instr, connection] = testCase.makeInstrument();
            connection.QueryResponses("READ:DEV:GRPZ:PSU:ACTN") = "STAT:DEV:GRPZ:PSU:ACTN:HOLD";

            instr.SetState_RampToSetPoint();

            testCase.verifyFalse(any(contains(connection.QueriedCommands, "ACTN:HOLD") & startsWith(connection.QueriedCommands, "SET:")));
            testCase.verifyEqual(connection.QueriedCommands(end), "SET:DEV:GRPZ:PSU:ACTN:RTOS");
        end

        function SwitchTimesAreReadInMillisecondsTest(testCase)
            [instr, connection] = testCase.makeInstrument();
            connection.QueryResponses("READ:DEV:GRPZ:PSU:SWONT") = "STAT:DEV:GRPZ:PSU:SWONT:5000";
            connection.QueryResponses("READ:DEV:GRPZ:PSU:SWOFT") = "STAT:DEV:GRPZ:PSU:SWOFT:2500ms";

            t = instr.GetSwitchTimes_s();

            testCase.verifyEqual(t.On, 5, AbsTol=1e-12);
            testCase.verifyEqual(t.Off, 2.5, AbsTol=1e-12);
        end

        function UnreadableSwitchTimeUsesTheFallbackTest(testCase)
            [instr, connection] = testCase.makeInstrument();
            instr.SwitchTimeFallback_s = 42;
            connection.QueryResponses("READ:DEV:GRPZ:PSU:SWONT") = "STAT:DEV:GRPZ:PSU:SWONT:N/A";
            connection.QueryResponses("READ:DEV:GRPZ:PSU:SWOFT") = "STAT:DEV:GRPZ:PSU:SWOFT:3000";

            evalc("t = instr.GetSwitchTimes_s();");

            testCase.verifyEqual(t.On, 42);
            testCase.verifyEqual(t.Off, 3, AbsTol=1e-12);
        end

        function ClampedStatusSetsTheClampedFlagTest(testCase)
            [instr, connection] = testCase.makeInstrument();
            testCase.setReplies(connection, ACTN="CLMP", SWHT="OFF", PFLD="0.5T", FLD="0.5T");

            s = instr.GatherStatusStructForControlPanel();

            testCase.verifyTrue(s.Clamped);
            testCase.verifyFalse(s.RateLimited);
            testCase.verifyFalse(s.Quench);
        end

        function RateLimitIsShownWhenTheActualRateIsBelowTheRequestedTest(testCase)
            %Requested 0.1 T/min (SIG:RFST), actually ramping at 0.05 (SIG:RFLD)
            [instr, connection] = testCase.makeInstrument();
            testCase.setReplies(connection, ACTN="RTOS", SWHT="ON", PFLD="0.5T", FLD="0.5T");
            connection.QueryResponses("READ:DEV:GRPZ:PSU:SIG:RFLD") = "STAT:DEV:GRPZ:PSU:SIG:RFLD:0.0500T/m";
            testCase.verifyTrue(instr.GatherStatusStructForControlPanel().RateLimited);

            connection.QueryResponses("READ:DEV:GRPZ:PSU:SIG:RFLD") = "STAT:DEV:GRPZ:PSU:SIG:RFLD:0.1000T/m";
            testCase.verifyFalse(instr.GatherStatusStructForControlPanel().RateLimited);
        end

        function RateLimitIsNotShownWhenNotRampingTest(testCase)
            [instr, connection] = testCase.makeInstrument();
            testCase.setReplies(connection, ACTN="HOLD", SWHT="ON", PFLD="0.5T", FLD="0.5T");
            connection.QueryResponses("READ:DEV:GRPZ:PSU:SIG:RFLD") = "STAT:DEV:GRPZ:PSU:SIG:RFLD:0.0000T/m";

            testCase.verifyFalse(instr.GatherStatusStructForControlPanel().RateLimited);
        end

        function QuenchNeedsTheAlarmMaskSetTest(testCase)
            [instr, connection] = testCase.makeInstrument();
            testCase.setReplies(connection, ACTN="HOLD", SWHT="ON", PFLD="0.5T", FLD="0.5T");
            connection.QueryResponses("READ:DEV:GRPZ:PSU:STAT") = "STAT:DEV:GRPZ:PSU:STAT:0x0004";

            testCase.verifyFalse(instr.GatherStatusStructForControlPanel().Quench, "Mask 0 = indicator off");

            instr.QuenchAlarmMask = 4;
            testCase.verifyTrue(instr.GatherStatusStructForControlPanel().Quench);

            instr.QuenchAlarmMask = 1;
            testCase.verifyFalse(instr.GatherStatusStructForControlPanel().Quench);
        end

        function SimulatedHeaterFollowsCommandsTest(testCase)
            %In SimulationMode the status reports the heater state last set (it used to say Off while GetSwitchHeaterOn said On)
            instr = Palladium.Instruments.MercuryIPS();
            instr.Connection_Type = Palladium.Enums.ConnectionType.Debug;
            instr.Connect();
            testCase.addTeardown(@() instr.Disconnect());

            evalc("instr.SetSwitchHeater(true)");
            testCase.verifyEqual(instr.GetStatus().SwitchHeaterStatus, "On");
            testCase.verifyTrue(instr.GetSwitchHeaterOn());

            evalc("instr.SetSwitchHeater(false)");
            testCase.verifyEqual(instr.GetStatus().SwitchHeaterStatus, "Off");
            testCase.verifyFalse(instr.GetSwitchHeaterOn());
        end
    end

    %% Methods (Private)
    methods (Access = private)
        function [instr, connection] = makeInstrument(~)
            %The driver, given a fake connection as if connected
            instr = InstrumentTestingInstruments.RecordingMercuryIPS();
            connection = InstrumentTestingInstruments.FakeDeviceHandle();
            instr.SetDeviceHandleForTest(connection);
        end

        function setReplies(~, connection, v)
            %Replies for everything the status struct reads
            arguments
                ~
                connection
                v.ACTN, v.SWHT, v.PFLD, v.FLD
            end
            p = "DEV:GRPZ:PSU:";
            connection.QueryResponses("READ:" + p + "ACTN") = "STAT:" + p + "ACTN:" + v.ACTN;
            connection.QueryResponses("READ:" + p + "SIG:SWHT") = "STAT:" + p + "SIG:SWHT:" + v.SWHT;
            connection.QueryResponses("READ:" + p + "SIG:PFLD") = "STAT:" + p + "SIG:PFLD:" + v.PFLD;
            connection.QueryResponses("READ:" + p + "SIG:FLD") = "STAT:" + p + "SIG:FLD:" + v.FLD;
            connection.QueryResponses("READ:" + p + "SIG:CURR") = "STAT:" + p + "SIG:CURR:5.0000A";
            connection.QueryResponses("READ:" + p + "SIG:RFST") = "STAT:" + p + "SIG:RFST:0.1000T/m";
            connection.QueryResponses("READ:" + p + "SIG:FSET") = "STAT:" + p + "SIG:FSET:1.0000T";
        end
    end
end
