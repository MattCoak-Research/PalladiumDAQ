classdef test_LakeshoreDisabledChannels < matlab.unittest.TestCase
    %TEST_LAKESHOREDISABLEDCHANNELS Tests that a Lakeshore input set to Disabled has no columns, in the headers or the data
    %Run in simulation (Debug), for each Lakeshore temperature controller with
    %more than one input

    %% Properties (TestParameter)
    properties (TestParameter)
        %Driver, its input letters, and the columns each enabled input adds
        Model = struct( ...
            "LS331", struct("Driver", "Lakeshore331", "Inputs", ["A", "B"], "ColumnsPerInput", 1), ...
            "LS340", struct("Driver", "Lakeshore340", "Inputs", ["A", "B"], "ColumnsPerInput", 1), ...
            "LS350", struct("Driver", "Lakeshore350", "Inputs", ["A", "B", "C", "D"], "ColumnsPerInput", 2));
    end

    %% Methods (Test)
    methods (Test)
        function AllEnabledByDefaultTest(testCase, Model)
            instr = testCase.makeInstrument(Model);

            [headers, ~] = instr.GetHeaders();

            testCase.verifyNumElements(headers, numel(Model.Inputs) * Model.ColumnsPerInput + 1, "A column per input, then the heater power");
        end

        function DisabledInputHasNoColumnsTest(testCase, Model)
            instr = testCase.makeInstrument(Model);
            testCase.setReading(instr, Model.Inputs(1), "Disabled");

            [headers, units] = instr.GetHeaders();
            dataRow = instr.Measure();

            expected = (numel(Model.Inputs) - 1) * Model.ColumnsPerInput + 1;
            testCase.verifyNumElements(headers, expected);
            testCase.verifyNumElements(units, expected, "One unit per header");
            testCase.verifyNumElements(dataRow, expected, "One value per header");
        end

        function OnlyTheDisabledInputIsDroppedTest(testCase, Model)
            %The other inputs keep their own columns - the later input's column isn't taken over by the disabled one's
            instr = testCase.makeInstrument(Model);
            testCase.setReading(instr, Model.Inputs(1), "Disabled");
            [headersBefore, ~] = testCase.allHeaders(instr);

            [headers, ~] = instr.GetHeaders();

            testCase.verifyEqual(headers, headersBefore(Model.ColumnsPerInput + 1 : end));
        end

        function AllInputsDisabledLeavesTheHeaterPowerTest(testCase, Model)
            instr = testCase.makeInstrument(Model);
            for letter = Model.Inputs
                testCase.setReading(instr, letter, "Disabled");
            end

            [headers, ~] = instr.GetHeaders();
            dataRow = instr.Measure();

            testCase.verifyNumElements(headers, 1);
            testCase.verifyNumElements(dataRow, 1);
            testCase.verifySubstring(headers, "Heater Power");
        end
    end

    %% Methods (Private)
    methods (Access = private)
        function instr = makeInstrument(testCase, Model)
            %A driver connected in simulation
            instr = feval("Palladium.Instruments." + Model.Driver);
            testCase.addTeardown(@() testCase.disconnectIfConnected(instr));
            instr.Connection_Type = Palladium.Enums.ConnectionType.Debug;
            evalc("instr.Connect()");
        end

        function setReading(~, instr, letter, reading)
            %Set an input's reading, e.g. Ch_A_Reading to Disabled
            instr.("Ch_" + letter + "_Reading") = instr.MeasType(reading);
        end

        function [headers, units] = allHeaders(testCase, instr)
            %The headers with every input enabled - the instrument is put back as it was afterwards
            names = ["A", "B", "C", "D"];
            old = struct();
            for letter = names
                prop = "Ch_" + letter + "_Reading";
                if isprop(instr, prop)
                    old.(prop) = instr.(prop);
                    testCase.setReading(instr, letter, "Temperature");
                end
            end
            [headers, units] = instr.GetHeaders();
            for prop = string(fieldnames(old))'
                instr.(prop) = old.(prop);
            end
        end

        function disconnectIfConnected(~, instr)
            if instr.IsConnected
                evalc("instr.Disconnect()");
            end
        end
    end
end
