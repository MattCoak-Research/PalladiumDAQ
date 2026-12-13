classdef ComServerProcess < handle
    %ComServerProcess - Runs a Windows COM object in a separate (32-bit) PowerShell process, so its calls can run in the background.
    %MATLAB's own COM calls block until the function returns - and a vendor
    %library's slow functions (e.g. the PicoVNA's `Measure`, which can take
    %minutes) freeze the whole of Palladium meanwhile. Here the object
    %lives in a hidden PowerShell process instead, and MATLAB sends it
    %requests: `Call` waits for the reply, as a normal COM call would, while
    %`CallAsync` returns at once and the caller checks `IsBusy` each tick
    %and takes the reply with `GetAsyncReply` when it is done. (Windows
    %PowerShell runs in a single-threaded apartment, which libraries with
    %their own dialogues, such as VB6 ones, expect.) 32-bit
    %PowerShell is used by default, which also lets a 64-bit MATLAB use a
    %32-bit COM library.
    %
    %Requests and replies are JSON files in a temporary folder, written
    %under a temporary name and then renamed, so they are never read half
    %written. The process handles one request at a time: a new request
    %waits for the one before it (e.g. a sweep nobody wanted any more) to
    %finish. The process is stopped when the object is deleted. Windows only.
    %
    %Used by the PicoVNA 3 support of PicoVNA_NetworkAnalyser.

    %% Properties (Public, Private Set)
    properties(GetAccess = public, SetAccess = private)
        ProgId = "";                %The COM object's programmatic ID, e.g. "PicoControl3.PicoVNA_3"
        DialogsDismissed = strings(1, 0);   %What the dialogue boxes the last CallDismissingDialogs closed said, as "title: text" each - empty if there were none
    end

    %% Properties (Public)
    properties(Access = public)
        CallTimeout_s = 60;         %How long Call and CallDismissingDialogs wait for a reply before the process is stopped and an error raised - set Inf for a function that waits for the user (a calibration dialogue)
    end

    %% Properties (Private)
    properties(Access = private)
        Process = [];               %The PowerShell process (System.Diagnostics.Process)
        ProcessId = [];             %Its Windows process id, to stop it by if the object won't
        Folder = "";                %Temporary folder the requests and replies pass through
        NextId = 1;                 %Id of the next request
        PendingId = [];             %Id of the background call in progress, or empty for none
        AsyncResult = [];           %Reply (or error) of the last background call once finished: a struct with fields id, reply and error
    end

    %% Constructor
    methods
        function this = ComServerProcess(progId, Settings)
            %Start the PowerShell process and create the COM object in it, waiting for it to be ready.
            %Errors with ComServerProcess:StartFailed if PowerShell can't
            %be started or the object can't be created (e.g. its library
            %isn't installed), giving the reason
            %
            %Inputs:
            %   progId             - programmatic ID of the COM object, e.g. "PicoControl3.PicoVNA_3"
            %   Use32Bit           - (name-value) true to run it in 32-bit PowerShell, if there is one. Default true
            %   CreateObjectScript - (name-value) PowerShell that makes the object, in place of
            %                        creating one from progId - for testing without a COM library.
            %                        Default ""
            %   StartupTimeout_s   - (name-value) how long to wait for the object to be ready. Default 30

            arguments
                progId (1,1) string;
                Settings.Use32Bit (1,1) logical = true;
                Settings.CreateObjectScript (1,1) string = "";
                Settings.StartupTimeout_s (1,1) double = 30;
            end

            assert(ispc, "ComServerProcess:WindowsOnly", "%s", "COM objects are only available on Windows.");

            this.ProgId = progId;
            this.Folder = string(tempname());
            mkdir(this.Folder);

            %Run as an encoded command, which (unlike a script file) the
            %PowerShell execution policy does not block
            script = Palladium.Utilities.ComServerProcess.BuildScript(this.Folder, progId, Settings.CreateObjectScript);
            encoded = matlab.net.base64encode(unicode2native(char(script), "UTF-16LE"));
            arguments = "-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand " + string(encoded);

            try
                startInfo = System.Diagnostics.ProcessStartInfo(char(Palladium.Utilities.ComServerProcess.PowerShellPath(Settings.Use32Bit)), char(arguments));
                startInfo.CreateNoWindow = true;
                startInfo.UseShellExecute = false;
                this.Process = System.Diagnostics.Process.Start(startInfo);
                this.ProcessId = double(this.Process.Id);
            catch err
                this.Cleanup();
                error("ComServerProcess:StartFailed", "%s", "Could not start PowerShell for " + progId + ": " + err.message);
            end

            %It replies (as request 0) once the object exists, or with why not
            try
                reply = this.WaitForReply(0, Settings.StartupTimeout_s);
            catch err
                this.Cleanup();
                error("ComServerProcess:StartFailed", "%s", "Could not create the COM object " + progId + ": " + err.message);
            end
            if strlength(reply.error) > 0
                this.Cleanup();
                error("ComServerProcess:StartFailed", "%s", "Could not create the COM object " + progId + ": " + reply.error);
            end
        end

        function delete(this)
            %Stop the PowerShell process and delete its temporary folder.
            this.Cleanup();
        end
    end

    %% Methods (Public)
    methods(Access = public)

        function reply = Call(this, functionName, varargin)
            %Call one of the COM object's methods and wait for its reply - as an ordinary COM call.
            %Waits first for any background call still running. Errors with
            %ComServerProcess:CallFailed if the method fails
            %
            %Inputs:
            %   functionName - name of the method, e.g. "SetFreqPlan"
            %   varargin     - its arguments: numbers and text (the object receives
            %                  them as numbers and strings)
            %
            %Outputs:
            %   reply - what the method returned (text as char, or a number, [] for none)

            id = this.SendRequest(functionName, varargin);
            result = this.WaitForReply(id, this.CallTimeout_s);
            reply = Palladium.Utilities.ComServerProcess.ReplyOrError(result, functionName);
        end

        function reply = CallDismissingDialogs(this, functionName, varargin)
            %Call one of the COM object's methods and wait for its reply, closing any dialogue box the library shows meanwhile.
            %For a library that complains in a message box about something
            %the caller already handles (e.g. the wrong analyser for it),
            %which would otherwise wait for the user to click it. What the
            %boxes said is kept in DialogsDismissed. Not for a function
            %whose dialogue is the point (e.g. a calibration dialogue)
            %
            %Inputs and outputs: as for Call

            id = this.SendRequest(functionName, varargin, true);
            result = this.WaitForReply(id, this.CallTimeout_s);
            this.DialogsDismissed = result.dialogs;
            reply = Palladium.Utilities.ComServerProcess.ReplyOrError(result, functionName);
        end

        function CallAsyncDismissingDialogs(this, functionName, varargin)
            %As CallAsync, closing any dialogue box the library shows while it runs - what they said is in DialogsDismissed after GetAsyncReply.
            %
            %Inputs: as for CallAsync

            this.PendingId = this.SendRequest(functionName, varargin, true);
            this.AsyncResult = [];
        end

        function CallAsync(this, functionName, varargin)
            %Start one of the COM object's methods in the background, returning at once - check IsBusy, then GetAsyncReply.
            %Waits first for any background call still running
            %
            %Inputs:
            %   functionName - name of the method, e.g. "Measure"
            %   varargin     - its arguments, as for Call

            this.PendingId = this.SendRequest(functionName, varargin);
            this.AsyncResult = [];
        end

        function reply = GetAsyncReply(this)
            %The reply of the background call, once IsBusy is false.
            %Errors with ComServerProcess:CallFailed if the method failed,
            %and with ComServerProcess:NoCall if there was no background call
            %
            %Outputs:
            %   reply - what the method returned

            assert(~isempty(this.AsyncResult), "ComServerProcess:NoCall", "%s", "There is no finished background call to take the reply of.");
            result = this.AsyncResult;
            this.AsyncResult = [];
            this.DialogsDismissed = result.dialogs;
            reply = Palladium.Utilities.ComServerProcess.ReplyOrError(result, "the background call");
        end

        function busy = IsBusy(this)
            %True while the background call is still running - checked without waiting.
            %False when there is none, or it has finished (take its reply
            %with GetAsyncReply). Errors if the process has died
            %
            %Outputs:
            %   busy - true if a background call is running

            busy = false;
            if isempty(this.PendingId)
                return;
            end

            result = this.ReadReply(this.PendingId);
            if isempty(result)
                this.AssertProcessRunning();
                busy = true;
                return;
            end
            this.AsyncResult = result;
            this.PendingId = [];
        end

        function Terminate(this)
            %Stop the process at once, without asking it to, and delete its folder - the only way to cut off a library function that doesn't return (a sweep under way, or a call stuck behind a dialogue box).
            %Any call made afterwards errors (ComServerProcess:ProcessStopped)

            try
                if ~isempty(this.Process) && ~this.Process.HasExited
                    this.Process.Kill();
                    this.Process.WaitForExit(int32(3000));
                end
            catch
                this.KillById();
            end
            this.PendingId = [];
            this.AsyncResult = [];
            this.Cleanup();
        end

    end

    %% Methods (Private)
    methods(Access = private)

        function AssertProcessRunning(this)
            %Error if the PowerShell process has exited, saying how and what it was doing - a crash in the COM library ends the process, not MATLAB.
            %The exit code is a Windows status code (0xC0000005 is a
            %memory access violation, 0xC0000409 a security check failure),
            %and the last request is the call that was being made

            if isempty(this.Process)
                error("ComServerProcess:ProcessStopped", "%s", "The process running " + this.ProgId + " has been stopped.");
            end
            if ~this.Process.HasExited
                return;
            end

            code = int32(this.Process.ExitCode);
            description = "exit code " + code + " (0x" + string(dec2hex(typecast(code, "uint32"), 8)) + ")";
            traceFile = fullfile(this.Folder, "trace.txt");
            if isfile(traceFile)
                requests = strip(splitlines(string(fileread(traceFile))));
                requests = requests(strlength(requests) > 0);
                if ~isempty(requests)
                    description = description + ", while handling request " + requests(end);
                end
            end
            error("ComServerProcess:ProcessExited", "%s", "The PowerShell process running " + this.ProgId + " has exited unexpectedly: " + description + ".");
        end

        function Cleanup(this)
            %Ask the process to stop, kill it if it doesn't, and delete the folder.

            if ~isempty(this.Process)
                try
                    if ~this.Process.HasExited
                        this.WriteRequest(this.NextId, "__quit", {});
                        if ~this.Process.WaitForExit(int32(3000))
                            this.Process.Kill();
                        end
                    end
                    this.Process.Dispose();
                catch
                    this.KillById();    %As far as it can be done
                end
                this.Process = [];
            end
            if strlength(this.Folder) > 0 && isfolder(this.Folder)
                try
                    rmdir(this.Folder, "s");
                catch
                    %Left in the temp folder
                end
            end
        end

        function KillById(this)
            %Stop the process, and any it started, by its id with Windows' taskkill - for when the process object can't.

            if ~isempty(this.ProcessId)
                try
                    system("taskkill /PID " + this.ProcessId + " /T /F >nul 2>&1");
                catch
                    %Nothing more can be done
                end
            end
        end

        function result = ReadReply(this, id)
            %The reply file, as a struct with fields id, reply and error - or [] if there isn't one (yet) for this request.

            result = [];
            file = fullfile(this.Folder, "resp.json");
            if ~isfile(file)
                return;
            end

            %The file can be locked for a moment (by the process finishing with it, or something scanning it): try again next time rather than fail
            try
                decoded = jsondecode(fileread(file, Encoding = "UTF-8"));
            catch
                return;
            end
            if decoded.id ~= id
                return;
            end
            delete(file);

            result = struct("id", id, "reply", [], "error", "", "dialogs", strings(1, 0));
            if isfield(decoded, "reply");   result.reply = decoded.reply;   end
            if isfield(decoded, "error");   result.error = string(decoded.error);   end
            if isfield(decoded, "dialogs"); result.dialogs = reshape(string(decoded.dialogs), 1, []);   end
        end

        function id = SendRequest(this, functionName, args, dismissDialogs)
            %Write a request for the process, after the one before it has finished - with its dialogue boxes closed meanwhile if dismissDialogs.

            if nargin < 4
                dismissDialogs = false;
            end

            %A background call nobody collected (e.g. an aborted sweep) is
            %waited for here, as the process only does one thing at a time
            if ~isempty(this.PendingId)
                this.AsyncResult = this.WaitForReply(this.PendingId, Inf);
                this.PendingId = [];
            end
            this.AssertProcessRunning();

            id = this.NextId;
            this.NextId = id + 1;
            this.WriteRequest(id, functionName, args, dismissDialogs);
        end

        function result = WaitForReply(this, id, timeout_s)
            %Wait for the reply to a request, polling every 10 ms. Errors if the process exits or the time runs out.

            timer = tic();
            result = this.ReadReply(id);
            while isempty(result)
                this.AssertProcessRunning();
                if toc(timer) >= timeout_s
                    %What the library is doing isn't known, and it can't be asked to stop: end it
                    this.Terminate();
                    error("ComServerProcess:Timeout", "%s", "No reply from " + this.ProgId + " within " + timeout_s + " s - its process was stopped. Is the library waiting for a dialogue box to be answered?");
                end
                pause(0.01);
                result = this.ReadReply(id);
            end
        end

        function WriteRequest(this, id, functionName, args, dismissDialogs)
            %Write the request file - under another name first, so the process never reads it half written.

            if nargin < 5
                dismissDialogs = false;
            end
            request = struct("id", id, "fn", functionName, "args", {args}, "dismiss", dismissDialogs);
            temporary = fullfile(this.Folder, "req.tmp");
            writelines(string(jsonencode(request)), temporary, Encoding = "UTF-8");
            movefile(temporary, fullfile(this.Folder, "req.json"), "f");
        end

    end

    %% Methods (Static, Private)
    methods(Static, Access = private)

        function script = BuildScript(folder, progId, createObjectScript)
            %The PowerShell the process runs: create the object, then answer requests until told to quit.
            %File reads and writes are retried for a couple of seconds: MATLAB, a virus scanner or the like can hold a request or reply file for a moment, and one failed attempt outside the try block would end the process (exit code 1) and fail the call - seen as an intermittent test failure

            quote = @(text) "'" + replace(string(text), "'", "''") + "'";
            if strlength(createObjectScript) == 0
                createObjectScript = "New-Object -ComObject $progId";
            end

            lines = [
                "$ErrorActionPreference = 'Stop'"
                "$dir = " + quote(folder)
                "$progId = " + quote(progId)
                "$utf8 = New-Object System.Text.UTF8Encoding $false"
                "Add-Type -TypeDefinition @'" + newline + Palladium.Utilities.ComServerProcess.DialogCloserSource() + newline + "'@"
                "function Retry($action) {"
                "    for ($i = 1; $i -le 100; $i++) {"
                "        try { return (& $action) } catch { if ($i -eq 100) { throw }; Start-Sleep -Milliseconds 20 }"
                "    }"
                "}"
                "function Send($obj) {"
                "    $tmp = Join-Path $dir 'resp.tmp'"
                "    Retry { [IO.File]::WriteAllText($tmp, ($obj | ConvertTo-Json -Compress -Depth 4), $utf8); Move-Item -LiteralPath $tmp -Destination (Join-Path $dir 'resp.json') -Force }"
                "}"
                "try {"
                "    $com = & { " + createObjectScript + " }"
                "    Send @{ id = 0; reply = 'ready' }"
                "} catch {"
                "    Send @{ id = 0; error = $_.Exception.Message }"
                "    exit 1"
                "}"
                "$reqFile = Join-Path $dir 'req.json'"
                "while ($true) {"
                "    if (-not (Test-Path -LiteralPath $reqFile)) { Start-Sleep -Milliseconds 10; continue }"
                "    $req = Retry { [IO.File]::ReadAllText($reqFile, $utf8) } | ConvertFrom-Json"
                "    Retry { Remove-Item -LiteralPath $reqFile -Force }"
                "    if ($req.fn -eq '__quit') { break }"
                "    try { Retry { [IO.File]::AppendAllText((Join-Path $dir 'trace.txt'), ([string]$req.id + ' ' + $req.fn + [Environment]::NewLine)) } } catch { }"
                "    $dialogs = @()"
                "    if ($req.dismiss) { [PalladiumDialogCloser]::Start() }"
                "    try {"
                "        if ($null -eq $req.args) { $callArgs = [object[]]@() } else { $callArgs = [object[]]@($req.args) }"
                "        if ($com -is [System.__ComObject]) {"
                "            $result = [System.__ComObject].InvokeMember($req.fn, [Reflection.BindingFlags]::InvokeMethod, $null, $com, $callArgs)"
                "        } else {"
                "            $result = $com.PSObject.Methods[$req.fn].Invoke($callArgs)"
                "        }"
                "        if ($null -eq $result) { $result = $null }"
                "        if ($req.dismiss) { $dialogs = @([PalladiumDialogCloser]::Stop()) }"
                "        Send @{ id = $req.id; reply = $result; dialogs = $dialogs }"
                "    } catch {"
                "        if ($req.dismiss) { $dialogs = @([PalladiumDialogCloser]::Stop()) }"
                "        Send @{ id = $req.id; error = $_.Exception.Message; dialogs = $dialogs }"
                "    }"
                "}"
                ];
            script = strjoin(lines, newline);
        end

        function source = DialogCloserSource()
            %The C# of the class that closes the dialogue boxes the process shows (see CallDismissingDialogs), compiled into the PowerShell process.
            %A hook on the calling thread catches a dialogue box as it is
            %about to be shown, hides it before it is drawn (so the user never
            %sees it) and closes it with WM_CLOSE (so an OK box takes it as
            %OK); a thread also looks for visible windows of this process
            %every 50 ms while a call runs, for any the hook missed. What
            %each said (its title and text) is noted. A box that does not
            %close (e.g. Yes/No, which has no close button) is shown again
            %after 0.7 s, for the user to answer - hidden for good it would
            %hold up the library's call for ever, and is reported as
            %"STILL OPEN"

            source = strjoin([
                "using System;"
                "using System.Collections.Generic;"
                "using System.Runtime.InteropServices;"
                "using System.Text;"
                "using System.Threading;"
                "public static class PalladiumDialogCloser {"
                "    delegate bool EnumProc(IntPtr hwnd, IntPtr lParam);"
                "    [DllImport(""user32.dll"")] static extern bool EnumWindows(EnumProc proc, IntPtr lParam);"
                "    [DllImport(""user32.dll"")] static extern bool EnumChildWindows(IntPtr parent, EnumProc proc, IntPtr lParam);"
                "    [DllImport(""user32.dll"")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint processId);"
                "    [DllImport(""user32.dll"", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr hwnd, StringBuilder text, int max);"
                "    [DllImport(""user32.dll"", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr hwnd, StringBuilder text, int max);"
                "    [DllImport(""user32.dll"")] static extern bool IsWindowVisible(IntPtr hwnd);"
                "    [DllImport(""user32.dll"")] static extern bool IsWindow(IntPtr hwnd);"
                "    [DllImport(""user32.dll"")] static extern bool PostMessage(IntPtr hwnd, uint message, IntPtr wParam, IntPtr lParam);"
                "    [DllImport(""user32.dll"")] static extern bool ShowWindow(IntPtr hwnd, int command);"
                "    [DllImport(""user32.dll"")] static extern bool SetForegroundWindow(IntPtr hwnd);"
                "    [DllImport(""user32.dll"")] static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int cx, int cy, uint flags);"
                "    [DllImport(""user32.dll"")] static extern IntPtr SetWindowsHookEx(int hookType, HookProc proc, IntPtr module, uint threadId);"
                "    [DllImport(""user32.dll"")] static extern bool UnhookWindowsHookEx(IntPtr hook);"
                "    [DllImport(""user32.dll"")] static extern IntPtr CallNextHookEx(IntPtr hook, int code, IntPtr wParam, IntPtr lParam);"
                "    [DllImport(""kernel32.dll"")] static extern uint GetCurrentThreadId();"
                "    delegate IntPtr HookProc(int code, IntPtr wParam, IntPtr lParam);"
                "    static HookProc hookProc;"
                "    static IntPtr hook = IntPtr.Zero;"
                "    static readonly object gate = new object();"
                "    static List<string> closed = new List<string>();"
                "    static HashSet<IntPtr> handled = new HashSet<IntPtr>();"
                "    static Dictionary<IntPtr, DateTime> hiddenSince = new Dictionary<IntPtr, DateTime>();"
                "    static volatile bool running;"
                "    static Thread worker;"
                "    public static void Start() {"
                "        lock (gate) { closed.Clear(); handled.Clear(); hiddenSince.Clear(); }"
                "        hookProc = new HookProc(OnCbt);"
                "        hook = SetWindowsHookEx(5, hookProc, IntPtr.Zero, GetCurrentThreadId());"
                "        running = true;"
                "        worker = new Thread(Loop);"
                "        worker.IsBackground = true;"
                "        worker.Start();"
                "    }"
                "    public static string[] Stop() {"
                "        running = false;"
                "        if (hook != IntPtr.Zero) { UnhookWindowsHookEx(hook); hook = IntPtr.Zero; }"
                "        if (worker != null) { worker.Join(2000); worker = null; }"
                "        RevealStuck(0);"
                "        lock (gate) { return closed.ToArray(); }"
                "    }"
                "    static string TextOf(IntPtr hwnd) { StringBuilder text = new StringBuilder(512); GetWindowText(hwnd, text, 512); return text.ToString(); }"
                "    static string ClassOf(IntPtr hwnd) { StringBuilder text = new StringBuilder(64); GetClassName(hwnd, text, 64); return text.ToString(); }"
                "    static string BodyOf(IntPtr hwnd) {"
                "        string body = """";"
                "        EnumChildWindows(hwnd, delegate(IntPtr child, IntPtr unused) {"
                "            string text = TextOf(child);"
                "            if (text.Length > 0 && ClassOf(child) == ""Static"") { body += (body.Length > 0 ? "" "" : """") + text; }"
                "            return true;"
                "        }, IntPtr.Zero);"
                "        return body;"
                "    }"
                "    static IntPtr OnCbt(int code, IntPtr wParam, IntPtr lParam) {"
                "        if (code == 5 && ClassOf(wParam) == ""#32770"") { Dismiss(wParam); }"
                "        return CallNextHookEx(hook, code, wParam, lParam);"
                "    }"
                "    static void Dismiss(IntPtr hwnd) {"
                "        lock (gate) { if (handled.Contains(hwnd)) { return; } handled.Add(hwnd); }"
                "        string said = TextOf(hwnd) + "": "" + BodyOf(hwnd);"
                "        lock (gate) { closed.Add(said); hiddenSince[hwnd] = DateTime.UtcNow; }"
                "        SetWindowPos(hwnd, IntPtr.Zero, 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0004 | 0x0010 | 0x0080);"
                "        PostMessage(hwnd, 0x0010, IntPtr.Zero, IntPtr.Zero);"
                "    }"
                "    static void RevealStuck(double milliseconds) {"
                "        List<IntPtr> stuck = new List<IntPtr>();"
                "        lock (gate) {"
                "            List<IntPtr> finished = new List<IntPtr>();"
                "            foreach (KeyValuePair<IntPtr, DateTime> item in hiddenSince) {"
                "                if (!IsWindow(item.Key)) { finished.Add(item.Key); }"
                "                else if ((DateTime.UtcNow - item.Value).TotalMilliseconds >= milliseconds) { stuck.Add(item.Key); finished.Add(item.Key); }"
                "            }"
                "            foreach (IntPtr hwnd in finished) { hiddenSince.Remove(hwnd); }"
                "        }"
                "        foreach (IntPtr hwnd in stuck) {"
                "            ShowWindow(hwnd, 5);"
                "            SetForegroundWindow(hwnd);"
                "            string said = ""STILL OPEN - it needs a click: "" + TextOf(hwnd) + "": "" + BodyOf(hwnd);"
                "            lock (gate) { closed.Add(said); }"
                "        }"
                "    }"
                "    static void Loop() {"
                "        uint me = (uint)System.Diagnostics.Process.GetCurrentProcess().Id;"
                "        while (running) {"
                "            EnumWindows(delegate(IntPtr hwnd, IntPtr unused) {"
                "                uint processId;"
                "                GetWindowThreadProcessId(hwnd, out processId);"
                "                if (processId != me || !IsWindowVisible(hwnd)) { return true; }"
                "                Dismiss(hwnd);"
                "                return true;"
                "            }, IntPtr.Zero);"
                "            RevealStuck(700);"
                "            Thread.Sleep(50);"
                "        }"
                "    }"
                "}"
                ], newline);
        end

        function path = PowerShellPath(use32Bit)
            %The PowerShell to run: the 32-bit one if asked for and there is one (a 32-bit COM library needs it), else the 64-bit one.

            windowsDir = string(getenv("SystemRoot"));
            path32 = fullfile(windowsDir, "SysWOW64", "WindowsPowerShell", "v1.0", "powershell.exe");
            path64 = fullfile(windowsDir, "System32", "WindowsPowerShell", "v1.0", "powershell.exe");
            if use32Bit && isfile(path32)
                path = path32;
            else
                path = path64;
            end
        end

        function reply = ReplyOrError(result, description)
            %The reply of a finished request, or the error it ended in.

            if strlength(result.error) > 0
                error("ComServerProcess:CallFailed", "%s", description + " failed: " + result.error);
            end
            reply = result.reply;
        end

    end
end
