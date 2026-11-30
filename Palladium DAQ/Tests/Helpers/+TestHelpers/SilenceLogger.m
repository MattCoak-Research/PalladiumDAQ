function SilenceLogger(testCase)
%SilenceLogger - Keep the Logger's messages out of a test's output, for tests whose code logs warnings or errors that are expected (e.g. a fake instrument that does not apply a setting).
%Call it from a TestMethodSetup. The Logger is put back to its defaults when the test ends. A test that checks what was logged should reset the Logger itself
%(Palladium.Logging.Logger.ResetForTest) or set it up as test_Logger's configure does, to see the messages.
%
%Inputs:
%   testCase - the running matlab.unittest.TestCase

arguments
    testCase (1,1) matlab.unittest.TestCase;
end

%Passing a Controller sets all the Logger's levels, as the Controller does at start-up
Palladium.Logging.Logger.Log("Debug", "Silencing the Logger for test", "Controller", true, ...
    "LogFileDirectory", "", "LogFileFileName", "", ...
    "CommandWindowMessageLevel", "Off", "GUIMessageLevel", "Off", "LogFileMessageLevel", "Off");
testCase.addTeardown(@() Palladium.Logging.Logger.ResetForTest());
end
