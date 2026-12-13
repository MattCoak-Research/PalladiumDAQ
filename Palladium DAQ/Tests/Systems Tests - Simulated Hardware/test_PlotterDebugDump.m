classdef test_PlotterDebugDump < matlab.unittest.TestCase
    %TEST_PLOTTERDEBUGDUMP Tests the TEMPORARY plotter debug dump (Settings window, Plotter Debug button): it writes a file with the programme state, the plotters and the Preset.
    %Remove with the dump itself (Palladium.Utilities.PlotterDebugDump) once the plotter fault is fixed.

    %% Properties
    properties
        Programme;      %The Palladium instance under test, with its GUI
    end

    %% Methods (TestClassSetup)
    methods (TestClassSetup)
        function fixturesSetup(testCase)
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(fileparts(mfilename('fullpath')), "..", "Helpers")));
            testCase.applyFixture(TestHelpers.ProgrammeOutputFixture);
            warning("off", "MATLAB:structOnObject");
            testCase.addTeardown(@() warning("on", "MATLAB:structOnObject"));
        end
    end

    %% Methods (TestMethodSetup)
    methods (TestMethodSetup)
        function setup(testCase)
            pd = Palladium(ConfigFilePath=fullfile("Tests", "TestingConfig.json"));
            testCase.addTeardown(@() pd.Close());
            testCase.Programme = pd;
        end
    end

    %% Methods (Test)
    methods (Test)
        function DumpListsEveryPlotterAndTheSectionsTest(testCase)
            pd = testCase.Programme;
            view = struct(pd).View;
            pd.AddInstrument("MercuryITC", ConnectionType="Debug");
            view.AddNewPlottingWindow(2, 2);

            text = testCase.dump();

            testCase.verifySubstring(text, "PLOTTER DEBUG DUMP");
            testCase.verifySubstring(text, "==================== Programme");
            testCase.verifySubstring(text, "==================== Plotting windows and tabs");
            testCase.verifySubstring(text, "==================== Preset");
            testCase.verifySubstring(text, "plotting windows: 1");
            testCase.verifyGreaterThanOrEqual(count(text, "--- Plotter "), 4, "The window's four plotters, plus any in the main window");
            testCase.verifySubstring(text, "--- Plotter 4 ---");
            testCase.verifySubstring(text, "registered with the plotting controller: true");
            testCase.verifySubstring(text, "SelectedXAxisIndex, String: ");
            testCase.verifyFalse(contains(text, "THIS SECTION FAILED"), "A section failed:" + newline + text);
            testCase.verifyFalse(contains(text, "COULD NOT BE READ"), "A plotter could not be read:" + newline + text);
        end

        function PlotterThatNeverPlottedIsShownAsSuchTest(testCase)
            %The data lines of a plotter with nothing selected are not graphics objects: the dump says so
            pd = testCase.Programme;
            view = struct(pd).View;
            view.AddNewPlottingWindow(1, 1);

            text = testCase.dump();

            testCase.verifySubstring(text, "not a graphics object");
        end

        function DumpWorksWithNoPlottersTest(testCase)
            text = testCase.dump();
            testCase.verifySubstring(text, "plotter panels found in any figure: 0");
            testCase.verifyFalse(contains(text, "THIS SECTION FAILED"), text);
        end
    end

    %% Methods (Private)
    methods (Access = private)
        function text = dump(testCase)
            %Write the dump through the Controller, as the button does, and read it back
            pd = testCase.Programme;
            controller = struct(pd).Controller;
            filePath = controller.SavePlotterDebugDump(struct(pd).View);
            testCase.addTeardown(@() delete(filePath));
            testCase.verifyTrue(isfile(filePath));
            text = string(fileread(filePath, Encoding = "UTF-8"));
        end
    end
end
