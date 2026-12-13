classdef MercuryITC < Palladium.Core.Instrument
    %MercuryITC - Instrument driver for the Oxford Instruments Mercury iTC temperature controller.
    %Logs one reading per device board each measurement tick: temperature (K)
    %for temperature sensors, heater power (% of the heater's maximum power,
    %PMAX, as on the front panel) for heaters, valve opening (%)
    %for auxiliary (gas flow) boards and pressure for pressure sensors. When it
    %connects, the driver reads the instrument's device catalogue (`SYS:CAT`)
    %and fills each `Channel_n_Name` left at "Default" with the next device
    %address found, such as `DEV:MB1.T1:TEMP`. Up to 8 devices are logged, one
    %data column each.
    %
    %The temperature control loops can be driven from scripts or sequences -
    %`SetTemperatureSetpoint`, `SetPIDValues`, `EnablePIDControl`,
    %`AssignHeaterToLoop` and so on - or from the Temperature Control tab,
    %which mirrors the front panel's Control Loop Configuration screen (sensor,
    %heater, gas flow, set point and PID, each with an Auto/Manual toggle).
    %
    %The Mercury iTC connects over Ethernet (always port 7020), RS-232 / USB
    %(Serial, set to 115200 baud here) or GPIB (with the optional GPIB board;
    %SCPI commands use GPIB secondary address 1, which the driver sets), and
    %must be set to use its SCPI command set rather than the legacy one. Level meter (LVL) signals and the
    %Lambda and HelioxX control modes are not implemented. Ported from the
    %mercuryITC.py driver (Benno Meier, 2015), and checked against the Mercury
    %iTC User Manual (MAN-NS-0014, Revision B), chapter 10.

    %% Properties (Constant, Private)
    properties(Constant, Access = private)
        NumChannels = 8;                                        %Number of Channel_n_Name properties, so the maximum number of devices logged
    end

    %% Properties (Public)
    properties(Access = public)
        FullName = "Oxford Instruments Mercury iTC";            %Full name, displayed in the GUI
    end

    %% Properties (Public, Set Observable)
    % These properties will appear in the Instrument Settings GUI and are editable there
    properties(Access = public, SetObservable)
        Name = "MercuryITC";                                    %Instrument name, used as the prefix of its data column headers
        Connection_Type = Palladium.Enums.ConnectionType.Ethernet;  %Type of connection to use to communicate with the instrument. Debug allows testing without a physical instrument.
        Channel_1_Name (1,1) string = "Default";                %Device address logged in column 1, e.g. "DEV:MB1.T1:TEMP". "Default" is filled from the device catalogue when connecting. This must be a real address - to label a column, use Channel_1_Alias.
        Channel_1_Alias (1,1) string = "";                      %Optional label for column 1, used in its data column header in place of the device address. Blank for none.
        Channel_2_Name (1,1) string = "Default";                %Device address logged in column 2, or "Default" to fill it from the device catalogue
        Channel_2_Alias (1,1) string = "";                      %Optional label for column 2, used in its data column header in place of the device address. Blank for none.
        Channel_3_Name (1,1) string = "Default";                %Device address logged in column 3, or "Default" to fill it from the device catalogue
        Channel_3_Alias (1,1) string = "";                      %Optional label for column 3, used in its data column header in place of the device address. Blank for none.
        Channel_4_Name (1,1) string = "Default";                %Device address logged in column 4, or "Default" to fill it from the device catalogue
        Channel_4_Alias (1,1) string = "";                      %Optional label for column 4, used in its data column header in place of the device address. Blank for none.
        Channel_5_Name (1,1) string = "Default";                %Device address logged in column 5, or "Default" to fill it from the device catalogue
        Channel_5_Alias (1,1) string = "";                      %Optional label for column 5, used in its data column header in place of the device address. Blank for none.
        Channel_6_Name (1,1) string = "Default";                %Device address logged in column 6, or "Default" to fill it from the device catalogue
        Channel_6_Alias (1,1) string = "";                      %Optional label for column 6, used in its data column header in place of the device address. Blank for none.
        Channel_7_Name (1,1) string = "Default";                %Device address logged in column 7, or "Default" to fill it from the device catalogue
        Channel_7_Alias (1,1) string = "";                      %Optional label for column 7, used in its data column header in place of the device address. Blank for none.
        Channel_8_Name (1,1) string = "Default";                %Device address logged in column 8, or "Default" to fill it from the device catalogue
        Channel_8_Alias (1,1) string = "";                      %Optional label for column 8, used in its data column header in place of the device address. Blank for none.
        FlowAutoUsesManualAuto (1,1) logical = false;           %true for an instrument on Cryosys 1.0.11 or older, whose gas flow mode (LOOP:FAUT) is set as Manual/Auto instead of OFF/ON
    end

    %% Properties (Private)
    properties(Access = private)
        DeviceCatalogue string = strings(1, 0);                 %Addresses of the devices found on the instrument, read by GetDeviceCatalogue when connecting
        WarnedUnits string = strings(1, 0);                     %Units in replies that weren't recognised, already warned about (see UnitMultiplier)
        HeaterMaxPower = dictionary(strings(0, 1), zeros(0, 1));    %Maximum power (PMAX, W) of each heater read so far, by device address, so it is only read once per connection (see GetHeaterMaxPower)

        %Control loop settings in SimulationMode, so the Temperature Control tab can be tried without hardware
        SimulatedLoop = struct("HeaterAuto", true, "HeaterPercent", 0.14, "FlowAuto", false, "FlowPercent", 7, "SetPointSweep", false, "SetPoint_K", 1.5, "PIDAuto", true, "P", 100, "I", 0.1, "D", 0, "RampEnabled", false, "RampRate_KPerMin", 1, "RampTarget_K", 1.5, "RampFrom_K", 1.5, "RampStarted", NaT);
    end

    %% Constructor
    methods
        function this = MercuryITC()
            %Set the supported connection types and default connection settings.

            %Ethernet, RS-232 / USB (which appears as a serial port) and GPIB
            %(an optional daughter board); VISA can address any of them
            this.DefineSupportedConnectionTypes(["Debug", "Ethernet", "Serial", "GPIB", "VISA"]);

            this.ConnectionSettings.Port = 7020;    %Fixed on the Mercury iTC

            %SCPI commands over GPIB go to secondary address 1 (manual
            %9.2.1 - the primary address alone is for the legacy command
            %set). Commands end with LF
            this.ConnectionSettings.GPIB_SecondaryAddress = 1;
            this.ConnectionSettings.GPIB_Terminators = ["LF", "LF"];

            %USB is fixed at 115200 baud, 8 data bits, 1 stop bit and no
            %parity; for RS-232 these must match the instrument's RS232
            %settings page. Commands end with LF
            this.ConnectionSettings.SerialSettings.BaudRate = 115200;
            this.ConnectionSettings.SerialSettings.StopBits = 1;
            this.ConnectionSettings.SerialSettings.Terminator = "LF";

            %The Temperature Control tab: the loop settings of a temperature sensor, as on the front panel
            this.DefineInstrumentControl(Name = "Temperature Control", ClassName = "MercuryITCController", TabName = "Temperature Control", EnabledByDefault = true);
        end
    end

    %% Methods (Public)
    methods (Access = public)

        function AssignAuxToLoop(this, deviceAddress, auxUID)
            %Assign an auxiliary (gas flow) board to a temperature sensor's control loop.
            %Sets `LOOP:AUX`, so the loop can drive the gas flow valve
            %
            %Inputs:
            %   deviceAddress - the temperature sensor's address, e.g. "DEV:MB1.T1:TEMP"
            %   auxUID        - the auxiliary board's UID, e.g. "DB3.G1"

            arguments
                this;
                deviceAddress {mustBeTextScalar};
                auxUID {mustBeTextScalar};
            end

            if this.SimulationMode
                disp("Aux device " + string(auxUID) + " assigned to loop on " + string(deviceAddress));
                return;
            end

            this.SetLoopString(deviceAddress, "AUX", auxUID);
        end

        function AssignHeaterToLoop(this, deviceAddress, heaterUID)
            %Assign a heater to a temperature sensor's control loop.
            %Sets `LOOP:HTR`. A loop needs a heater before PID control can
            %drive the temperature
            %
            %Inputs:
            %   deviceAddress - the temperature sensor's address, e.g. "DEV:MB1.T1:TEMP"
            %   heaterUID     - the heater's UID, e.g. "MB0.H1"

            arguments
                this;
                deviceAddress {mustBeTextScalar};
                heaterUID {mustBeTextScalar};
            end

            if this.SimulationMode
                disp("Heater " + string(heaterUID) + " assigned to loop on " + string(deviceAddress));
                return;
            end

            this.SetLoopString(deviceAddress, "HTR", heaterUID);
        end

        function DisablePIDControl(this, deviceAddress)
            %Switch a temperature sensor's control loop to manual (PID control off).
            %Sets `LOOP:ENAB` to OFF
            %
            %Inputs:
            %   deviceAddress - the temperature sensor's address, e.g. "DEV:MB1.T1:TEMP"

            arguments
                this;
                deviceAddress {mustBeTextScalar};
            end

            if this.SimulationMode
                this.SimulatedLoop.HeaterAuto = false;
                disp("PID control disabled on " + string(deviceAddress));
                return;
            end

            this.SetLoopString(deviceAddress, "ENAB", "OFF");
        end

        function EnablePIDControl(this, deviceAddress)
            %Switch a temperature sensor's control loop to automatic (PID control on).
            %Sets `LOOP:ENAB` to ON
            %
            %Inputs:
            %   deviceAddress - the temperature sensor's address, e.g. "DEV:MB1.T1:TEMP"

            arguments
                this;
                deviceAddress {mustBeTextScalar};
            end

            if this.SimulationMode
                this.SimulatedLoop.HeaterAuto = true;
                disp("PID control enabled on " + string(deviceAddress));
                return;
            end

            this.SetLoopString(deviceAddress, "ENAB", "ON");
        end

        function [deviceAddresses, catalogString] = GetDeviceCatalogue(this)
            %Read the list of devices on the instrument, and fill unset channels from it.
            %Sends `READ:SYS:CAT`, whose reply lists each device as
            %`DEV:<UID>:<TYPE>` (manual section 10.3.7). Each Channel_n_Name
            %still at "Default" is set to the device address at the same
            %position in the list
            %
            %Outputs:
            %   deviceAddresses - device addresses, e.g. ["DEV:MB1.T1:TEMP", "DEV:MB0.H1:HTR"]
            %   catalogString   - the instrument's reply

            if this.SimulationMode
                catalogString = "STAT:SYS:CAT:DEV:DB7.T1:TEMP:DEV:DB6.T1:TEMP:DEV:MB1.T1:TEMP";
            else
                catalogString = this.ReadValue("SYS:CAT");
            end

            %Splitting on ":DEV:" leaves each device's <UID>:<TYPE>; the
            %first piece is the STAT:SYS:CAT prefix, which is discarded.
            %Any spaces are removed first - the manual's examples show some
            %(e.g. "DEV:MB1.T1 :TEMP"), and addresses never contain them
            catalogString = regexprep(string(catalogString), "\s", "");
            deviceSegments = strsplit(catalogString, ":DEV:");
            deviceSegments(1) = [];
            deviceAddresses = "DEV:" + string(deviceSegments);
            this.DeviceCatalogue = deviceAddresses;

            for channelIndex = 1:this.NumChannels
                propName = "Channel_" + string(channelIndex) + "_Name";
                if this.(propName) == "Default" && channelIndex <= numel(deviceAddresses)
                    this.(propName) = deviceAddresses(channelIndex);
                end
            end
        end

        function [Headers, Units] = GetHeaders(this)
            %Data column headers and units for the values returned by Measure.
            %One column per catalogued device, up to 8, named after its
            %Channel_n_Alias if that is set, otherwise its Channel_n_Name
            %(the device address). The units always come from the address
            %
            %Outputs:
            %   Headers - e.g. "MercuryITC - DEV:MB1.T1:TEMP", or "MercuryITC - Sample temperature" with an alias
            %   Units   - matching units, from the device type: "K", "%" or "mbar"

            if isempty(this.DeviceCatalogue)
                Palladium.Logging.Logger.Log("Warning", "Device Catalogue empty in Mercury ITC - no modules found or GetDeviceCatalogue not yet called");
            end

            addresses = this.GetChannelAddresses();
            labels = addresses;
            Units = strings(1, numel(addresses));
            for i = 1:numel(addresses)
                alias = strip(this.("Channel_" + string(i) + "_Alias"));
                if alias ~= ""
                    labels(i) = alias;
                end
                Units(i) = this.GuessUnitFromDeviceAddress(addresses(i));
            end
            Headers = this.Name + " - " + labels;
        end

        function power_percent = GetHeaterPowerPercent(this, deviceAddress)
            %Read a heater's power as a percentage of its maximum power, as on the front panel.
            %The power (`SIG:POWR`, in W) divided by the heater's maximum
            %power (`PMAX`, read once and kept until the next connection)
            %
            %Inputs:
            %   deviceAddress - the heater's address, e.g. "DEV:MB0.H1:HTR"
            %
            %Outputs:
            %   power_percent - the power in %, or NaN if PMAX isn't a positive number

            arguments
                this;
                deviceAddress {mustBeTextScalar};
            end

            if this.SimulationMode
                power_percent = this.GenerateSimulatedData(1, Baseline=10, Variance=0.1);
                return;
            end

            power_W = this.GetSignal(deviceAddress, "POWR");
            power_percent = 100 * power_W / this.GetHeaterMaxPower(deviceAddress);
        end

        function idnString = GetIDN(this)
            %Read the instrument's identity string (`*IDN?`).
            %
            %Outputs:
            %   idnString - e.g. "IDN:OXFORD INSTRUMENTS:MERCURY ITC:<serial>:<firmware>"

            if this.SimulationMode
                idnString = "SIMULATED MERCURY ITC";
                return;
            end

            idnString = this.ReadValue("*IDN?", "");
        end

        function status = GetLoopStatus(this, deviceAddress)
            %Read the settings of a temperature sensor's control loop, as on the front panel's Control Loop Configuration screen.
            %The Heat and Flow values are the manual setting (HSET, FSET) in
            %manual mode, and the loop's actual output in automatic mode
            %(the heater's power as % of its maximum, the gas valve's
            %opening); NaN if no heater or gas board is assigned or it cannot
            %be read
            %
            %Inputs:
            %   deviceAddress - the temperature sensor's address, e.g. "DEV:MB1.T1:TEMP"
            %
            %Outputs:
            %   status - struct with fields HeaterAuto, HeaterPercent, FlowAuto,
            %            FlowPercent, SetPointSweep (true if the set point
            %            follows the sweep table), SetPoint_K, PIDAuto (true if
            %            PID values come from the PID table), P, I and D,
            %            RampEnabled (true if ramp mode is on, so set point
            %            changes happen at RampRate_KPerMin; false and NaN if
            %            the instrument can't say, e.g. older firmware)

            arguments
                this;
                deviceAddress {mustBeTextScalar};
            end

            if this.SimulationMode
                %A simulated ramp moves the set point at its rate until it reaches its target
                if this.SimulatedLoop.RampEnabled
                    elapsed = minutes(datetime("now") - this.SimulatedLoop.RampStarted);
                    start = this.SimulatedLoop.RampFrom_K;
                    target = this.SimulatedLoop.RampTarget_K;
                    this.SimulatedLoop.SetPoint_K = start + sign(target - start) * min(abs(target - start), this.SimulatedLoop.RampRate_KPerMin * elapsed);
                end
                status = this.SimulatedLoop;
                return;
            end

            status.HeaterAuto = strcmpi(this.GetLoopString(deviceAddress, "ENAB"), "ON");
            status.FlowAuto = any(strcmpi(this.GetLoopString(deviceAddress, "FAUT"), ["ON", "AUTO"]));
            status.SetPointSweep = strcmpi(this.GetLoopString(deviceAddress, "SWMD"), "SWP");
            status.PIDAuto = strcmpi(this.GetLoopString(deviceAddress, "PIDT"), "ON");
            status.SetPoint_K = this.GetLoopValue(deviceAddress, "TSET");
            try
                status.RampEnabled = strcmpi(this.GetLoopString(deviceAddress, "RENA"), "ON");
                status.RampRate_KPerMin = this.GetLoopValue(deviceAddress, "RSET");
            catch
                status.RampEnabled = false;
                status.RampRate_KPerMin = NaN;
            end
            [status.P, status.I, status.D] = this.GetPIDValues(deviceAddress);

            if status.HeaterAuto
                status.HeaterPercent = this.LoopOutputPercent(deviceAddress, "HTR");
            else
                status.HeaterPercent = this.GetLoopValue(deviceAddress, "HSET");
            end

            if status.FlowAuto
                status.FlowPercent = this.LoopOutputPercent(deviceAddress, "AUX");
            else
                status.FlowPercent = this.GetLoopValue(deviceAddress, "FSET");
            end
        end

        function isEnabled = GetPIDControlEnabled(this, deviceAddress)
            %Read whether a temperature sensor's control loop is in automatic (PID) mode.
            %
            %Inputs:
            %   deviceAddress - the temperature sensor's address, e.g. "DEV:MB1.T1:TEMP"
            %
            %Outputs:
            %   isEnabled - true for automatic (PID control on), false for manual

            arguments
                this;
                deviceAddress {mustBeTextScalar};
            end

            if this.SimulationMode
                isEnabled = this.SimulatedLoop.HeaterAuto;
                return;
            end

            isEnabled = strcmpi(this.GetLoopString(deviceAddress, "ENAB"), "ON");
        end

        function [P, I, D] = GetPIDValues(this, deviceAddress)
            %Read the PID values of a temperature sensor's control loop.
            %
            %Inputs:
            %   deviceAddress - the temperature sensor's address, e.g. "DEV:MB1.T1:TEMP"
            %
            %Outputs:
            %   P - proportional band, in K
            %   I - integral action time, in minutes
            %   D - derivative action time, in minutes

            arguments
                this;
                deviceAddress {mustBeTextScalar};
            end

            if this.SimulationMode
                P = this.SimulatedLoop.P;
                I = this.SimulatedLoop.I;
                D = this.SimulatedLoop.D;
                return;
            end

            P = this.GetLoopValue(deviceAddress, "P");
            I = this.GetLoopValue(deviceAddress, "I");
            D = this.GetLoopValue(deviceAddress, "D");
        end

        function varargout = GetSensorInformation(this, deviceAddress, includeTemperature)
            %Read the voltage, current and resistance of a temperature sensor, and optionally its temperature.
            %
            %Inputs:
            %   deviceAddress      - the sensor's address, e.g. "DEV:MB1.T1:TEMP"
            %   includeTemperature - true to also read the temperature (default false)
            %
            %Outputs:
            %   varargout - voltage (V), current (A) and resistance (Ohms), then the
            %               temperature (K) if includeTemperature is true

            arguments
                this;
                deviceAddress {mustBeTextScalar};
                includeTemperature (1,1) logical = false;
            end

            v = this.GetSignal(deviceAddress, "VOLT");
            c = this.GetSignal(deviceAddress, "CURR");
            r = this.GetSignal(deviceAddress, "RES");

            if includeTemperature
                t = this.GetSignal(deviceAddress, "TEMP");
                varargout = {v, c, r, t};
            else
                varargout = {v, c, r};
            end
        end

        function value = GetSignal(this, deviceAddress, signalName)
            %Read one signal of a device, in base SI units.
            %Sends `READ:<deviceAddress>:SIG:<signalName>`, and removes the
            %SI prefix from the reply's units (e.g. mV becomes V)
            %
            %Inputs:
            %   deviceAddress - e.g. "DEV:MB1.T1:TEMP"
            %   signalName    - e.g. "TEMP", "VOLT", "CURR", "RES" or "POWR" (see the
            %                   signal tables in chapter 10 of the manual)
            %
            %Outputs:
            %   value - the reading

            arguments
                this;
                deviceAddress {mustBeTextScalar};
                signalName {mustBeTextScalar};
            end

            if this.SimulationMode
                value = this.GenerateSimulatedData(1, Baseline=273, Variance=0.1);
                return;
            end

            resultString = this.ReadValue(string(deviceAddress) + ":SIG:" + string(signalName));
            value = this.ParseSignalResponse(resultString);
        end

        function addresses = GetTemperatureSensorAddresses(this)
            %Addresses of the temperature sensors found in the device catalogue, e.g. ["DEV:MB1.T1:TEMP", "DEV:DB6.T1:TEMP"].
            %The catalogue is read when connecting. Empty before then
            %
            %Outputs:
            %   addresses - a row of addresses

            addresses = this.DeviceCatalogue(endsWith(this.DeviceCatalogue, ":TEMP"));
        end

        function setpoint_K = GetTemperatureSetpoint(this, deviceAddress)
            %Read the temperature setpoint of a temperature sensor's control loop.
            %
            %Inputs:
            %   deviceAddress - the temperature sensor's address, e.g. "DEV:MB1.T1:TEMP"
            %
            %Outputs:
            %   setpoint_K - the setpoint (`LOOP:TSET`), in K

            arguments
                this;
                deviceAddress {mustBeTextScalar};
            end

            if this.SimulationMode
                setpoint_K = this.SimulatedLoop.SetPoint_K;
                return;
            end

            setpoint_K = this.GetLoopValue(deviceAddress, "TSET");
        end

        function [dataRow] = Measure(this)
            %Read one signal from each channel's device, in the same order as GetHeaders.
            %The signal is chosen from the device type: TEMP for temperature
            %sensors, POWR for heaters (as a percentage of the heater's
            %PMAX, see GetHeaterPowerPercent), PERC for auxiliary boards and
            %PRES for pressure sensors. Other device types give NaN
            %
            %Outputs:
            %   dataRow - one reading per channel

            addresses = this.GetChannelAddresses();
            dataRow = nan(1, numel(addresses));

            for i = 1:numel(addresses)
                if this.SimulationMode
                    dataRow(i) = this.GenerateSimulatedData(1, Baseline=273, Variance=0.1);
                    continue;
                end

                signalName = this.GuessSignalNameFromDeviceAddress(addresses(i));
                if signalName == "POWR"
                    dataRow(i) = this.GetHeaterPowerPercent(addresses(i));
                elseif signalName ~= ""
                    dataRow(i) = this.GetSignal(addresses(i), signalName);
                end
            end
        end

        function resultString = ReadValue(this, command, readPrefix)
            %Send a READ command and return the instrument's reply.
            %
            %Inputs:
            %   command    - the noun to read, e.g. "SYS:CAT"
            %   readPrefix - prefix to send before it (default "READ:")
            %
            %Outputs:
            %   resultString - the reply, e.g. "STAT:SYS:CAT:DEV:MB1.T1:TEMP"

            arguments
                this;
                command {mustBeTextScalar};
                readPrefix {mustBeTextScalar} = "READ:";
            end

            if this.SimulationMode
                resultString = "null";
                return;
            end

            %Check the reply is for this command - not left over from an earlier one (see QueryEcho)
            stem = "";
            if string(readPrefix) == "READ:"
                stem = string(command);
            end
            resultString = string(this.QueryEcho(string(readPrefix) + string(command), stem));
        end

        function SetFlowAuto(this, deviceAddress, isAuto)
            %Switch a control loop's gas flow between automatic (the loop drives the valve) and manual (LOOP:FAUT).
            %Sent as ON/OFF, or AUTO/MANUAL if FlowAutoUsesManualAuto is set
            %
            %Inputs:
            %   deviceAddress - the temperature sensor's address, e.g. "DEV:MB1.T1:TEMP"
            %   isAuto        - true for automatic, false for manual

            arguments
                this;
                deviceAddress {mustBeTextScalar};
                isAuto (1,1) logical;
            end

            if this.SimulationMode
                this.SimulatedLoop.FlowAuto = isAuto;
                return;
            end

            if this.FlowAutoUsesManualAuto
                words = ["MANUAL", "AUTO"];
            else
                words = ["OFF", "ON"];
            end
            this.SetLoopString(deviceAddress, "FAUT", words(double(isAuto) + 1));
        end

        function SetFlowPercent(this, deviceAddress, flow_percent)
            %Set a control loop's manual gas flow, in % (LOOP:FSET), and check it was set.
            %Used while the flow is in manual mode. The check allows 1 %
            %either way: the instrument's reply to a gas flow setting was
            %seen (on hardware) to give 3 % for 4 % when the valve really
            %went to 4 %, so it is not exact
            %
            %Inputs:
            %   deviceAddress - the temperature sensor's address, e.g. "DEV:MB1.T1:TEMP"
            %   flow_percent  - the valve opening, 0 to 100

            arguments
                this;
                deviceAddress {mustBeTextScalar};
                flow_percent (1,1) double {mustBeInRange(flow_percent, 0, 100)};
            end

            if this.SimulationMode
                this.SimulatedLoop.FlowPercent = flow_percent;
                return;
            end

            achieved = this.SetLoopValue(deviceAddress, "FSET", flow_percent);
            assert(abs(achieved - flow_percent) <= 1, "MercuryITC:FlowNotSet", "%s", "Failed to set the gas flow on " + string(deviceAddress) + ". Requested " + num2str(flow_percent) + " %, achieved " + num2str(achieved) + " %.");
        end

        function SetHeaterPercent(this, deviceAddress, heater_percent)
            %Set a control loop's manual heater power, in % (LOOP:HSET), and check it was set.
            %Used while the loop is in manual mode (PID control off)
            %
            %Inputs:
            %   deviceAddress  - the temperature sensor's address, e.g. "DEV:MB1.T1:TEMP"
            %   heater_percent - the heater power, 0 to 100

            arguments
                this;
                deviceAddress {mustBeTextScalar};
                heater_percent (1,1) double {mustBeInRange(heater_percent, 0, 100)};
            end

            if this.SimulationMode
                this.SimulatedLoop.HeaterPercent = heater_percent;
                return;
            end

            achieved = this.SetLoopValue(deviceAddress, "HSET", heater_percent);
            assert(abs(achieved - heater_percent) <= 0.01, "MercuryITC:HeaterPercentNotSet", "%s", "Failed to set the heater power on " + string(deviceAddress) + ". Requested " + num2str(heater_percent) + " %, achieved " + num2str(achieved) + " %.");
        end

        function SetPIDAuto(this, deviceAddress, isAuto)
            %Switch where a control loop takes its PID values from: the PID table (automatic) or the P, I and D set on the loop (manual) (LOOP:PIDT).
            %
            %Inputs:
            %   deviceAddress - the temperature sensor's address, e.g. "DEV:MB1.T1:TEMP"
            %   isAuto        - true for the PID table, false for the loop's own values

            arguments
                this;
                deviceAddress {mustBeTextScalar};
                isAuto (1,1) logical;
            end

            if this.SimulationMode
                this.SimulatedLoop.PIDAuto = isAuto;
                return;
            end

            words = ["OFF", "ON"];
            this.SetLoopString(deviceAddress, "PIDT", words(double(isAuto) + 1));
        end

        function SetPIDValue(this, deviceAddress, term, value)
            %Set one of a control loop's PID values (LOOP:P, LOOP:I or LOOP:D).
            %
            %Inputs:
            %   deviceAddress - the temperature sensor's address, e.g. "DEV:MB1.T1:TEMP"
            %   term          - "P", "I" or "D"
            %   value         - proportional band in K (P), integral or derivative action time in minutes (I, D)

            arguments
                this;
                deviceAddress {mustBeTextScalar};
                term (1,1) string {mustBeMember(term, ["P", "I", "D"])};
                value (1,1) double {mustBeNonnegative};
            end

            if this.SimulationMode
                this.SimulatedLoop.(term) = value;
                return;
            end

            this.SetLoopValue(deviceAddress, term, value);
        end

        function SetPIDValues(this, deviceAddress, P, I, D)
            %Set the PID values of a temperature sensor's control loop.
            %
            %Inputs:
            %   deviceAddress - the temperature sensor's address, e.g. "DEV:MB1.T1:TEMP"
            %   P             - proportional band, in K
            %   I             - integral action time, in minutes
            %   D             - derivative action time, in minutes

            arguments
                this;
                deviceAddress {mustBeTextScalar};
                P (1,1) double;
                I (1,1) double;
                D (1,1) double;
            end

            if this.SimulationMode
                this.SimulatedLoop.P = P;
                this.SimulatedLoop.I = I;
                this.SimulatedLoop.D = D;
                disp("PID values on " + string(deviceAddress) + " set to P=" + num2str(P) + ", I=" + num2str(I) + ", D=" + num2str(D));
                return;
            end

            this.SetLoopValue(deviceAddress, "P", P);
            this.SetLoopValue(deviceAddress, "I", I);
            this.SetLoopValue(deviceAddress, "D", D);
        end

        function SetRampEnabled(this, deviceAddress, isEnabled)
            %Turn a control loop's ramp mode on or off (LOOP:RENA ON or OFF).
            %In ramp mode a change of the set point happens at the ramp
            %rate (LOOP:RSET), starting from the current set point, instead
            %of at once. Needs firmware 1.4.40 or later
            %
            %Inputs:
            %   deviceAddress - the temperature sensor's address, e.g. "DEV:MB1.T1:TEMP"
            %   isEnabled     - true for ramp mode, false for the set point to change at once

            arguments
                this;
                deviceAddress {mustBeTextScalar};
                isEnabled (1,1) logical;
            end

            if this.SimulationMode
                this.SimulatedLoop.RampEnabled = isEnabled;
                return;
            end

            words = ["OFF", "ON"];
            this.SetLoopString(deviceAddress, "RENA", words(double(isEnabled) + 1));
        end

        function SetSetpointSweep(this, deviceAddress, useSweep)
            %Switch a control loop's set point between a fixed value and the sweep table (LOOP:SWMD FIX or SWP).
            %
            %Inputs:
            %   deviceAddress - the temperature sensor's address, e.g. "DEV:MB1.T1:TEMP"
            %   useSweep      - true to follow the sweep table, false for the fixed set point

            arguments
                this;
                deviceAddress {mustBeTextScalar};
                useSweep (1,1) logical;
            end

            if this.SimulationMode
                this.SimulatedLoop.SetPointSweep = useSweep;
                return;
            end

            words = ["FIX", "SWP"];
            this.SetLoopString(deviceAddress, "SWMD", words(double(useSweep) + 1));
        end

        function SetTemperatureSetpoint(this, deviceAddress, setpoint_K)
            %Set the temperature setpoint of a temperature sensor's control loop.
            %The loop needs a heater assigned (AssignHeaterToLoop) and PID
            %control on (EnablePIDControl) to drive the temperature
            %
            %Inputs:
            %   deviceAddress - the temperature sensor's address, e.g. "DEV:MB1.T1:TEMP"
            %   setpoint_K    - the setpoint, in K

            arguments
                this;
                deviceAddress {mustBeTextScalar};
                setpoint_K (1,1) double;
            end

            if this.SimulationMode
                this.SimulatedLoop.SetPoint_K = setpoint_K;
                disp("Temperature setpoint on " + string(deviceAddress) + " set to " + num2str(setpoint_K) + " K");
                return;
            end

            %The reply gives the value set, which the instrument may have
            %rounded - so it must match to within 1 mK, not exactly
            achievedSetPt = this.SetLoopValue(deviceAddress, "TSET", setpoint_K);
            assert(abs(achievedSetPt - setpoint_K) <= 1e-3, "MercuryITC:SetpointNotSet", "%s", "Failed to set temperature setpoint on " + string(deviceAddress) + ". Requested " + num2str(setpoint_K) + " K, achieved " + num2str(achievedSetPt) + " K.");
        end

        function resultString = SetValue(this, command)
            %Send a SET command and return the instrument's reply.
            %
            %Inputs:
            %   command - the noun and value to set, e.g. "DEV:MB1.T1:TEMP:LOOP:TSET:4.2"
            %
            %Outputs:
            %   resultString - the reply, which echoes the value set and ends in
            %                  VALID if it was accepted

            arguments
                this;
                command {mustBeTextScalar};
            end

            if this.SimulationMode
                resultString = "null";
                return;
            end

            stem = regexprep(string(command), ":[^:]*$", "");  %The noun, without the value
            resultString = char(this.QueryEcho("SET:" + string(command), stem));
        end

        function info = StartTemperatureRamp(this, deviceAddress, target_K, time_min)
            %Ramp a temperature sensor's set point to a target in a given time, then hold it there.
            %Switches the set point to Fixed, works out the ramp rate from
            %the distance between the current set point and the target
            %(`LOOP:RSET`, K/min), turns ramp mode on (`LOOP:RENA`) and sets
            %the target (`LOOP:TSET`) - the ramp starts as soon as that is
            %set, from the current set point. The instrument holds the
            %target when it gets there; ramp mode stays on until
            %StopTemperatureRamp or SetRampEnabled(false). The loop needs
            %a heater and PID control on to follow the set point
            %
            %Inputs:
            %   deviceAddress - the temperature sensor's address, e.g. "DEV:MB1.T1:TEMP"
            %   target_K      - the temperature to ramp to, in K
            %   time_min      - the time to take, in minutes (more than 0)
            %
            %Outputs:
            %   info - struct with fields StartSetpoint_K (the set point the ramp starts from),
            %          Rate_KPerMin (the rate the instrument confirmed) and Duration_min
            %          (the time that rate takes)

            arguments
                this;
                deviceAddress {mustBeTextScalar};
                target_K (1,1) double {mustBeFinite};
                time_min (1,1) double {mustBeFinite, mustBePositive};
            end

            this.SetSetpointSweep(deviceAddress, false);
            if this.SimulationMode
                start_K = this.SimulatedLoop.SetPoint_K;
            else
                start_K = this.GetLoopValue(deviceAddress, "TSET");
            end

            distance = abs(target_K - start_K);
            assert(distance > 1e-3, "MercuryITC:NothingToRamp", "%s", "The set point is already " + num2str(start_K) + " K - there is nothing to ramp to " + num2str(target_K) + " K.");
            rate = distance / time_min;

            if this.SimulationMode
                this.SimulatedLoop.RampRate_KPerMin = rate;
                this.SimulatedLoop.RampFrom_K = start_K;
                this.SimulatedLoop.RampTarget_K = target_K;
                this.SimulatedLoop.RampStarted = datetime("now");
                this.SimulatedLoop.RampEnabled = true;
                confirmedRate = rate;
            else
                %As the manual's steps: the rate, then ramp mode, then the target
                confirmedRate = this.SetLoopValue(deviceAddress, "RSET", rate);
                this.SetRampEnabled(deviceAddress, true);
                this.SetTemperatureSetpoint(deviceAddress, target_K);
            end

            info = struct("StartSetpoint_K", start_K, "Rate_KPerMin", confirmedRate, "Duration_min", distance / confirmedRate);
        end

        function StopTemperatureRamp(this, deviceAddress)
            %Stop a ramp, holding the set point where it has got to, and turn ramp mode off.
            %Reads the set point, turns ramp mode off and sets the set
            %point to what was read. Also fine when the ramp has finished
            %
            %Inputs:
            %   deviceAddress - the temperature sensor's address, e.g. "DEV:MB1.T1:TEMP"

            arguments
                this;
                deviceAddress {mustBeTextScalar};
            end

            if this.SimulationMode
                status = this.GetLoopStatus(deviceAddress);
                this.SimulatedLoop.RampEnabled = false;
                this.SimulatedLoop.SetPoint_K = status.SetPoint_K;
                return;
            end

            current_K = this.GetLoopValue(deviceAddress, "TSET");
            this.SetRampEnabled(deviceAddress, false);
            this.SetTemperatureSetpoint(deviceAddress, current_K);
        end

    end

    %% Methods (Protected)
    methods(Access = protected)

        function OpenConnection(this)
            %Open the connection and read the instrument's device catalogue.
            %Fills any Channel_n_Name left at "Default" (see GetDeviceCatalogue)

            OpenConnection@Palladium.Core.Instrument(this);
            this.HeaterMaxPower = dictionary(strings(0, 1), zeros(0, 1));
            this.DeviceCatalogue = this.GetDeviceCatalogue();
        end

    end

    %% Methods (Private)
    methods (Access = private)

        function addresses = GetChannelAddresses(this)
            %Device addresses of the logged channels: one per catalogued device, up to 8.
            %
            %Outputs:
            %   addresses - the Channel_n_Name values, as a string array

            numLogged = min(numel(this.DeviceCatalogue), this.NumChannels);
            addresses = strings(1, numLogged);
            for i = 1:numLogged
                addresses(i) = this.("Channel_" + string(i) + "_Name");
            end
        end

        function maxPower_W = GetHeaterMaxPower(this, deviceAddress)
            %Read a heater's maximum power (`PMAX`), in W, the first time it is needed and keep it.
            %A value that isn't a positive number gives NaN, with a warning
            %logged once, so the heater's percentage is then NaN
            %
            %Inputs:
            %   deviceAddress - the heater's address, e.g. "DEV:MB0.H1:HTR"
            %
            %Outputs:
            %   maxPower_W - PMAX, in W

            deviceAddress = string(deviceAddress);

            if isKey(this.HeaterMaxPower, deviceAddress)
                maxPower_W = this.HeaterMaxPower(deviceAddress);
                return;
            end

            maxPower_W = this.ParseSignalResponse(this.ReadValue(deviceAddress + ":PMAX"));
            if ~(maxPower_W > 0)
                Palladium.Logging.Logger.Log("Warning", this.Name + ": maximum power (PMAX) of " + deviceAddress + " is " + string(maxPower_W) + " - its power can't be given as a percentage, so is recorded as NaN");
                maxPower_W = NaN;
            end
            this.HeaterMaxPower(deviceAddress) = maxPower_W;
        end

        function strVal = GetLoopString(this, deviceAddress, loopCommand)
            %Read a text setting of a temperature control loop, e.g. ENAB, HTR or AUX.
            %
            %Inputs:
            %   deviceAddress - the temperature sensor's address, e.g. "DEV:MB1.T1:TEMP"
            %   loopCommand   - the LOOP setting to read, e.g. "ENAB"
            %
            %Outputs:
            %   strVal - the setting, e.g. "ON"

            arguments
                this;
                deviceAddress {mustBeTextScalar};
                loopCommand {mustBeTextScalar};
            end

            if this.SimulationMode
                strVal = "";
                return;
            end

            resultString = this.ReadValue(string(deviceAddress) + ":LOOP:" + string(loopCommand));
            strVal = this.ParseStringResponse(resultString);
        end

        function value = GetLoopValue(this, deviceAddress, loopCommand)
            %Read a numeric setting of a temperature control loop, e.g. TSET, P, I or D.
            %
            %Inputs:
            %   deviceAddress - the temperature sensor's address, e.g. "DEV:MB1.T1:TEMP"
            %   loopCommand   - the LOOP setting to read, e.g. "TSET"
            %
            %Outputs:
            %   value - the setting

            arguments
                this;
                deviceAddress {mustBeTextScalar};
                loopCommand {mustBeTextScalar};
            end

            if this.SimulationMode
                value = 0;
                return;
            end

            resultString = this.ReadValue(string(deviceAddress) + ":LOOP:" + string(loopCommand));
            value = this.ParseSignalResponse(resultString);
        end

        function signalName = GuessSignalNameFromDeviceAddress(~, deviceAddress)
            %Signal to read in Measure for a device, from its type, e.g. "TEMP" for "DEV:DB7.T1:TEMP".
            %Signal names are from the manual's signal tables (sections
            %10.3.11 TEMP, 10.3.15 HTR, 10.3.17 AUX and 10.3.18 PRES)
            %
            %Inputs:
            %   deviceAddress - a device address from the catalogue
            %
            %Outputs:
            %   signalName - "TEMP", "POWR", "PERC" or "PRES", or "" for other
            %                device types (e.g. LVL or PSU), which Measure
            %                records as NaN

            addr = upper(string(deviceAddress));

            if contains(addr, "TEMP")
                signalName = "TEMP";
            elseif contains(addr, "HTR")
                signalName = "POWR";
            elseif contains(addr, "AUX")
                signalName = "PERC";
            elseif contains(addr, "PRES")
                signalName = "PRES";
            else
                signalName = "";
            end
        end

        function unit = GuessUnitFromDeviceAddress(~, deviceAddress)
            %Units of the signal read in Measure for a device, from its type, e.g. "K" for "DEV:DB7.T1:TEMP".
            %
            %Inputs:
            %   deviceAddress - a device address from the catalogue
            %
            %Outputs:
            %   unit - "K", "%" (heaters and auxiliary boards) or "mbar", or "??" for other device types

            addr = upper(string(deviceAddress));

            if contains(addr, "TEMP")
                unit = "K";
            elseif contains(addr, "HTR")
                unit = "%";
            elseif contains(addr, "AUX")
                unit = "%";
            elseif contains(addr, "PRES")
                unit = "mbar";
            else
                unit = "??";
            end
        end

        function percent = LoopOutputPercent(this, deviceAddress, kind)
            %The output of the heater (kind "HTR") or gas board (kind "AUX") assigned to a loop, in %, or NaN if none is assigned or it cannot be read.
            try
                uid = this.GetLoopString(deviceAddress, kind);
                if uid == "" || upper(uid) == "NONE"
                    percent = NaN;
                elseif kind == "HTR"
                    percent = this.GetHeaterPowerPercent("DEV:" + uid + ":HTR");
                else
                    percent = this.GetSignal("DEV:" + uid + ":AUX", "PERC");
                end
            catch
                percent = NaN;
            end
        end

        function value = ParseSignalResponse(this, responseString)
            %Read the number from a STAT reply, in base SI units (pressure in mbar).
            %Handles a plain number (e.g. "...:TSET:4.321:VALID"), a number and
            %units as separate tokens (e.g. "...:SIG:VOLT:12.345:mV:VALID"), and
            %a number joined to its units (e.g. "...:SIG:TEMP:4.2310K"). The
            %units are scaled by UnitMultiplier
            %
            %Inputs:
            %   responseString - the instrument's reply
            %
            %Outputs:
            %   value - the number

            tokens = string(this.StripAndCheckStatusToken(strsplit(char(responseString), ":"), responseString));
            lastToken = tokens(end);

            %Plain number
            value = str2double(lastToken);
            if ~isnan(value)
                return;
            end

            %Number and units as separate tokens
            if numel(tokens) >= 2 && ~isnan(str2double(tokens(end-1)))
                value = str2double(tokens(end-1)) * this.UnitMultiplier(lastToken);
                return;
            end

            %Number joined to its units
            parts = regexp(lastToken, "^([-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?)(.+)$", "tokens", "once");
            if isempty(parts)
                error("MercuryITC:ValueParseFailed", "%s", "Could not read a number from the reply: " + string(responseString));
            end
            value = str2double(parts(1)) * this.UnitMultiplier(parts(2));
        end

        function strVal = ParseStringResponse(this, responseString)
            %Read the text value, e.g. ON or OFF, from the end of a STAT reply.
            %
            %Inputs:
            %   responseString - the instrument's reply
            %
            %Outputs:
            %   strVal - the value

            tokens = this.StripAndCheckStatusToken(strsplit(char(responseString), ":"), responseString);
            strVal = string(tokens{end});
        end

        function confirmedStr = SetLoopString(this, deviceAddress, loopCommand, valueStr)
            %Set a text setting of a temperature control loop, e.g. ENAB, HTR or AUX.
            %
            %Inputs:
            %   deviceAddress - the temperature sensor's address, e.g. "DEV:MB1.T1:TEMP"
            %   loopCommand   - the LOOP setting, e.g. "ENAB"
            %   valueStr      - the value to set, e.g. "ON"
            %
            %Outputs:
            %   confirmedStr - the value echoed in the instrument's VALID reply

            arguments
                this;
                deviceAddress {mustBeTextScalar};
                loopCommand {mustBeTextScalar};
                valueStr {mustBeTextScalar};
            end

            if this.SimulationMode
                confirmedStr = string(valueStr);
                return;
            end

            commandStr = string(deviceAddress) + ":LOOP:" + string(loopCommand) + ":" + string(valueStr);
            responseString = this.SetValue(commandStr);
            confirmedStr = this.ParseStringResponse(responseString);
        end

        function confirmedValue = SetLoopValue(this, deviceAddress, loopCommand, value)
            %Set a numeric setting of a temperature control loop, e.g. TSET, P, I or D.
            %
            %Inputs:
            %   deviceAddress - the temperature sensor's address, e.g. "DEV:MB1.T1:TEMP"
            %   loopCommand   - the LOOP setting, e.g. "TSET"
            %   value         - the value to set
            %
            %Outputs:
            %   confirmedValue - the value echoed in the instrument's VALID reply

            arguments
                this;
                deviceAddress {mustBeTextScalar};
                loopCommand {mustBeTextScalar};
                value (1,1) double;
            end

            if this.SimulationMode
                confirmedValue = value;
                return;
            end

            commandStr = string(deviceAddress) + ":LOOP:" + string(loopCommand) + ":" + Palladium.Core.Instrument.NumberToCommandString(value);
            responseString = this.SetValue(commandStr);
            confirmedValue = this.ParseSignalResponse(responseString);
        end

        function tokens = StripAndCheckStatusToken(~, tokens, originalResponse)
            %Remove a trailing VALID from a split reply, or raise an error for an invalid-command reply.
            %The invalid replies are INVALID, NOT_FOUND, N/A and DENIED (manual
            %section 10.4, Table 39)
            %
            %Inputs:
            %   tokens           - the reply, split at its colons
            %   originalResponse - the whole reply, for error messages
            %
            %Outputs:
            %   tokens - the tokens without VALID

            if isempty(tokens)
                return;
            end

            lastToken = string(tokens{end});

            switch(upper(lastToken))
                case "VALID"
                    tokens(end) = [];
                case "INVALID"
                    error("MercuryITC:InvalidCommand", "%s", "MercuryiTC could not interpret command (INVALID): " + string(originalResponse));
                case "NOT_FOUND"
                    error("MercuryITC:DeviceUIDNotFound", "%s", "MercuryiTC device UID not found (NOT_FOUND): " + string(originalResponse));
                case "N/A"
                    error("MercuryITC:FunctionNotApplicable", "%s", "MercuryiTC - function does not apply to this device (N/A): " + string(originalResponse));
                case "DENIED"
                    error("MercuryITC:PermissionDenied", "%s", "MercuryiTC denied permission to change this parameter (DENIED): " + string(originalResponse));
            end
        end

        function mult = UnitMultiplier(this, unit)
            %Multiplier to base units for a reply's units, e.g. 1e-3 for "mV" and 1 for "K".
            %Replies give a value followed by its scale: n, u, m, none, k or
            %M before the unit (manual 10.3.5). Units that aren't SI -
            %"mB" (mbar) for pressure - are matched whole first, so the "m"
            %isn't taken as milli - and so are the ramp rate's "K/m". Units not recognised are left unscaled,
            %with a warning logged once for each
            %
            %Inputs:
            %   unit - the units text, e.g. "mV", "kOhm" or "mB"
            %
            %Outputs:
            %   mult - the multiplier

            baseUnits = ["K", "V", "A", "W", "%", "Ohm", "O", string(char(937)), string(char(8486)), "mB", "K/m", "K/min"];   %char(937) and char(8486) are the two Unicode ohm signs. "K/m" is a ramp rate in K per minute (LOOP:RSET) - the "m" is minutes there, not milli
            prefixes = dictionary(["n", "u", string(char(181)), "m", "k", "M"], [1e-9, 1e-6, 1e-6, 1e-3, 1e3, 1e6]);   %char(181) is the micro sign

            unit = strip(string(unit));
            if any(unit == baseUnits)
                mult = 1;
            elseif strlength(unit) >= 2 && isKey(prefixes, extractBefore(unit, 2)) && any(extractAfter(unit, 1) == baseUnits)
                mult = prefixes(extractBefore(unit, 2));
            else
                mult = 1;
                if ~any(unit == this.WarnedUnits)
                    this.WarnedUnits(end+1) = unit;
                    Palladium.Logging.Logger.Log("Warning", this.Name + ": units '" + unit + "' in a reply are not recognised - the value is recorded unscaled");
                end
            end
        end

    end
end
