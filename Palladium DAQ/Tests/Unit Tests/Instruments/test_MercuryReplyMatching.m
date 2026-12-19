classdef test_MercuryReplyMatching < matlab.unittest.TestCase
    %TEST_MERCURYREPLYMATCHING Tests that the Mercury iTC and iPS drivers skip a stray reply left in the input ahead of the reply to their command, rather than reading every later reply one command late
    %The driver is given a fake connection (FakeDeviceHandle) whose
    %reply to a command can be a different command's reply, with the right
    %one waiting behind it in the input

    %% Methods (TestClassSetup)
    methods (TestClassSetup)
        function pathSetup(testCase)
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(fileparts(mfilename("fullpath")), "..", "data", "Instrument Testing")));
        end
    end

    %% Methods (Test)
    methods (Test)
        function StrayReplyAheadOfAReadIsSkippedTest(testCase)
            [instr, connection] = testCase.makeIPS();
            p = "DEV:GRPZ:PSU:";
            connection.QueryResponses("READ:" + p + "SIG:FLD") = "STAT:SET:" + p + "SIG:SWHT:ON:VALID";
            connection.ReadQueue = "STAT:" + p + "SIG:FLD:1.5000T";

            out = evalc("field = instr.GetField();");

            testCase.verifyEqual(field, 1.5);
            testCase.verifySubstring(out, "stray reply");
        end

        function StrayReplyAheadOfASetIsSkippedTest(testCase)
            instr = InstrumentTestingInstruments.RecordingMercuryITC();
            connection = InstrumentTestingInstruments.FakeDeviceHandle();
            instr.SetDeviceHandleForTest(connection);
            a = "DEV:MB1.T1:TEMP:LOOP:";
            connection.QueryResponses("SET:" + a + "TSET:5") = "STAT:SET:" + a + "SWMD:FIX:VALID";
            connection.ReadQueue = "STAT:SET:" + a + "TSET:5.0000:VALID";

            evalc("reply = instr.SetValue(""" + a + "TSET:5"");");

            testCase.verifySubstring(reply, "TSET:5.0000:VALID");
        end

        function MatchingReplyIsReturnedWithoutReadingMoreTest(testCase)
            [instr, connection] = testCase.makeIPS();
            p = "DEV:GRPZ:PSU:";
            connection.QueryResponses("READ:" + p + "SIG:FLD") = "STAT:" + p + "SIG:FLD:1.5000T";

            instr.GetField();

            testCase.verifyEqual(connection.ReadCount, 0);
        end

        function ReplyIsUsedWhenNoRightOneIsWaitingTest(testCase)
            [instr, connection] = testCase.makeIPS();
            p = "DEV:GRPZ:PSU:";
            connection.QueryResponses("READ:" + p + "SIG:FLD") = "STAT:" + p + "SIG:FLD:1.5000T";
            connection.QueryResponses("READ:" + p + "SIG:CURR") = "STAT:" + p + "SIG:FLD:1.5000T";   %Wrong echo, nothing behind it

            out = evalc("reply = instr.ReadValue(""" + p + "SIG:CURR"");");

            testCase.verifyEqual(reply, "STAT:" + p + "SIG:FLD:1.5000T");
            testCase.verifySubstring(out, "not the echo");
        end
    end

    %% Methods (Private)
    methods (Access = private)
        function [instr, connection] = makeIPS(~)
            instr = InstrumentTestingInstruments.RecordingMercuryIPS();
            connection = InstrumentTestingInstruments.FakeDeviceHandle();
            instr.SetDeviceHandleForTest(connection);
        end
    end
end
