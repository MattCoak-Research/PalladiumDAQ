function results = DoubleGateSweep_ModeDiagnostic(Settings)
%DoubleGateSweep_ModeDiagnostic - Find out why the Double Gate Sweep's Main instrument hangs in "Source I, measure V" mode. NOT run by the build or CI: needs real Keithley 2450s.
%
%For each Main mode, and with several settings that might slow a reading down (source readback, auto delay), it puts the Main 2450 into the state the
%sweep puts it in - using the Control's own command lists - and takes a number of readings into a buffer, as the sweep's Main loop does but without any
%trigger pulses. It reports the instrument's state and event log, whether the readings finished, and how long each took. The sweep needs every reading to
%take less than the pulse width (the gap between pulses), or the Main misses a pulse and waits for ever.
%
%Optionally (give GateGPIB) it then runs a short real sweep with a second 2450 as the Gate, in each mode, to test the trigger handshake as well. That needs
%the digital I/O line wired between the two instruments, as for a real sweep.
%
%RUNNING
%-------
%With Palladium DAQ on the path (e.g. open the project) and the Palladium DAQ folder as the current folder:
%   addpath("Tests/Connected Hardware/Keithley2450")
%   results = DoubleGateSweep_ModeDiagnostic(MainGPIB = 18)                    %Stage 1 only, no Gate needed
%   results = DoubleGateSweep_ModeDiagnostic(MainGPIB = 18, GateGPIB = 19)     %Both stages
%   results = DoubleGateSweep_ModeDiagnostic(Simulate = true)                  %Dry run with simulated instruments, to check the script itself
%Close Palladium first (or at least stop measurements): the instruments must not be used by anything else. The Main must be set to the TSP command set.
%Use the GPIB addresses of the instruments as set up on your PC (the Main is the 2450 that holds the Double Gate Sweep Control in Palladium).
%
%SAFETY - what it will source
%----------------------------
%Connect the Main to the 1 kOhm resistor (or the device you want to test), not to anything delicate: it sources BiasCurrent_A (default 10 uA, with a
%ComplianceVoltage_V limit of 2 V) in current mode, and Bias_V (default 0.04 V, 0.1 mA limit) in voltage mode, with the output on for a few seconds each.
%The Gate (Stage 2) steps PulseVoltage_V (default 0.01 V) up to +/-0.1 V. Outputs are turned off at the end, and if anything fails. Levels above the safety
%limits below are refused.
%
%Outputs:
%   results - table, one row per Main mode and setting, of what was measured (also printed)
%
%Inputs (name-value):
%   MainGPIB, GateGPIB - GPIB addresses (GateGPIB empty skips Stage 2). GPIBBoard is 0
%   NumReads           - readings taken in each Stage 1 run (default 50)
%   BiasCurrent_A, ComplianceVoltage_V, Bias_V, ComplianceCurrent_A, NPLC - what the Main sources and how it reads; as the sweep's settings
%   PulseWidth_s       - the gap the readings have to fit in (default 0.05, as in the sweeps that hung)
%   Simulate           - true to use simulated instruments (no hardware) and check the script runs

arguments
    Settings.MainGPIB (1,1) double {mustBeInteger, mustBeBetween(Settings.MainGPIB, 0, 30)} = 18
    Settings.GateGPIB double {mustBeScalarOrEmpty, mustBeInteger} = []
    Settings.NumReads (1,1) double {mustBeInteger, mustBePositive} = 50
    Settings.BiasCurrent_A (1,1) double {mustBeLessThanOrEqual(Settings.BiasCurrent_A, 100e-6)} = 10e-6      %Safety limit: 100 uA
    Settings.ComplianceVoltage_V (1,1) double {mustBePositive, mustBeLessThanOrEqual(Settings.ComplianceVoltage_V, 5)} = 2    %Safety limit: 5 V
    Settings.Bias_V (1,1) double {mustBeLessThanOrEqual(Settings.Bias_V, 1)} = 0.04                           %Safety limit: 1 V
    Settings.ComplianceCurrent_A (1,1) double {mustBePositive, mustBeLessThanOrEqual(Settings.ComplianceCurrent_A, 1e-3)} = 1e-4    %Safety limit: 1 mA
    Settings.NPLC (1,1) double = 0.02
    Settings.PulseWidth_s (1,1) double {mustBePositive} = 0.05
    Settings.PulseVoltage_V (1,1) double {mustBeLessThanOrEqual(Settings.PulseVoltage_V, 0.05)} = 0.01       %Stage 2 gate step. Safety limit: 0.05 V (up to +/-0.5 V with the default 20 pulses)
    Settings.Simulate (1,1) logical = false
end

modes = ["SourceVMeasureI", "SourceIMeasureV"];
variants = struct( ...
    "Name", {"as the sweep (readback on, autodelay on)", "readback off", "autodelay off", "readback off, autodelay off"}, ...
    "Readback", {true, false, true, false}, ...
    "AutoDelayOff", {false, false, true, true});

main = connectInstrument("Main", Settings.MainGPIB, Settings.Simulate);
cleanupMain = onCleanup(@() safeOff(main));
gate = [];
if ~isempty(Settings.GateGPIB)
    gate = connectInstrument("Gate", Settings.GateGPIB, Settings.Simulate);
    cleanupGate = onCleanup(@() safeOff(gate)); %#ok<NASGU>
end

%% Stage 1 - the Main on its own
fprintf("\n=== Stage 1: Main instrument alone, %d readings per run (the gap between sweep pulses is %g ms) ===\n", Settings.NumReads, Settings.PulseWidth_s * 1e3);
rows = struct("Mode", {}, "Setting", {}, "Finished", {}, "ReadingsInBuffer", {}, "TotalTime_s", {}, "MedianRead_ms", {}, "MaxRead_ms", {}, ...
    "FitsInGap", {}, "ConfigErrors", {}, "ReadErrors", {});
gs = Palladium.Instruments.Controls.Keithley2450_Double_GateSweep(Instrument = main);
gs.NPLC = Settings.NPLC;
gs.BiasCurrent_A = Settings.BiasCurrent_A;
gs.ComplianceVoltage_V = Settings.ComplianceVoltage_V;
gs.Bias_V = Settings.Bias_V;
gs.Compliance2450_A = Settings.ComplianceCurrent_A;
gs.PulseWidth_s = Settings.PulseWidth_s;

for mode = modes
    gs.SetMode(mode);
    for v = variants
        fprintf("\n--- %s, %s ---\n", mode, v.Name);
        gs.SourceReadback = v.Readback;
        row = runReads(main, gs, v, Settings);
        row.Mode = mode;
        row.Setting = string(v.Name);
        row.FitsInGap = row.Finished && row.MaxRead_ms < Settings.PulseWidth_s * 1e3;
        rows(end+1) = row; %#ok<AGROW>
    end
end
results = struct2table(rows);
fprintf("\n=== Stage 1 results ===\n");
disp(results(:, ["Mode", "Setting", "Finished", "ReadingsInBuffer", "MedianRead_ms", "MaxRead_ms", "FitsInGap"]));

%% Stage 2 - a short real sweep, with the Gate
if ~isempty(gate)
    fprintf("\n=== Stage 2: a real sweep of 20 pulses with the Gate, in each mode ===\n");
    for mode = modes
        fprintf("\n--- %s ---\n", mode);
        sweep = Palladium.Instruments.Controls.Keithley2450_Double_GateSweep(Instrument = main, SecondInstrument = gate);
        sweep.SetMode(mode);
        sweep.NPLC = Settings.NPLC;
        sweep.BiasCurrent_A = Settings.BiasCurrent_A;
        sweep.ComplianceVoltage_V = Settings.ComplianceVoltage_V;
        sweep.Bias_V = Settings.Bias_V;
        sweep.Compliance2450_A = Settings.ComplianceCurrent_A;
        sweep.PulseWidth_s = Settings.PulseWidth_s;
        sweep.OffTime_s = 0.03;
        sweep.NumPulses = 20;
        sweep.PulseVoltage_V = Settings.PulseVoltage_V;
        sweep.FileSettings.SaveSweepFile = false;
        try
            tic();
            sweepData = sweep.Run();
            fprintf("Sweep finished in %.1f s with %d rows.\n", toc(), size(sweepData, 1));
        catch err
            fprintf(2, "Sweep did NOT finish: %s\n", err.message);
        end
        safeOff(main);
        safeOff(gate);
    end
end

fprintf("\nHow to read this: a Source I run that does not finish, or whose longest reading is above %g ms, while the Source V runs are fine, means readings are\n", Settings.PulseWidth_s * 1e3);
fprintf("too slow in that mode - and the settings that bring it under the gap (readback or autodelay off) are the fix to try. If every Stage 1 run is fast and\n");
fprintf("finishes but the Stage 2 sweep still hangs, the trigger handshake is the problem. Send the output back for a look.\n");
end

function row = runReads(main, gs, variant, Settings)
%Configure the Main as the sweep would, take NumReads readings, and report. Always leaves the output off

row = struct("Mode", "", "Setting", "", "Finished", false, "ReadingsInBuffer", NaN, "TotalTime_s", NaN, "MedianRead_ms", NaN, "MaxRead_ms", NaN, ...
    "FitsInGap", false, "ConfigErrors", "", "ReadErrors", "");

%A clean start: stop anything running, read the instrument's protection level before the reset clears it
main.AbortScript();
[~, ovpSetting] = main.GetVoltageSourceOVP();
main.GetErrors();       %Empty the event log, so any errors below are from this run

main.Reset();
writeAll(main, gs.MainFunctionCommands());
main.SetVoltageSourceOVP(ovpSetting);
writeAll(main, gs.MainLevelCommands(Settings.NumReads));    %Includes the output going on and the buffer being made
if variant.AutoDelayOff
    main.WriteCommand("smu.source.autodelay = smu.OFF");
end

%The state the instrument is in now
queries = ["smu.source.func", "smu.measure.func", "smu.measure.sense", "smu.source.output", "smu.source.range", "smu.measure.range", ...
    "smu.source.readback", "smu.source.autodelay", "smu.measure.nplc", "digio.line[6].mode", "digio.line[6].state"];
for q = queries
    try
        fprintf("  %-26s %s\n", q, char(strtrim(string(main.QueryString("print(" + q + ")")))));
    catch err
        fprintf("  %-26s (query failed: %s)\n", q, err.message);
    end
end
row.ConfigErrors = describeErrors(main.GetErrors());
fprintf("  Errors after configuring:   %s\n", row.ConfigErrors);

%The readings, as the Main loop takes them. The commands run as one script, so the reply says when it is done
main.WriteCommand("for i = 1, " + Settings.NumReads + " do smu.measure.read(measBuffer) end print(""DONE"")");
timer = tic();
maxWait_s = 20;
while ~main.IsReplyWaiting() && toc(timer) < maxWait_s
    pause(0.02);
end
row.Finished = main.IsReplyWaiting();
row.TotalTime_s = toc(timer);
if row.Finished
    main.ReadString();
else
    fprintf(2, "  The %d readings did NOT finish in %d s - stopping the script.\n", Settings.NumReads, maxWait_s);
    main.AbortScript();
end

%What the buffer holds
n = str2double(main.QueryString("print(measBuffer.n)"));
row.ReadingsInBuffer = n;
fprintf("  Readings in buffer:         %g of %d, %.3f s in total\n", n, Settings.NumReads, row.TotalTime_s);
if n > 1
    times = str2double(strsplit(strtrim(string(main.QueryString("printbuffer(1, " + n + ", measBuffer.relativetimestamps)"))), ","));
    readings = str2double(strsplit(strtrim(string(main.QueryString("printbuffer(1, " + n + ", measBuffer.readings)"))), ","));
    gaps_ms = diff(times) * 1e3;
    if ~isempty(gaps_ms) && ~all(isnan(gaps_ms))
        row.MedianRead_ms = median(gaps_ms, "omitnan");
        row.MaxRead_ms = max(gaps_ms);
    end
    fprintf("  Time per reading (buffer timestamps): median %.2f ms, longest %.2f ms\n", row.MedianRead_ms, row.MaxRead_ms);
    fprintf("  Median reading:             %.5g\n", median(readings, "omitnan"));
end
row.ReadErrors = describeErrors(main.GetErrors());
fprintf("  Errors after reading:       %s\n", row.ReadErrors);
safeOff(main);
end

function instr = connectInstrument(role, gpibAddress, simulate)
%A Keithley 2450 on GPIB board 0 (or simulated), connected
instr = Palladium.Instruments.Keithley2450();
instr.Name = "K2450_" + role;
if simulate
    instr.Connection_Type = Palladium.Enums.ConnectionType.Debug;
else
    instr.Connection_Type = Palladium.Enums.ConnectionType.GPIB;
    instr.GPIB_Address = gpibAddress;
end
instr.Connect();
if ~simulate
    fprintf("%s: %s\n", role, char(strtrim(string(instr.QueryString("*IDN?")))));
end
end

function writeAll(instr, commands)
%Send each command in a string array, in order
for k = 1:numel(commands)
    instr.WriteCommand(commands(k));
end
end

function text = describeErrors(errors)
%The instrument's errors as one line of text
if isempty(errors)
    text = "none";
else
    text = strjoin(arrayfun(@(e) string(e.Code) + " " + string(e.Message), errors), "; ");
end
end

function safeOff(instr)
%Turn an instrument's output off - never errors, so it can run on the way out of a failure
try
    instr.TurnOutputOff();
catch
end
end
