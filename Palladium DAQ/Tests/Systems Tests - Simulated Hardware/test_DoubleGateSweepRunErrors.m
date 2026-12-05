classdef test_DoubleGateSweepRunErrors < matlab.unittest.TestCase
    %TEST_DOUBLEGATESWEEPRUNERRORS Tests that a Double 2450 Gate Sweep that cannot run (settings the 2450 cannot take) says so with an error dialogue, with simulated Keithley 2450s
    %Run from the GUI while the measurement loop is running, the sweep is
    %queued and started inside the Main instrument's tick, and a failure
    %there used to be caught by the tick and only logged as a warning in
    %the command window - though the sweep had not run.

    %% Properties
    properties
        ConfigPath;     %Test config, relative to the Palladium.m folder
        Programme;      %The Palladium instance under test, with its GUI
    end

    %% Methods (TestClassSetup)
    methods (TestClassSetup)
        function fixturesSetup(testCase)
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(fileparts(mfilename('fullpath')), "..", "Helpers")));
            testCase.applyFixture(TestHelpers.ProgrammeOutputFixture);
            testCase.ConfigPath = fullfile("Tests", "TestingConfig.json");
        end
    end

    %% Methods (TestMethodSetup)
    methods (TestMethodSetup)
        function setup(testCase)
            pd = Palladium(ConfigFilePath=testCase.ConfigPath);
            testCase.addTeardown(@() pd.Close());
            testCase.Programme = pd;

            %Errors are answered, and counted - the tests say how many to expect
            Palladium.Logging.Logger.TestDialogResponse("set", "Ignore");
            testCase.addTeardown(@() Palladium.Logging.Logger.TestDialogResponse("set", ""));
        end
    end

    %% Methods (Test)
    methods (Test)
        function QueuedRunErrorShowsDialogueTest(testCase)
            %A sweep whose gate voltage would go beyond the 2450's span is
            %queued for the next tick, fails validation, and gives one
            %error dialogue - and the GUI is ready to Run again. (The span
            %depends on several fields, so no one field can refuse it)
            pd = testCase.Programme;

            %As in the default Config.json (the testing config has it on,
            %which shows an error from the tick as a dialogue anyway): a
            %failure in an instrument's tick is only logged as a warning
            pd.Controller.InstrumentController.ErrorOnAllInstrumentErrors = false;

            main = pd.AddInstrument("Keithley2450", ConnectionType="Debug");
            pd.AddInstrument("Keithley2450", ConnectionType="Debug");     %The Gate
            cont = pd.AddInstrumentControl(main, "Double 2450 Gate Sweep");
            warning("off", "MATLAB:structOnObject");
            testCase.addTeardown(@() warning("on", "MATLAB:structOnObject"));
            guiView = struct(cont).GUIView;
            gui = struct(guiView);
            gui.StepSizeVEditField.Value = 5;   %With the default 50 steps, the gate would go to +/-250 V: over the 2450's 210 V

            pd.Start();
            guiView.RunSweep();

            waitTimer = tic();
            while Palladium.Logging.Logger.TestDialogResponse("count") < 1 && toc(waitTimer) < 20
                pause(0.1);
            end

            testCase.verifyEqual(Palladium.Logging.Logger.TestDialogResponse("count"), 1, "The failed sweep is reported with an error dialogue");
            testCase.verifyFalse(struct(cont).PendingRun, "No longer queued");
            testCase.verifyEqual(string(gui.NPLCEditField.Enable), "on", "Ready to Run again");
        end
    end
end
