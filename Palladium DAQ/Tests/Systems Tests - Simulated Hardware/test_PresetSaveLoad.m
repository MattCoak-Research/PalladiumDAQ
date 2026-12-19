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
            testCase.verifyEqual(rmfield(windows(2), "Layout"), rmfield(windows(1), "Layout"));
            testCase.verifyTrue(isfield(windows(2), "Layout"), "Each window's position is saved");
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

    %% Methods (Test) - window positions and Big Number Displays
    methods (Test)
        function PlottingWindowPositionRoundTripTest(testCase)
            %A plotting window is saved with its position, size and state, and loaded back in the same place
            pd = testCase.Programme;
            pd.View.AddNewPlottingWindow(1, 2);
            [~, wins] = pd.View.GetPlottingWindowsAndTabs();
            wins{end}.OuterPosition = [30 120 640 420];
            expected = wins{end}.OuterPosition;
            path = testCase.save("Window.json");

            window = testCase.savedSpecs(path, "PlottingWindows");
            testCase.verifyEqual(reshape(window(end).Layout.Position, 1, 4), expected);
            testCase.verifyEqual(string(window(end).Layout.State), "normal");

            Palladium.Utilities.PluginLoading.ApplyPresetFromJson(pd.Controller, pd.View, path);
            [~, wins] = pd.View.GetPlottingWindowsAndTabs();
            testCase.verifyEqual(wins{end}.OuterPosition, expected);
        end

        function PlottingWindowSavedOffScreenIsMovedOntoAScreenTest(testCase)
            pd = testCase.Programme;
            path = fullfile(testCase.Folder, "OffScreen.json");
            writelines("{""PlottingWindows"": [{""Row"": 1, ""Col"": 1, ""Layout"": {""Position"": [-9000, 9000, 600, 400], ""State"": ""normal""}}]}", path);

            Palladium.Utilities.PluginLoading.ApplyPresetFromJson(pd.Controller, pd.View, path);

            [~, wins] = pd.View.GetPlottingWindowsAndTabs();
            pos = wins{end}.OuterPosition;
            monitors = Palladium.Utilities.GUIUtils.WindowMonitors();
            onAScreen = any(pos(1) >= monitors(:,1) & pos(2) >= monitors(:,2) & ...
                pos(1) + pos(3) <= monitors(:,1) + monitors(:,3) & pos(2) + pos(4) <= monitors(:,2) + monitors(:,4));
            testCase.verifyTrue(onAScreen, "The window should be fully on a screen");
        end

        function PlottingWindowWithoutALayoutLoadsTest(testCase)
            %A preset saved before positions were saved
            pd = testCase.Programme;
            path = fullfile(testCase.Folder, "Old.json");
            writelines("{""PlottingWindows"": [{""Row"": 1, ""Col"": 2}]}", path);
            [~, before] = pd.View.GetPlottingWindowsAndTabs();

            Palladium.Utilities.PluginLoading.ApplyPresetFromJson(pd.Controller, pd.View, path);

            [~, after] = pd.View.GetPlottingWindowsAndTabs();
            testCase.verifyNumElements(after, numel(before) + 1);
        end

        function BigNumberDisplaysRoundTripTest(testCase)
            %A display is saved with its column's header, format and position - not its value - and loads back
            %in the same place, found by header
            pd = testCase.Programme;
            pd.AddInstrument("Keithley2000", ConnectionType="Debug");
            pd.SetUpdateTime(0.1);
            pd.Start();
            pause(0.5);
            header = string(pd.Controller.Headers{1});

            display = pd.Controller.OpenBigNumberDisplay(1, SignificantFigures=3);
            display.Figure.OuterPosition = [40 140 380 240];
            expected = display.Figure.OuterPosition;
            path = testCase.save("Displays.json");
            data = jsondecode(fileread(path));
            entry = data.BigNumberDisplays;
            if iscell(entry), entry = entry{1}; end
            testCase.verifyEqual(string(entry.Header), header);
            testCase.verifyEqual(entry.SignificantFigures, 3);
            testCase.verifyEqual(reshape(entry.Layout.Position, 1, 4), expected);
            testCase.verifyFalse(isfield(entry, "DisplayedValue"), "The value shown is not saved");

            %Close it and load the preset back: its column is already known
            delete(display);
            Palladium.Utilities.PluginLoading.ApplyPresetFromJson(pd.Controller, pd.View, path);

            displays = pd.Controller.GetBigNumberDisplays();
            testCase.verifyNumElements(displays, 1);
            testCase.verifyEqual(displays.ColumnHeader, header);
            testCase.verifyTrue(displays.IsBound);
            testCase.verifyEqual(displays.SignificantFigures, 3);
            testCase.verifyEqual(displays.Figure.OuterPosition, ...
                Palladium.Utilities.GUIUtils.ClampRectangleToMonitors(expected, Palladium.Utilities.GUIUtils.WindowMonitors()));
            pause(0.5);
            testCase.verifyNotEqual(displays.DisplayedValue, "-", "It shows its column's value");
        end

        function BigNumberDisplayWithNoSuchColumnStaysBlankTest(testCase)
            pd = testCase.Programme;
            pd.AddInstrument("Keithley2000", ConnectionType="Debug");
            pd.SetUpdateTime(0.1);
            path = fullfile(testCase.Folder, "Gone.json");
            writelines("{""BigNumberDisplays"": [{""Header"": ""Gone - Temperature (K)"", ""Units"": ""K""}]}", path);
            Palladium.Utilities.PluginLoading.ApplyPresetFromJson(pd.Controller, pd.View, path);

            %Open before any measurements, showing "-"
            display = pd.Controller.GetBigNumberDisplays();
            testCase.verifyNumElements(display, 1);
            testCase.verifyFalse(display.IsBound);
            testCase.verifyEqual(display.DisplayedValue, "-");
            testCase.verifyEqual(display.Units, "K");

            %Starting finds no such column: still "-"
            evalc("pd.Start()");
            pause(0.5);
            testCase.verifyFalse(display.IsBound);
            testCase.verifyEqual(display.DisplayedValue, "-");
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
