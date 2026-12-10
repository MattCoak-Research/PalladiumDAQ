classdef test_PresetSaveLoad < matlab.unittest.TestCase
    %TEST_PRESETSAVELOAD Tests saving the plotting tabs and windows to a preset (Save Preset), and loading them back

    %% Properties
    properties
        ConfigPath;     %Test config, relative to the Palladium.m folder
        Folder;         %Fresh folder in Testing Data Files for each test's preset files
        Programme;      %The Palladium instance under test, with its GUI
    end

    %% Methods (TestClassSetup)
    methods (TestClassSetup)
        function fixturesSetup(testCase)
            %Palladium writes its data files, sequences and logs to the
            %Data, Sequences and Logs folders in Testing Data Files (see
            %TestingConfig.json). The fixture removes them again afterwards.
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(fileparts(mfilename('fullpath')), "..", "Helpers")));
            testCase.applyFixture(TestHelpers.ProgrammeOutputFixture);
            testCase.ConfigPath = fullfile("Tests", "TestingConfig.json");
        end
    end

    %% Methods (TestMethodSetup)
    methods (TestMethodSetup)
        function setup(testCase)
            fixture = testCase.applyFixture(TestHelpers.DataFolderFixture);
            testCase.Folder = string(fixture.Folder);
            pd = Palladium(ConfigFilePath=testCase.ConfigPath);
            testCase.addTeardown(@() pd.Close());
            testCase.Programme = pd;
        end
    end

    %% Methods (Test)
    methods (Test)
        function SavesGridSizeAndEveryPlotter(testCase)
            %A 2x2 tab: saved as Row and Col, with each plotter's axes in
            %grid order (along each row in turn)
            testCase.addTab(2, 2);

            tab = testCase.savedSpecs(testCase.save("Saved.json"), "PlottingTabs");

            testCase.verifyEqual([tab.Row, tab.Col], [2, 2]);
            testCase.verifyFalse(isfield(tab, "Column"));
            testCase.verifyEqual(string(tab.DefaultXAxis)', ["X1", "X2", "X3", "X4"]);
            for k = 1 : 4
                ya = string(tab.DefaultYAxes{k})';
                testCase.verifyEqual(ya(1:2), ["Y" + k + "a", "Y" + k + "b"], "Plotter " + k);
            end
        end

        function TabRoundTrip(testCase)
            %Loading a saved preset gives a tab like the original: saving
            %again, the loaded tab's settings match the original's
            testCase.addTab(2, 2);
            path = testCase.save("First.json");

            Palladium.Utilities.PluginLoading.ApplyPresetFromJson(testCase.Programme.Controller, testCase.Programme.View, path);

            tabs = testCase.savedSpecs(testCase.save("Second.json"), "PlottingTabs");
            testCase.verifyNumElements(tabs, 2);
            testCase.verifyEqual(tabs(2), tabs(1));
        end

        function WindowRoundTrip(testCase)
            %The same for a separate plotting window, with a 1x2 grid
            plotters = testCase.Programme.View.AddNewPlottingWindow(1, 2);
            testCase.setAxes(plotters);
            path = testCase.save("First.json");

            Palladium.Utilities.PluginLoading.ApplyPresetFromJson(testCase.Programme.Controller, testCase.Programme.View, path);

            windows = testCase.savedSpecs(testCase.save("Second.json"), "PlottingWindows");
            testCase.verifyNumElements(windows, 2);
            testCase.verifyEqual([windows(1).Row, windows(1).Col], [1, 2]);
            testCase.verifyEqual(string(windows(1).DefaultXAxis)', ["X1", "X2"]);
            testCase.verifyEqual(windows(2), windows(1));
        end

        function GapInYAxesKeepsPositions(testCase)
            %A plotter with only its second y axis set: it stays the second
            %after saving and loading. And a plotter with no x axis doesn't
            %move the next plotter's x axis
            plotters = testCase.Programme.View.AddNewPlottingTab(1, 2);
            plotters(1).SetDefaultYAxes([], "OnlyY2", [], []);
            plotters(2).SetDefaultXAxis("X2");
            path = testCase.save("First.json");

            tab = testCase.savedSpecs(path, "PlottingTabs");
            testCase.verifyEqual(string(tab.DefaultXAxis)', ["", "X2"]);
            testCase.verifyEqual(string(tab.DefaultYAxes{1})', ["", "OnlyY2", "", ""]);

            Palladium.Utilities.PluginLoading.ApplyPresetFromJson(testCase.Programme.Controller, testCase.Programme.View, path);
            tabs = testCase.savedSpecs(testCase.save("Second.json"), "PlottingTabs");
            testCase.verifyEqual(tabs(2), tabs(1));
        end

        function InstrumentsWithDifferentSettingsSaveAndLoadTest(testCase)
            %A MercuryITC and a MercuryIPS together: their saved entries have different fields (the IPS has
            %Controls, the ITC doesn't, or the like), which made Save Preset fail concatenating them
            pd = testCase.Programme;
            pd.AddInstrument("MercuryITC", ConnectionType="Debug");
            pd.AddInstrument("MercuryIPS", ConnectionType="Debug");

            path = testCase.save("Instruments.json");

            data = jsondecode(fileread(path));
            entries = data.Instruments;
            if isstruct(entries), entries = num2cell(entries); end     %jsondecode gives a cell array when the entries' fields differ
            types = cellfun(@(i) string(i.Type), entries(:));
            testCase.verifyEqual(types, ["MercuryITC"; "MercuryIPS"]);

            Palladium.Utilities.PluginLoading.ApplyPresetFromJson(pd.Controller, pd.View, path);
            names = cellfun(@(i) string(i.Name), pd.Controller.InstrumentController.GetInstruments());
            testCase.verifyNumElements(names, 4, "The preset's two instruments are added to the two already there");
        end

        function CategoricalSettingsLoadAsCategoricalsTest(testCase)
            %A Lakeshore's input readings are categoricals. Loaded as plain text, its headers were wrong
            %(an enabled input missing) and the measurement failed to start
            pd = testCase.Programme;
            path = fullfile(testCase.Folder, "Lakeshore.json");
            writelines("{""Instruments"": [{""Type"": ""Lakeshore350"", ""Properties"": {""Name"": ""Ls350"", ""Connection_Type"": ""Debug"", " + ...
                """Ch_A_Reading"": ""Disabled"", ""Ch_B_Reading"": ""Resistance"", ""Ch_C_Reading"": ""Disabled"", ""Ch_D_Reading"": ""Temperature"", " + ...
                """Ch_D_Name"": ""Probe Temperature (K)"", ""ControlChannel"": ""D"", ""HeaterChannel"": ""Ch2""}}]}", path);

            Palladium.Utilities.PluginLoading.ApplyPresetFromJson(pd.Controller, pd.View, path);

            instr = pd.Controller.InstrumentController.GetInstruments();
            instr = instr{end};
            testCase.verifyClass(instr.Ch_D_Reading, "categorical");
            testCase.verifyClass(instr.ControlChannel, "categorical");
            [headers, ~] = instr.GetHeaders();
            testCase.verifyEqual(headers, ["Ch B Resistance (Ω)", "Probe Temperature (K)", "Ch D Resistance (Ω)", "Ls350 Heater Power (W)"]);
        end

        function InvalidCategoricalValueIsLoggedAndSkippedTest(testCase)
            %A value that isn't one of the categories is logged, and the setting keeps its default
            pd = testCase.Programme;
            path = fullfile(testCase.Folder, "BadValue.json");
            writelines("{""Instruments"": [{""Type"": ""Lakeshore350"", ""Properties"": {""Name"": ""Ls350"", ""Ch_A_Reading"": ""Banana""}}]}", path);

            output = evalc("Palladium.Utilities.PluginLoading.ApplyPresetFromJson(pd.Controller, pd.View, path)");

            testCase.verifySubstring(output, "'Banana' is not a valid value for Ch_A_Reading");
            instr = pd.Controller.InstrumentController.GetInstruments();
            instr = instr{end};
            testCase.verifyEqual(string(instr.Ch_A_Reading), "Temperature");
        end

        function BadPresetEntryIsLoggedNotAMATLABWarning(testCase)
            %A bad entry is skipped and logged through the Logger, like the
            %rest of Palladium's warnings - not a MATLAB warning, which the
            %compiled app shows as an error box. The good entry still loads
            path = fullfile(testCase.Folder, "Bad.json");
            writelines("{""Instruments"": [{""Properties"": {""Name"": ""NoType""}}, {""Type"": ""Keithley2000""}]}", path);

            output = "";
            testCase.verifyWarningFree(@() applyPreset());
            testCase.verifySubstring(output, "instrument entry 1 has no Type - skipping it");
            names = cellfun(@(i) string(i.Name), testCase.Programme.Controller.InstrumentController.GetInstruments());
            testCase.verifyEqual(names, "K2000_1");

            function applyPreset()
                output = evalc("Palladium.Utilities.PluginLoading.ApplyPresetFromJson(testCase.Programme.Controller, testCase.Programme.View, path)");
            end
        end
    end

    %% Methods (Private)
    methods (Access = private)
        function addTab(testCase, rows, cols)
            %A plotting tab whose plotters each have their own default axes
            plotters = testCase.Programme.View.AddNewPlottingTab(rows, cols);
            testCase.setAxes(plotters);
        end

        function setAxes(~, plotters)
            %Plotter k gets x axis Xk, and y axes Yka and Ykb
            for k = 1 : numel(plotters)
                plotters(k).SetDefaultXAxis("X" + k);
                plotters(k).SetDefaultYAxes("Y" + k + "a", "Y" + k + "b", [], []);
            end
        end

        function path = save(testCase, fileName)
            %Save a preset, as Save Preset does
            path = fullfile(testCase.Folder, fileName);
            ctrl = testCase.Programme.Controller;
            Palladium.Utilities.PluginLoading.SavePresetToJson(ctrl, ctrl.InstrumentController, testCase.Programme.View, path);
        end

        function specs = savedSpecs(~, path, section)
            %The PlottingTabs or PlottingWindows of a saved preset, as a
            %struct array
            data = jsondecode(fileread(path));
            specs = data.(section);
            if iscell(specs)
                specs = [specs{:}];
            end
        end
    end
end
