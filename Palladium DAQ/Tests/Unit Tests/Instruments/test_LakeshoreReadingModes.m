classdef test_LakeshoreReadingModes < matlab.unittest.TestCase
    %TEST_LAKESHOREREADINGMODES Tests what each Lakeshore input records, by its reading mode, in the headers and the data
    %Temperature records the temperature and the resistance, Resistance only
    %the resistance (no calibration curve held, or a resistance measurement),
    %and Disabled nothing. Run in simulation (Debug), for every Lakeshore
    %driver. The 370 and 372 have a single input, set with `Reading`, and no Disabled

    %% Properties (TestParameter)
    properties (TestParameter)
        %Drivers with several inputs: the input letters, and the property setting each one's reading
        Model = struct( ...
            "LS331", struct("Driver", "Lakeshore331", "Inputs", ["A", "B"]), ...
            "LS340", struct("Driver", "Lakeshore340", "Inputs", ["A", "B"]), ...
            "LS350", struct("Driver", "Lakeshore350", "Inputs", ["A", "B", "C", "D"]));

        %Drivers with a single input
        SingleInputModel = struct("LS370", "Lakeshore370", "LS372", "Lakeshore372");
    end

    %% Methods (Test)
    methods (Test)
        function TemperatureRecordsTemperatureAndResistanceTest(testCase, Model)
            instr = testCase.makeInstrument(Model.Driver);

            [headers, units] = instr.GetHeaders();
            dataRow = instr.Measure();

            n = 2 * numel(Model.Inputs) + 1;
            testCase.verifyNumElements(headers, n, "Temperature and resistance for each input, then the heater power");
            testCase.verifyEqual(units(1:2), ["K", "Ω"]);
            testCase.verifyNumElements(dataRow, n, "One value per header");
        end

        function ResistanceRecordsOnlyTheResistanceTest(testCase, Model)
            instr = testCase.makeInstrument(Model.Driver);
            for letter = Model.Inputs
                testCase.setReading(instr, letter, "Resistance");
            end

            [headers, units] = instr.GetHeaders();
            dataRow = instr.Measure();

            n = numel(Model.Inputs) + 1;
            testCase.verifyNumElements(headers, n, "Only the resistance for each input, then the heater power");
            testCase.verifyEqual(units(1:end-1), repmat("Ω", 1, numel(Model.Inputs)), "No temperature columns");
            testCase.verifyNumElements(dataRow, n);
            testCase.verifyFalse(any(isnan(dataRow)), "Every value is a real reading");
        end

        function DisabledInputHasNoColumnsTest(testCase, Model)
            instr = testCase.makeInstrument(Model.Driver);
            testCase.setReading(instr, Model.Inputs(1), "Disabled");

            [headers, units] = instr.GetHeaders();
            dataRow = instr.Measure();

            expected = 2 * (numel(Model.Inputs) - 1) + 1;
            testCase.verifyNumElements(headers, expected);
            testCase.verifyNumElements(units, expected, "One unit per header");
            testCase.verifyNumElements(dataRow, expected, "One value per header");
        end

        function OnlyTheDisabledInputIsDroppedTest(testCase, Model)
            %The other inputs keep their own columns - the later input's column isn't taken over by the disabled one's
            instr = testCase.makeInstrument(Model.Driver);
            [headersBefore, ~] = instr.GetHeaders();
            testCase.setReading(instr, Model.Inputs(1), "Disabled");

            [headers, ~] = instr.GetHeaders();

            testCase.verifyEqual(headers, headersBefore(3:end));
        end

        function MixedReadingsKeepTheirColumnsInOrderTest(testCase, Model)
            %First input Resistance, second Temperature: the first's resistance, then the second's temperature and resistance
            instr = testCase.makeInstrument(Model.Driver);
            for letter = Model.Inputs(3:end)
                testCase.setReading(instr, letter, "Disabled");
            end
            testCase.setReading(instr, Model.Inputs(1), "Resistance");

            [headers, units] = instr.GetHeaders();
            dataRow = instr.Measure();

            testCase.verifyEqual(units, ["Ω", "K", "Ω", "W"]);
            testCase.verifyNumElements(headers, 4);
            testCase.verifyNumElements(dataRow, 4);
        end

        function AllInputsDisabledLeavesTheHeaterPowerTest(testCase, Model)
            instr = testCase.makeInstrument(Model.Driver);
            for letter = Model.Inputs
                testCase.setReading(instr, letter, "Disabled");
            end

            [headers, ~] = instr.GetHeaders();
            dataRow = instr.Measure();

            testCase.verifyNumElements(headers, 1);
            testCase.verifyNumElements(dataRow, 1);
            testCase.verifySubstring(headers, "Heater Power");
        end

        function ResistanceColumnsAreNamedTheSameOnEveryModelTest(testCase, Model)
            %"Ch A Resistance (Ω)", "Ch B Resistance (Ω)", ... whichever model and reading mode
            instr = testCase.makeInstrument(Model.Driver);
            [headers, ~] = instr.GetHeaders();
            expected = "Ch " + Model.Inputs + " Resistance (Ω)";
            testCase.verifyEqual(headers(contains(headers, "Resistance")), expected);

            for letter = Model.Inputs
                testCase.setReading(instr, letter, "Resistance");
            end
            [headers, ~] = instr.GetHeaders();
            testCase.verifyEqual(headers(1:numel(Model.Inputs)), expected);
        end

        function SingleInputModelsNameTheirColumnsLikeTheOthersTest(testCase, SingleInputModel)
            instr = testCase.makeInstrument(SingleInputModel);
            [headers, ~] = instr.GetHeaders();
            testCase.verifyEqual(headers(1:2), ["Channel 1 Temperature (K)", "Ch 1 Resistance (Ω)"]);
        end

        function SingleInputTemperatureRecordsTemperatureAndResistanceTest(testCase, SingleInputModel)
            instr = testCase.makeInstrument(SingleInputModel);

            [headers, units] = instr.GetHeaders();
            dataRow = instr.Measure();

            testCase.verifyEqual(units, ["K", "Ω", "W"]);
            testCase.verifyNumElements(headers, 3);
            testCase.verifyNumElements(dataRow, 3);
        end

        function SingleInputResistanceRecordsOnlyTheResistanceTest(testCase, SingleInputModel)
            instr = testCase.makeInstrument(SingleInputModel);
            instr.Reading = instr.MeasType("Resistance");

            [headers, units] = instr.GetHeaders();
            dataRow = instr.Measure();

            testCase.verifyEqual(units, ["Ω", "W"]);
            testCase.verifyNumElements(headers, 2);
            testCase.verifyNumElements(dataRow, 2);
        end
    end

    %% Methods (Private)
    methods (Access = private)
        function instr = makeInstrument(testCase, driver)
            %A driver connected in simulation
            instr = feval("Palladium.Instruments." + driver);
            testCase.addTeardown(@() testCase.disconnectIfConnected(instr));
            instr.Connection_Type = Palladium.Enums.ConnectionType.Debug;
            evalc("instr.Connect()");
        end

        function setReading(~, instr, letter, reading)
            %Set an input's reading, e.g. Ch_A_Reading to Disabled
            instr.("Ch_" + letter + "_Reading") = instr.MeasType(reading);
        end

        function disconnectIfConnected(~, instr)
            if instr.IsConnected
                evalc("instr.Disconnect()");
            end
        end
    end
end
