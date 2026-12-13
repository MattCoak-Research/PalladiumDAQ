classdef test_AllInstruments_SimulationMode < matlab.unittest.TestCase
    %TEST_ALLINSTRUMENTS_SIMULATIONMODE Tests every built-in instrument driver, and the template, in simulation (Debug): it constructs with no hardware, connects, and Measure returns one value per header
    %One test per driver file in +Palladium/+Instruments, so a new
    %driver is tested automatically, plus the template for new drivers in
    %ExamplesAndTemplates/Instruments.

    %% Properties (TestParameter)
    properties (TestParameter)
        Driver = driverNames();     %Class names of the drivers to test
    end

    %% Methods (Test)
    methods (Test)
        function MeasureMatchesHeaders(testCase, Driver)
            %PPMS simulates through Quantum Design's own .NET libraries:
            %QDInterface.dll (bundled) and QDInstrument.dll, which users
            %install from Quantum Design (it is licensed, so it is not in
            %git) - so it runs only on a Windows machine that has them
            driversDir = "";
            if Driver == "PPMS"
                driversDir = ppmsDriversDirectory();
                testCase.assumeTrue(strlength(driversDir) > 0, "PPMS needs Quantum Design's QDInstrument.dll (installed separately, Windows only), even in simulation. It was not found in Instrument Drivers/Quantum Design/PPMS Communication in the user files folder set in the Palladium config");
            end

            if Driver == "TemplateInstrumentClass"
                %The template isn't in a namespace folder - it becomes a
                %Palladium.Instruments driver when copied to a user files folder
                testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(sourceRoot(), "ExamplesAndTemplates", "Instruments")));
                instr = TemplateInstrumentClass();
            else
                instr = feval("Palladium.Instruments." + Driver);
            end
            if driversDir ~= ""
                instr.InstrumentDriversDir = driversDir;    %As Palladium sets it when the instrument is added
            end
            testCase.addTeardown(@() testCase.disconnectIfConnected(instr));

            instr.Connection_Type = Palladium.Enums.ConnectionType.Debug;
            evalc("instr.Connect()");     %Swallow the 'Connected to simulated...' message
            [headers, units] = instr.GetHeaders();
            dataRow = instr.Measure();

            %Drivers that record only through a Scan Control (network
            %analysers) have no per-tick columns: 0 headers and 0 values
            %is consistent too
            testCase.verifyNumElements(units, numel(headers), "GetHeaders should return one unit per header");
            testCase.verifyNumElements(dataRow, numel(headers), "Measure should return one value per header");
            testCase.verifyClass(dataRow, "double");
        end
    end

    methods (Access = private)
        function disconnectIfConnected(~, instr)
            %Teardown - a test skipped before connecting has nothing to disconnect
            if instr.IsConnected
                evalc("instr.Disconnect()");
            end
        end
    end
end

function names = driverNames()
%Class names of the driver files in +Palladium/+Instruments, and the
%template, as a cell array for the TestParameter, leaving out the
%prototyping instrument
excluded = "TestInstrument";    %Scratch instrument for prototyping new features (not shipped) - its Measure currently errors on the first call

files = dir(fullfile(sourceRoot(), "+Palladium", "+Instruments", "*.m"));
names = erase(string({files.name}), ".m");
names = cellstr([setdiff(names, excluded), "TemplateInstrumentClass"]);
end

function folder = ppmsDriversDirectory()
%The user files folder's Instrument Drivers folder, if it holds both PPMS dlls, else "". The user files folder is the one in the Palladium config (read only - never created here), so this is empty on a machine with no config, such as CI
folder = "";
if ~ispc
    return;
end
try
    configIO = Palladium.Utilities.ConfigIO();
    configPath = configIO.GetConfigPath(ApplicationDir=sourceRoot());
    if ~isfile(configPath)
        return;
    end
    config = readstruct(configPath);
    candidate = fullfile(string(config.PathSettings.UserFilesDirectory), "Palladium DAQ - User Files", "Instrument Drivers");
    commDir = fullfile(candidate, "Quantum Design", "PPMS Communication");
    if isfile(fullfile(commDir, "QDInstrument.dll")) && isfile(fullfile(commDir, "QDInterface.dll"))
        folder = candidate;
    end
catch
    %No readable config - the test is skipped
end
end

function folder = sourceRoot()
%The source root folder, holding Palladium.m
folder = fileparts(fileparts(fileparts(fileparts(mfilename("fullpath")))));     %Tests/Unit Tests/Instruments -> source root
end
