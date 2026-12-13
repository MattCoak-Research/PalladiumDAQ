classdef test_MercuryITCLoopControl < matlab.unittest.TestCase
    %TEST_MERCURYITCLOOPCONTROL Tests the Mercury iTC driver's control loop commands behind the Temperature Control tab, and the status it reads back
    %Commands from the Mercury iTC User Manual (MAN-NS-0014), Table 24
    %(HSET, FSET, FAUT, SWMD, PIDT, ENAB, P, I, D). The driver is given a
    %fake connection (FakeDeviceHandle), through RecordingMercuryITC.

    %% Properties (Constant, Private)
    properties (Constant, Access = private)
        Sensor = "DEV:MB1.T1:TEMP";
    end

    %% Methods (TestClassSetup)
    methods (TestClassSetup)
        function pathSetup(testCase)
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(fileparts(mfilename("fullpath")), "..", "data", "Instrument Testing")));
        end
    end

    %% Methods (Test)
    methods (Test)
        function SetHeaterPercentSendsHSETTest(testCase)
            [instr, connection] = testCase.makeInstrument();
            connection.QueryResponses("SET:DEV:MB1.T1:TEMP:LOOP:HSET:25") = "STAT:SET:DEV:MB1.T1:TEMP:LOOP:HSET:25:VALID";

            instr.SetHeaterPercent(testCase.Sensor, 25);

            testCase.verifyEqual(connection.QueriedCommands, "SET:DEV:MB1.T1:TEMP:LOOP:HSET:25");
        end

        function HeaterPercentOutOfRangeIsRefusedTest(testCase)
            [instr, connection] = testCase.makeInstrument();
            testCase.verifyError(@() instr.SetHeaterPercent(testCase.Sensor, 150), "MATLAB:validators:mustBeInRange");
            testCase.verifyEmpty(connection.QueriedCommands);
        end

        function HeaterPercentNotConfirmedRaisesErrorTest(testCase)
            [instr, connection] = testCase.makeInstrument();
            connection.QueryResponses("SET:DEV:MB1.T1:TEMP:LOOP:HSET:25") = "STAT:SET:DEV:MB1.T1:TEMP:LOOP:HSET:10:VALID";
            testCase.verifyError(@() instr.SetHeaterPercent(testCase.Sensor, 25), "MercuryITC:HeaterPercentNotSet");
        end

        function GasFlowReplyWithinOnePercentIsAcceptedTest(testCase)
            %Seen on hardware: setting 4 % was replied to with 3 %, though the valve went to 4 %
            [instr, connection] = testCase.makeInstrument();
            connection.QueryResponses("SET:DEV:MB1.T1:TEMP:LOOP:FSET:4") = "STAT:SET:DEV:MB1.T1:TEMP:LOOP:FSET:3:VALID";
            testCase.verifyWarningFree(@() instr.SetFlowPercent(testCase.Sensor, 4));

            connection.QueryResponses("SET:DEV:MB1.T1:TEMP:LOOP:FSET:10") = "STAT:SET:DEV:MB1.T1:TEMP:LOOP:FSET:7:VALID";
            testCase.verifyError(@() instr.SetFlowPercent(testCase.Sensor, 10), "MercuryITC:FlowNotSet");
        end

        function SetFlowCommandsTest(testCase)
            [instr, connection] = testCase.makeInstrument();
            connection.QueryResponses("SET:DEV:MB1.T1:TEMP:LOOP:FSET:7") = "STAT:SET:DEV:MB1.T1:TEMP:LOOP:FSET:7:VALID";

            instr.SetFlowPercent(testCase.Sensor, 7);
            instr.SetFlowAuto(testCase.Sensor, true);
            instr.SetFlowAuto(testCase.Sensor, false);

            testCase.verifyEqual(connection.QueriedCommands, ["SET:DEV:MB1.T1:TEMP:LOOP:FSET:7", "SET:DEV:MB1.T1:TEMP:LOOP:FAUT:ON", "SET:DEV:MB1.T1:TEMP:LOOP:FAUT:OFF"]);
        end

        function FlowAutoUsesManualAutoOnOldFirmwareTest(testCase)
            [instr, connection] = testCase.makeInstrument();
            instr.FlowAutoUsesManualAuto = true;

            instr.SetFlowAuto(testCase.Sensor, true);
            instr.SetFlowAuto(testCase.Sensor, false);

            testCase.verifyEqual(connection.QueriedCommands, ["SET:DEV:MB1.T1:TEMP:LOOP:FAUT:AUTO", "SET:DEV:MB1.T1:TEMP:LOOP:FAUT:MANUAL"]);
        end

        function ModeCommandsTest(testCase)
            [instr, connection] = testCase.makeInstrument();

            instr.SetSetpointSweep(testCase.Sensor, true);
            instr.SetSetpointSweep(testCase.Sensor, false);
            instr.SetPIDAuto(testCase.Sensor, true);
            instr.SetPIDAuto(testCase.Sensor, false);
            instr.EnablePIDControl(testCase.Sensor);
            instr.DisablePIDControl(testCase.Sensor);

            testCase.verifyEqual(connection.QueriedCommands, [ ...
                "SET:DEV:MB1.T1:TEMP:LOOP:SWMD:SWP", "SET:DEV:MB1.T1:TEMP:LOOP:SWMD:FIX", ...
                "SET:DEV:MB1.T1:TEMP:LOOP:PIDT:ON", "SET:DEV:MB1.T1:TEMP:LOOP:PIDT:OFF", ...
                "SET:DEV:MB1.T1:TEMP:LOOP:ENAB:ON", "SET:DEV:MB1.T1:TEMP:LOOP:ENAB:OFF"]);
        end

        function SetPIDValueSendsOneTermTest(testCase)
            [instr, connection] = testCase.makeInstrument();
            connection.QueryResponses("SET:DEV:MB1.T1:TEMP:LOOP:I:0.5") = "STAT:SET:DEV:MB1.T1:TEMP:LOOP:I:0.5:VALID";

            instr.SetPIDValue(testCase.Sensor, "I", 0.5);

            testCase.verifyEqual(connection.QueriedCommands, "SET:DEV:MB1.T1:TEMP:LOOP:I:0.5");
            testCase.verifyError(@() instr.SetPIDValue(testCase.Sensor, "X", 1), "MATLAB:validators:mustBeMember");
        end

        function ManualLoopStatusReadsTheManualValuesTest(testCase)
            [instr, connection] = testCase.makeInstrument();
            testCase.setLoopReplies(connection, ENAB="OFF", FAUT="OFF", SWMD="FIX", PIDT="OFF", TSET="1.5000K", P="100", I="0.1", D="0", HSET="12.5", FSET="7.00");

            s = instr.GetLoopStatus(testCase.Sensor);

            testCase.verifyFalse(s.HeaterAuto);
            testCase.verifyFalse(s.FlowAuto);
            testCase.verifyFalse(s.SetPointSweep);
            testCase.verifyFalse(s.PIDAuto);
            testCase.verifyEqual([s.HeaterPercent, s.FlowPercent, s.SetPoint_K, s.P, s.I, s.D], [12.5, 7, 1.5, 100, 0.1, 0], AbsTol=1e-12);
        end

        function AutoLoopStatusReadsTheOutputsTest(testCase)
            %In Auto, Heat and Flow show the actual output of the assigned boards, and NaN if none is assigned
            [instr, connection] = testCase.makeInstrument();
            testCase.setLoopReplies(connection, ENAB="ON", FAUT="AUTO", SWMD="SWP", PIDT="ON", TSET="2K", P="1", I="1", D="1", HSET="0", FSET="0");
            connection.QueryResponses("READ:DEV:MB1.T1:TEMP:LOOP:HTR") = "STAT:DEV:MB1.T1:TEMP:LOOP:HTR:NONE";
            connection.QueryResponses("READ:DEV:MB1.T1:TEMP:LOOP:AUX") = "STAT:DEV:MB1.T1:TEMP:LOOP:AUX:DB3.G1";
            connection.QueryResponses("READ:DEV:DB3.G1:AUX:SIG:PERC") = "STAT:DEV:DB3.G1:AUX:SIG:PERC:7.5%";

            s = instr.GetLoopStatus(testCase.Sensor);

            testCase.verifyTrue(s.HeaterAuto);
            testCase.verifyTrue(s.FlowAuto);
            testCase.verifyTrue(s.SetPointSweep);
            testCase.verifyTrue(s.PIDAuto);
            testCase.verifyTrue(isnan(s.HeaterPercent), "No heater assigned");
            testCase.verifyEqual(s.FlowPercent, 7.5, AbsTol=1e-9);
        end

        function StartTemperatureRampSendsTheCommandsInOrderTest(testCase)
            %Fixed set point, then the rate, ramp mode on, and the target - as the manual's steps (section 5.7.2)
            [instr, connection] = testCase.makeInstrument();
            testCase.setLoopReplies(connection, TSET="2.0000K");
            connection.QueryResponses("SET:DEV:MB1.T1:TEMP:LOOP:RSET:0.4") = "STAT:SET:DEV:MB1.T1:TEMP:LOOP:RSET:0.4:VALID";
            connection.QueryResponses("SET:DEV:MB1.T1:TEMP:LOOP:TSET:10") = "STAT:SET:DEV:MB1.T1:TEMP:LOOP:TSET:10:VALID";

            info = instr.StartTemperatureRamp(testCase.Sensor, 10, 20);

            testCase.verifyEqual(connection.QueriedCommands, [ ...
                "SET:DEV:MB1.T1:TEMP:LOOP:SWMD:FIX", ...
                "READ:DEV:MB1.T1:TEMP:LOOP:TSET", ...
                "SET:DEV:MB1.T1:TEMP:LOOP:RSET:0.4", ...
                "SET:DEV:MB1.T1:TEMP:LOOP:RENA:ON", ...
                "SET:DEV:MB1.T1:TEMP:LOOP:TSET:10"]);
            testCase.verifyEqual([info.StartSetpoint_K, info.Rate_KPerMin, info.Duration_min], [2, 0.4, 20], AbsTol=1e-12);
        end

        function StartTemperatureRampToWhereItIsRefusedTest(testCase)
            [instr, connection] = testCase.makeInstrument();
            testCase.setLoopReplies(connection, TSET="5.0000K");
            testCase.verifyError(@() instr.StartTemperatureRamp(testCase.Sensor, 5, 10), "MercuryITC:NothingToRamp");
            testCase.verifyError(@() instr.StartTemperatureRamp(testCase.Sensor, 6, 0), "MATLAB:validators:mustBePositive");
            testCase.verifyFalse(any(contains(connection.QueriedCommands, "RENA")), "Ramp mode is not turned on");
        end

        function StopTemperatureRampHoldsTheSetpointTest(testCase)
            [instr, connection] = testCase.makeInstrument();
            testCase.setLoopReplies(connection, TSET="6.25K");
            connection.QueryResponses("SET:DEV:MB1.T1:TEMP:LOOP:TSET:6.25") = "STAT:SET:DEV:MB1.T1:TEMP:LOOP:TSET:6.25:VALID";

            instr.StopTemperatureRamp(testCase.Sensor);

            testCase.verifyEqual(connection.QueriedCommands, [ ...
                "READ:DEV:MB1.T1:TEMP:LOOP:TSET", "SET:DEV:MB1.T1:TEMP:LOOP:RENA:OFF", "SET:DEV:MB1.T1:TEMP:LOOP:TSET:6.25"]);
        end

        function LoopStatusReadsRampModeTest(testCase)
            [instr, connection] = testCase.makeInstrument();
            testCase.setLoopReplies(connection, ENAB="OFF", FAUT="OFF", SWMD="FIX", PIDT="OFF", TSET="1.5000K", P="1", I="1", D="1", HSET="0", FSET="0", RENA="ON", RSET="0.25");
            s = instr.GetLoopStatus(testCase.Sensor);
            testCase.verifyTrue(s.RampEnabled);
            testCase.verifyEqual(s.RampRate_KPerMin, 0.25, AbsTol=1e-12);

            %Firmware without ramp mode: no reply - reported as off, not an error
            [instr, connection] = testCase.makeInstrument();
            testCase.setLoopReplies(connection, ENAB="OFF", FAUT="OFF", SWMD="FIX", PIDT="OFF", TSET="1.5000K", P="1", I="1", D="1", HSET="0", FSET="0");
            s = instr.GetLoopStatus(testCase.Sensor);
            testCase.verifyFalse(s.RampEnabled);
            testCase.verifyTrue(isnan(s.RampRate_KPerMin));
        end

        function RampRateInKPerMinIsRecognisedTest(testCase)
            %The instrument gives RSET in K/m (kelvin per minute): read as it is, with no unit warning
            [instr, connection] = testCase.makeInstrument();
            testCase.setLoopReplies(connection, ENAB="OFF", FAUT="OFF", SWMD="FIX", PIDT="OFF", TSET="1.5000K", P="1", I="1", D="1", HSET="0", FSET="0", RENA="ON", RSET="0.25K/m");
            output = evalc("s = instr.GetLoopStatus(testCase.Sensor);");
            testCase.verifyEqual(s.RampRate_KPerMin, 0.25, AbsTol=1e-12);
            testCase.verifyEmpty(regexp(output, "not recognised", "once"));
        end

        function SimulatedRampMovesTheSetpointAndStopsTest(testCase)
            instr = Palladium.Instruments.MercuryITC();
            instr.Connection_Type = Palladium.Enums.ConnectionType.Debug;
            instr.Connect();
            testCase.addTeardown(@() instr.Disconnect());

            info = instr.StartTemperatureRamp(testCase.Sensor, 3, 0.05);    %1.5 K in 3 seconds
            testCase.verifyEqual(info.Rate_KPerMin, 30, AbsTol=1e-9);
            testCase.verifyTrue(instr.GetLoopStatus(testCase.Sensor).RampEnabled);

            pause(4);
            testCase.verifyEqual(instr.GetLoopStatus(testCase.Sensor).SetPoint_K, 3, AbsTol=1e-9);

            instr.StopTemperatureRamp(testCase.Sensor);
            testCase.verifyFalse(instr.GetLoopStatus(testCase.Sensor).RampEnabled);
        end

        function SensorAddressesComeFromTheCatalogueTest(testCase)
            instr = Palladium.Instruments.MercuryITC();
            instr.Connection_Type = Palladium.Enums.ConnectionType.Debug;
            instr.Connect();
            testCase.addTeardown(@() instr.Disconnect());

            testCase.verifyEqual(instr.GetTemperatureSensorAddresses(), ["DEV:DB7.T1:TEMP", "DEV:DB6.T1:TEMP", "DEV:MB1.T1:TEMP"]);
        end

        function SimulatedLoopFollowsCommandsTest(testCase)
            instr = Palladium.Instruments.MercuryITC();
            instr.Connection_Type = Palladium.Enums.ConnectionType.Debug;
            instr.Connect();
            testCase.addTeardown(@() instr.Disconnect());

            instr.SetHeaterPercent(testCase.Sensor, 30);
            instr.SetFlowAuto(testCase.Sensor, true);
            instr.SetSetpointSweep(testCase.Sensor, true);
            instr.SetPIDAuto(testCase.Sensor, false);
            instr.SetPIDValue(testCase.Sensor, "D", 2);
            s = instr.GetLoopStatus(testCase.Sensor);

            testCase.verifyEqual(s.HeaterPercent, 30);
            testCase.verifyTrue(s.FlowAuto);
            testCase.verifyTrue(s.SetPointSweep);
            testCase.verifyFalse(s.PIDAuto);
            testCase.verifyEqual(s.D, 2);
        end
    end

    %% Methods (Private)
    methods (Access = private)
        function [instr, connection] = makeInstrument(~)
            %The driver, given a fake connection as if connected
            instr = InstrumentTestingInstruments.RecordingMercuryITC();
            connection = InstrumentTestingInstruments.FakeDeviceHandle();
            instr.SetDeviceHandleForTest(connection);
        end

        function setLoopReplies(~, connection, v)
            %Replies for everything GetLoopStatus reads
            arguments
                ~
                connection
                v.ENAB, v.FAUT, v.SWMD, v.PIDT, v.TSET, v.P, v.I, v.D, v.HSET, v.FSET, v.RENA, v.RSET
            end
            p = "DEV:MB1.T1:TEMP:LOOP:";
            for name = string(fieldnames(v))'
                connection.QueryResponses("READ:" + p + name) = "STAT:" + p + name + ":" + v.(name);
            end
        end
    end
end
