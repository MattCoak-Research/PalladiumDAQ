# Writing an instrument driver

Each kind of instrument Palladium DAQ can read is a MATLAB class - an *instrument driver* - that inherits from [`Palladium.Core.Instrument`](reference/Palladium.Core.Instrument.md). The base class does the common work: connecting over GPIB, serial, Ethernet, USB or VISA, sending commands, simulating the instrument, and showing settings in the GUI. A driver adds what is specific to its instrument: which readings it takes, and the commands to take them.

The [Keithley2000](reference/Palladium.Instruments.Keithley2000.md) (a multimeter) and [Lakeshore331](reference/Palladium.Instruments.Lakeshore331.md) (a temperature controller, with a heater control) drivers are good, fully commented examples to read alongside this page.

## Where drivers go

Put your own drivers in the `+Palladium\+Instruments` folder of your [user files folder](installation.md). Palladium DAQ finds them when it starts, and lists them in the Instruments list with the built-in drivers. A driver's class name must not be the same as a built-in driver's.

A copy of `TemplateInstrumentClass.m` is put in that folder to start from: copy it, and rename the file and the class (they must match) to your instrument's name, such as `Agilent34401A`.

## The parts of a driver

A driver must:

* Set three properties: `FullName`, a descriptive name shown in the GUI; `Name`, a short name, used to name the instrument and its data columns; and `Connection_Type`, the default connection
* Implement two methods: `GetHeaders`, which returns the names and units of its data columns, and `Measure`, which returns one reading for each of them

```matlab
classdef Agilent34401A < Palladium.Core.Instrument
    %Agilent34401A - Instrument driver for the Agilent 34401A digital multimeter.

    %% Properties (Public)
    properties(Access = public)
        FullName = "Agilent 34401A DMM";                        %Full name, displayed in the GUI
    end

    %% Properties (Public, Set Observable)
    properties(Access = public, SetObservable)
        Name = "A34401";                                        %Instrument name, used as the prefix of its data column headers
        Connection_Type = Palladium.Enums.ConnectionType.GPIB;  %Type of connection to use to communicate with the instrument
    end

    %% Constructor
    methods
        function this = Agilent34401A()
            %Set the supported connection types and default connection settings

            this.DefineSupportedConnectionTypes(["Debug", "GPIB", "Serial"]);
            this.GPIB_Address = 22;
        end
    end

    %% Methods (Public)
    methods (Access = public)
        function [Headers, Units] = GetHeaders(this)
            %Data column header and units for the reading returned by Measure

            Headers = this.Name + " - Voltage_V";
            Units = "V";
        end

        function dataRow = Measure(this)
            %Take and return one DC voltage reading, in V

            if this.SimulationMode
                dataRow = this.GenerateSimulatedData(1, Baseline=1.5, Variance=0.01);
                return;
            end
            dataRow = this.QueryDouble("MEAS:VOLT:DC?");
        end
    end
end 
```

`Measure` must return exactly as many values as `GetHeaders` returns headers, in the same order. It is called once per measurement tick, so it should be quick.

Follow the [Code and comment conventions](developers/code-conventions.md) for the layout of the class and its comments - the [API reference](reference/index.md) is generated from them.

### The constructor

The constructor sets the driver's defaults. It must work with no arguments and with no hardware connected: connecting happens later, when measurements start. In it:

* `DefineSupportedConnectionTypes` lists the connections the instrument supports, from `Debug`, `GPIB`, `Ethernet`, `Serial`, `USB` and `VISA` (always include `Debug`)
* Set default addresses, such as `GPIB_Address` (and `GPIB_BoardIndex`, the GPIB interface board, default 0 - both are GUI settings), and connection settings in `this.ConnectionSettings`:

| Setting | Default | Used for |
| --- | --- | --- |
| `GPIB_SecondaryAddress` | `[]` (none) | GPIB secondary address, for the few instruments that need one (e.g. 1 for the Mercury iTC) |
| `GPIB_Terminators` | `["CR/LF", "CR/LF"]` | GPIB read and write terminators |
| `GPIB_Timeout` | 10 | GPIB timeout, in seconds |
| `Port` | 5025 | Ethernet (TCP/IP) port |
| `SerialSettings` | 9600 baud, 8 data bits, no parity, 2 stop bits, `LF` terminator | Serial. Set it as a whole struct, with fields `BaudRate`, `DataBits`, `Parity`, `StopBits` and `Terminator` |

* Set defaults for categorical settings (see below)
* Offer Instrument Controls with `DefineInstrumentControl` (see below)

### Talking to the instrument

Use the base class's methods to send commands; they are simulated automatically in Debug mode:

| Method | What it does |
| --- | --- |
| `this.WriteCommand(cmd)` | Sends a command |
| `this.QueryDouble(cmd)` | Sends a query and returns the reply as a number |
| `this.QueryString(cmd)` | Sends a query and returns the reply as text |
| `this.ReadString()` | Reads a reply |

### Simulation

With `Connection_Type` set to `Debug`, the driver runs in simulation mode (`this.SimulationMode` is `true`), so it can be developed and tested without the hardware. The query methods return made-up values, but `Measure` should return realistic ones: check `this.SimulationMode` and return simulated data, as above. `GenerateSimulatedData(numRows, numCols, Baseline=..., Variance=...)` gives random values scattered around a baseline. To simulate an instrument's state, store values in `this.SimulatedData` when they are set, and read them back with `this.RetrieveSimulatedDataValue(name, defaultValue)`.

### Settings in the GUI

Public properties in a `SetObservable` properties block appear in the Instrument Settings panel, where they can be changed, and are saved in [Presets](presets-and-config.md). Use them for settings a user should choose, such as a channel name.

For a setting with a fixed list of options, use a *categorical*: add a one-line converter in a `Categoricals` methods block, and set a default in the constructor. The GUI then shows a drop-down:

```matlab
%% Categoricals
methods
    function catOut = RangeType(this, inputStr); catOut = this.ConvertToCategorical(inputStr, ["Auto", "1 V", "10 V"]); end
end
% ...and in the constructor:
this.Range = this.RangeType("Auto"); 
```

To hide settings that don't apply to your instrument, override `GetPropertiesToIgnore` (a protected method) to return their names. The address settings that don't match the chosen connection type are hidden automatically.

### Recording the setup

Override `CollectMetaData` to record settings that don't change during a run - ranges, integration times, modes - in the [data file's header](data-files.md). It returns a struct; each field becomes a `Setting = value` pair.

### Connecting and closing

Palladium connects and disconnects instruments with `Connect` and `Disconnect`, which you can also call from a script. They keep `IsConnected` up to date, and a driver can't override them. To customise connecting, override the protected methods instead, in a `methods (Access = protected)` block - MATLAB won't load the driver if they are public:

* **`OpenConnection`** opens the connection. To set the instrument up when measurements start - for example to read back its configuration - override it, call `OpenConnection@Palladium.Core.Instrument(this)` first, and then send your commands (skipping them in simulation mode). A driver that talks to its instrument through a vendor's library can open that connection here instead.
* **`CloseConnection`** closes it. Override it to put the instrument back in its normal state, then call `CloseConnection@Palladium.Core.Instrument(this)`.
* **`OnConnected`** is called once the connection is open, for anything else to do then.

The Keithley2000 driver overrides `OpenConnection` and `CloseConnection`.

## Instrument Controls

Instrument Controls add a tab with extra logic and controls for an instrument, such as a sweep. Offer one in the constructor:

```matlab
this.DefineInstrumentControl(Name = "Sweep Control", ClassName = "SweepController_Stepped", TabName = "Sweep Control", EnabledByDefault = false); 
```

`EnabledByDefault = true` turns the control on as soon as the instrument is added. The control appears as an On/Off option under Add Instrument Controls:

![Instrument Settings, offering a Sweep Control](images/gui/instrument-settings.png)
 Each control needs the driver to implement some methods:

| Control (`ClassName`) | What it does | Methods the driver must implement |
| --- | --- | --- |
| `SweepController_Stepped` | Steps an output (such as a source voltage) through a range, waiting to settle at each step | `SetNewSweepStepValue(value)`, `GetSweepUnitsString()` |
| `SweepController_Ramp` | Ramps an output (such as a magnet's field) to each target, and waits until it gets there | `SetRampingToTarget(target, rate, settings)`, `AbortRamp()`, `CheckRampStatus(...)`, `GetSweepUnitsString()` |
| `ScanController` | Runs a slow measurement, such as a network analyser scan, over many ticks and saves each scan to its own file | `RunScan()`, `CheckScanComplete()`, `GetCompletedScanData()`, `GetScanHeaders()` |
| `LakeshoreHeaterControl` | Setpoint, ramp, PID and heater panel for Lake Shore temperature controllers | `CollectHeaterControlSettings()`, and `ApplySettings` (below) |
| `MercuryITCController` | Control Loop Configuration panel for the Mercury iTC: sensor, heater, gas flow, set point and PID, each with an Auto/Manual toggle, as on the front panel, and a Quick Sweep section that ramps the set point to a target in a given time (the instrument's ramp mode) | `GetTemperatureSensorAddresses()`, `GetLoopStatus(sensor)`, `EnablePIDControl(sensor)`, `DisablePIDControl(sensor)`, `SetHeaterPercent`, `SetFlowAuto`, `SetFlowPercent`, `SetSetpointSweep`, `SetTemperatureSetpoint`, `SetPIDAuto`, `SetPIDValue`, `SetRampEnabled`, `StartTemperatureRamp` and `StopTemperatureRamp` (each taking the sensor address first) |
| `MagnetController` | Control panel for magnet power supplies | `SetState_Hold()`, `SetState_RampToZero()`, `SetState_RampToSetPoint()`, `SetRampRate_TeslaMin(rate)`, `SetTargetField(field)`, `GatherStatusStructForControlPanel()`. Optional, for a magnet with a persistent switch: a `HasPersistentSwitch` property and `SetSwitchHeater(turnOn)`, which add a Heater ON/OFF toggle and a Magnet Field row (the status struct then gives `SwitchHeaterOn` and `MagnetField_T`); a `FieldLimits_T` property sets the setpoint box's range; a `QuenchAlarmMask` property adds the Clamped / Rate Limit / Quench indicators (status struct fields `Clamped`, `RateLimited`, `Quench`) |

See the drivers that use each control for examples - Keithley2410 for the stepped sweep, MercuryIPS for ramps and the magnet controller, HP_8722ES_NetworkAnalyser for scans, and Lakeshore331 for the heater control.

The VNA Control can offer more than the sweep settings. An instrument with a `GetExtraScanControls()` method returns a struct array describing extra controls (`Name`, `Label`, `Tooltip`, `Type` of `dropdown`, `number` or `checkbox`, `Items`, `Limits` for a number, `Value`); the control adds each above the sweep settings, passes its value to `RunScan` in the scan details under its `Name`, shows the field of that name from `GetScanSettings`, and passes the selection to `GetScanSettings(selection)` when the user changes one, so the panel shows that choice's settings (an error from `GetScanSettings` is shown as a warning and the control goes back). Give a control `RefreshOnChange` false if changing it shouldn't look at the instrument - its value is just sent on the next Run. The HP 8722ES uses this for its Channel drop-down, and the PicoVNA for its Power and Bandwidth. An instrument with a `NumPointsChoices` property (the numbers of points it takes) has the Number of points field snap to the nearest, one with a `SweepTypes` property (default `Linear` and `Log`) has the Sweep type drop-down offer only those, and one with a `CanSetSweepTime` property that is false has the Sweep time greyed out (the PicoVNA has both limits, as its library only sweeps linearly and sets the time from the points and bandwidth). The panel takes on the instrument's settings the first time measurements start - and again at the next start after the instrument's `CalibrationFile` changes - but not at later starts, so what the user has entered stays. An instrument with an `AbortScan()` method is told when a scan is aborted (the PicoVNA stops its library, which can't stop a sweep itself), and one with `CalibrationWarning(scanDetails)` returns a message, or "", that the VNA Control shows as a warning when a scan starts (the PicoVNA warns about a sweep outside its calibration's span). A scan's plot is labelled from `GetScanHeaders` - its units and a legend for several series. and one with a `RecallRegister(register)` method gets a Load row that runs a scan with `scanDetails.LoadRegister` set, for `RunScan` to read a saved trace instead of sweeping.

An instrument that is also used from scripts, as the three network analysers (PNA-L, HP 8722ES and PicoVNA) are, can keep the measurement's settings as named arguments of a `RunMeasurement` method (e.g. `data = vna.RunMeasurement(MeasMode = "S21", NumPoints = 401, Wait = true)`; the HP 8722ES adds a `Channel`), with `RunScan(scanDetails)` a thin wrapper that passes the scan details' fields on. Then the S-parameter and units are chosen per measurement, in one place, rather than also being instrument properties (which the Instrument Settings would let you edit, fighting the VNA Control): the properties only record the last measurement, to label its data. The VNA Control reads the categories of `MeasMode` and `MeasUnit` to fill its drop-downs, so the instrument still has them.

A scan with three columns - frequency, real part, imaginary part - can be shown as a Smith chart. The VNA Control (a `ScanController` for network analysers) offers a Plot drop-down with a Smith chart choice when the instrument's `MeasUnit` has a `Real/Imaginary` category; choosing it sets the units to Real/Imaginary, so `GetCompletedScanData` returns those three columns (and `GetScanHeaders` names them). The PNA-L, HP 8722ES and PicoVNA (PicoVNA 3) drivers do this. The chart is RF Toolbox's `smithplot`; Palladium runs without the toolbox, and choosing the Smith chart without it shows a warning and stays on the trace.

Controls send settings to the instrument with its `SettingsInput` method. The settings are stored, and applied at the start of the next measurement tick by calling the driver's protected `ApplySettings(settings)` method - so all communication with the instrument happens from the measurement loop, in order.

For a [Sequence](sequences.md) to wait for a slow command - such as setting a temperature - to finish, register a function that reports when it is done, in the constructor: `this.RegisterCommandCompleteQuery("SetTemperature", @this.IsTemperatureStable)`. The PPMS driver does this.

## Buttons for things to do before measuring

Some instruments need an action before measurements start - browsing for a calibration file, running a calibration. Override `CreateSetupControls(parent)` to add controls for it to the Instrument Options panel. It is called each time the panel draws the instrument (so show current values), is given a `uipanel` to fill, and returns the height in pixels the controls need:

```matlab
function height = CreateSetupControls(this, parent)
    grid = uigridlayout(parent, [1 1]);
    uibutton(grid, "Text", "Zero the offset", "ButtonPushedFcn", @(~, ~) this.ZeroOffset());
    height = 60;
end 
```

The area appears between the settings and the Instrument Controls, and the settings shrink to make room. By default the method adds nothing and returns 0, and there is no area. The controls are disabled while measurements run. The PicoVNA driver uses this for its calibration file and Run Calibration buttons.

## Testing a driver

* Add the instrument with `Connection_Type` set to `Debug` and start measuring, to check its headers, readings and settings without hardware.
* Start Palladium DAQ with `Palladium(DebugMode=true)` while developing: instrument errors then stop with a full stack trace, instead of being caught and logged.
* Write unit tests: see `Tests/Unit Tests/Instruments/test_Keithley2000.m` in the [source repository](developers/index.md), which checks the constructor's defaults, the headers for each measurement mode, and a simulated measurement.
* Try it with the real instrument - Palladium DAQ's simulation can't check the commands themselves.

To contribute a driver to Palladium DAQ, so it is built in for everyone, see [Developers](developers/index.md).
