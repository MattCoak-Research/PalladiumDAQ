classdef GUIUtils
    %GUIUtils - Static functions for the GUI, mainly the Instrument Options panel that edits instrument settings.
    %The Instrument Options panel builds a field for each property that
    %`ComputePropertyList` returns, shows its value with `ToScalarString`,
    %and reads typed number lists back with `ToDoubleArrayFromScalarString`.
    %`MessageToHTML` formats messages for dialogue boxes, `EscapeLaTeX`
    %makes any text (e.g. a column header) show as typed in LaTeX-interpreted
    %labels (`GreekToLaTeX` converts just the Greek letters),
    %`ChooseFromList` asks the user to pick one item from a list,
    %`ChooseFile` asks for a file or folder, `IsSmithPlotAvailable` says
    %whether RF Toolbox's Smith chart can be used, and `ShowWarning` shows a
    %warning in the window it concerns.

    %% Methods (Static, Public)
    methods (Static, Access = public)

        function ApplyWindowLayout(fig, layout)
            %Put a window where a saved layout (from GetWindowLayout) says: its position and size, kept fully on a screen, then maximised if it was.
            %A position that is not on any screen now (e.g. saved with a
            %second monitor that is not connected) is moved onto the primary
            %screen. A layout that can't be read is ignored with a warning
            %
            %Inputs:
            %   fig    - the window (uifigure)
            %   layout - struct with Position ([x y width height], outer, in pixels) and State ("normal" or "maximized")

            if ~isstruct(layout) || ~isfield(layout, "Position") || numel(layout.Position) ~= 4 || ~all(isfinite(double(layout.Position)))
                Palladium.Logging.Logger.Log("Warning", "A saved window position could not be read - leaving the window where it is");
                return;
            end

            position = reshape(double(layout.Position), 1, 4);
            fig.OuterPosition = Palladium.Utilities.GUIUtils.ClampRectangleToMonitors(position, Palladium.Utilities.GUIUtils.WindowMonitors());

            if isfield(layout, "State") && string(layout.State) == "maximized"
                drawnow;
                fig.WindowState = "maximized";
            end
        end

        function rect = ClampRectangleToMonitors(rect, monitors, bottomMargin, topMargin, sideMargin)
            %Move (and if need be shrink) a window rectangle so that it is fully on one monitor.
            %The monitor is the one the rectangle overlaps most, or the
            %first (the primary one) if it overlaps none. Fixes a window
            %with its top off the screen, or on a monitor that has gone.
            %Strips round the edge of the monitor are kept clear: at the
            %bottom for the taskbar, which MATLAB cannot measure, and at
            %the top and sides for the window's title bar and borders,
            %which a window's position leaves out
            %
            %Inputs:
            %   rect         - [x y width height], in the pixel coordinates of get(groot, "MonitorPositions") (y is the bottom edge)
            %   monitors     - one row per monitor, [x y width height], e.g. get(groot, "MonitorPositions")
            %   bottomMargin - height of the strip to keep clear at the bottom of the monitor. Default 56
            %   topMargin    - height of the strip to keep clear at the top (the title bar). Default 40
            %   sideMargin   - width of the strips to keep clear at each side (the borders). Default 10
            %
            %Outputs:
            %   rect - the clamped rectangle, [x y width height]

            arguments
                rect (1,4) double;
                monitors (:,4) double;
                bottomMargin (1,1) double {mustBeNonnegative} = 56;
                topMargin (1,1) double {mustBeNonnegative} = 40;
                sideMargin (1,1) double {mustBeNonnegative} = 10;
            end

            if isempty(monitors)
                return;
            end

            %The monitor with the largest overlap
            overlap = zeros(size(monitors, 1), 1);
            for k = 1 : size(monitors, 1)
                m = monitors(k, :);
                overlapWidth = min(rect(1) + rect(3), m(1) + m(3)) - max(rect(1), m(1));
                overlapHeight = min(rect(2) + rect(4), m(2) + m(4)) - max(rect(2), m(2));
                overlap(k) = max(overlapWidth, 0) * max(overlapHeight, 0);
            end
            [best, index] = max(overlap);
            if best <= 0
                index = 1;
            end
            m = monitors(index, :);

            %The monitor's usable area
            bottom = min(bottomMargin, m(4) / 4);
            top = min(topMargin, m(4) / 4);
            side = min(sideMargin, m(3) / 4);
            area = [m(1) + side, m(2) + bottom, m(3) - 2*side, m(4) - bottom - top];

            rect(3) = min(rect(3), area(3));
            rect(4) = min(rect(4), area(4));
            rect(1) = min(max(rect(1), area(1)), area(1) + area(3) - rect(3));
            rect(2) = min(max(rect(2), area(2)), area(2) + area(4) - rect(4));
        end

        function ClampToScreen(fig)
            %Move a window so it is fully on a screen, if it is partly off one - e.g. its top and title bar off the top of the screen.
            %Does nothing for a maximised or minimised window. Uses the
            %window's outer position, which includes the title bar
            %
            %Inputs:
            %   fig - the window (uifigure)

            if string(fig.WindowState) ~= "normal"
                return;
            end

            current = fig.OuterPosition;
            clamped = Palladium.Utilities.GUIUtils.ClampRectangleToMonitors(current, Palladium.Utilities.GUIUtils.WindowMonitors());
            if ~isequal(current, clamped)
                fig.OuterPosition = clamped;
            end
        end

        function scales = DisplayScales()
            %The Windows display scaling of each screen as a factor (1.25 for 125%), in the order of get(groot, "MonitorPositions"); 1 if it can't be read.
            %MATLAB reports the screens in real pixels, but window
            %positions and sizes are in units scaled by this factor (a
            %window 1200 wide on a 125% screen takes 1500 real pixels).
            %The scales come from Windows, which takes about 6 seconds to
            %ask, so StartDisplayScaleQuery asks in the background when
            %Palladium starts, and the answer is kept for each arrangement
            %of screens. If the answer isn't there yet this waits up to 15
            %seconds for it

            monitors = get(groot, "MonitorPositions");
            scales = ones(size(monitors, 1), 1);
            if ~ispc
                return;
            end

            try
                key = mat2str(monitors);
                if ispref("PalladiumDAQ", "DisplayScales")
                    saved = getpref("PalladiumDAQ", "DisplayScales");
                    if isstruct(saved) && isfield(saved, "Key") && isequal(saved.Key, key) && numel(saved.Scales) == numel(scales)
                        scales = saved.Scales(:);
                        return;
                    end
                end

                Palladium.Utilities.GUIUtils.StartDisplayScaleQuery();
                outFile = Palladium.Utilities.GUIUtils.DisplayScaleQueryFile();
                found = [];
                for k = 1 : 30
                    found = Palladium.Utilities.GUIUtils.ReadDisplayScaleQuery(outFile, monitors);
                    if ~isempty(found)
                        break;
                    end
                    pause(0.5);
                end
                if ~isempty(found)
                    scales = found(:);
                    setpref("PalladiumDAQ", "DisplayScales", struct("Key", key, "Scales", scales));
                end
            catch
                %Not readable - assume no scaling
            end
        end

        function StartDisplayScaleQuery()
            %Ask Windows for each screen's display scaling in the background, once a session - for DisplayScales to use.
            %Does nothing if the scales are already known for the screens
            %as arranged, or off Windows

            persistent started;
            if ~ispc || ~isempty(started)
                return;
            end
            started = true;

            try
                monitors = get(groot, "MonitorPositions");
                if ispref("PalladiumDAQ", "DisplayScales")
                    saved = getpref("PalladiumDAQ", "DisplayScales");
                    if isstruct(saved) && isfield(saved, "Key") && isequal(saved.Key, mat2str(monitors))
                        return;
                    end
                end

                outFile = Palladium.Utilities.GUIUtils.DisplayScaleQueryFile();
                if isfile(outFile)
                    delete(outFile);
                end
                scriptFile = fullfile(tempdir, "PalladiumDisplayScaleQuery.ps1");
                writelines(Palladium.Utilities.GUIUtils.DisplayScaleScript(), scriptFile);
                system(sprintf('start "" /b powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%s" -OutFile "%s"', scriptFile, outFile));
            catch
                %Can't ask - DisplayScales assumes no scaling
            end
        end

        function layout = GetWindowLayout(fig)
            %A window's position, size and state, to save and restore with ApplyWindowLayout.
            %A minimised window is saved as a normal one
            %
            %Inputs:
            %   fig - the window (uifigure)
            %
            %Outputs:
            %   layout - struct with Position ([x y width height], outer, in pixels) and State ("normal" or "maximized")

            state = "normal";
            if string(fig.WindowState) == "maximized"
                state = "maximized";
            end
            layout = struct("Position", fig.OuterPosition, "State", state);
        end

        function monitors = WindowMonitors()
            %The screens as window positions see them: MonitorPositions, with each screen's size reduced by its display scaling.
            %Window positions and sizes are in scaled units (see
            %DisplayScales), MonitorPositions in real pixels, so a window
            %could not be compared with them directly
            %
            %Outputs:
            %   monitors - one row per screen, [x y width height], the main screen first

            monitors = get(groot, "MonitorPositions");
            scales = Palladium.Utilities.GUIUtils.DisplayScales();
            monitors(:, 3:4) = monitors(:, 3:4) ./ scales;
        end

        function available = IsSmithPlotAvailable()
            %True if RF Toolbox, which has the Smith chart plot (smithplot), is installed and licensed.
            %Palladium runs without it - only the Smith chart option needs it
            %
            %Outputs:
            %   available - true if smithplot can be used

            available = exist("smithplot", "file") > 0 && license("test", "RF_Toolbox") == 1;
        end

        function BringToFront(owner)
            %Bring the window holding owner back to the front, and give it focus.
            %For after a dialogue such as uigetfile, which can leave
            %Palladium's window behind others. Uses figure(fig), which brings
            %a uifigure forward. Does nothing if there is no window showing
            %
            %Inputs:
            %   owner - anything in the window: a figure, a component in it, or an App Designer app

            fig = Palladium.Utilities.GUIUtils.FindUIFigure(owner);
            if isempty(fig)
                return;
            end
            figure(fig);
        end

        function path = ChooseFile(mode, Settings)
            %Ask the user for a file to open or save, or a folder, then bring the window back to the front.
            %Uses the system's dialogues (uigetfile, uiputfile and uigetdir).
            %These belong to the MATLAB desktop window, so Windows raises the
            %desktop beneath them while they are open - Palladium's window
            %goes behind it, and there is no option to prevent that. When
            %the dialogue closes, the Reference window is brought back to
            %the front with BringToFront
            %
            %Inputs:
            %   mode      - "open" (a file to open), "save" (a file to save to) or "folder"
            %   Filter    - (name-value) file types for "open" and "save", e.g.
            %               {'*.json', 'JSON files'}. Default: all files
            %   Title     - (name-value) the dialogue's title. Default ""
            %   Default   - (name-value) the file or folder it starts at. Default ""
            %   Reference - (name-value) the window to bring back afterwards, e.g. the main window. Default: none
            %
            %Outputs:
            %   path - the full path chosen, or "" if cancelled

            arguments
                mode {mustBeMember(mode, ["open", "save", "folder"])};
                Settings.Filter = {'*.*', 'All Files'};
                Settings.Title {mustBeTextScalar} = "";
                Settings.Default {mustBeTextScalar} = "";
                Settings.Reference = [];
            end

            title = char(Settings.Title);
            default = char(Settings.Default);
            switch mode
                case "open";    [file, location] = uigetfile(Settings.Filter, title, default);
                case "save";    [file, location] = uiputfile(Settings.Filter, title, default);
                case "folder";  file = "";  location = uigetdir(default, title);
            end

            Palladium.Utilities.GUIUtils.BringToFront(Settings.Reference);

            %0 when cancelled
            if isequal(location, 0) || isequal(file, 0)
                path = "";
            else
                path = string(fullfile(location, file));
            end
        end

        function ShowWarning(owner, message, title)
            %Show a warning box in the window holding owner (a uialert) - or log it if there is no window.
            %Use in place of warndlg: that is an old-style figure, which can
            %send Palladium's (uifigure) windows to the back when it closes.
            %The message is shown as MessageToHTML formats it (links, code
            %in backticks). With no window to show it in - e.g. running without a GUI, or a
            %hidden window - the warning is logged instead
            %
            %Inputs:
            %   owner   - anything in the window: a figure, a component in
            %             it, or an App Designer app; or [] for none
            %   message - the warning
            %   title   - (optional) the warning box's title. Default "Warning"

            arguments
                owner;
                message {mustBeTextScalar};
                title {mustBeTextScalar} = "Warning";
            end

            fig = Palladium.Utilities.GUIUtils.FindUIFigure(owner);
            if isempty(fig)
                Palladium.Logging.Logger.Log("Warning", message);
            else
                uialert(fig, Palladium.Utilities.GUIUtils.MessageToHTML(message), title, "Icon", "warning", "Interpreter", "html");
            end
        end

        function position = CentredPosition(dialogSize, reference)
            %The Position for a dialogue window of a size, centred on a reference window - or near the screen's corner without one.
            %
            %Inputs:
            %   dialogSize - [width, height] of the dialogue, in pixels
            %   reference  - the window to centre on, e.g. the main window; or [] for none
            %
            %Outputs:
            %   position - [left, bottom, width, height]

            position = [100, 100, dialogSize];
            if ~isempty(reference) && isvalid(reference)
                refPos = reference.Position;
                position(1:2) = refPos(1:2) + (refPos(3:4) - dialogSize) / 2;
            end
        end

        function fig = OpenDialog(title, dialogSize, Settings)
            %Open a dialogue window, on top of the others and centred on the window it is opened from - or bring it forward if it is already open.
            %Not modal: when a modal uifigure closed, MATLAB sometimes put
            %its desktop window at the top of the stack, above the window
            %the dialogue was opened from - seen in a log of the window
            %order, whenever another program's window had come between
            %them. Instead the dialogue stays on top ("alwaysontop"), and
            %only one with the same Tag can be open at a time. Close it with
            %CloseDialog
            %
            %Inputs:
            %   title      - the window's title
            %   dialogSize - [width, height] in pixels
            %   Reference  - (name-value) the window to centre on, e.g. the main window - or anything
            %                in it: a component or an App Designer app. Default: none
            %   Icon       - (name-value) window icon file. Default: none
            %   Tag        - (name-value) identifies the dialogue, so only one is open at a time. Default "": no limit
            %
            %Outputs:
            %   fig - the new uifigure, or [] if one with this Tag was already open (it is brought to the front instead)

            arguments
                title {mustBeTextScalar};
                dialogSize (1,2) double;
                Settings.Reference = [];
                Settings.Icon = [];
                Settings.Tag {mustBeTextScalar} = "";
            end

            if strlength(Settings.Tag) > 0
                existing = findall(groot, "Type", "figure", "Tag", Settings.Tag);
                if ~isempty(existing)
                    figure(existing(1));
                    fig = [];
                    return;
                end
            end

            fig = uifigure("Name", title, "WindowStyle", "alwaysontop", "Resize", "off", "Tag", Settings.Tag, ...
                "Position", Palladium.Utilities.GUIUtils.CentredPosition(dialogSize, Palladium.Utilities.GUIUtils.FindUIFigure(Settings.Reference)));
            if ~isempty(Settings.Icon) && isfile(Settings.Icon)
                fig.Icon = Settings.Icon;
            end
        end

        function CloseDialog(fig, reference)
            %Close a dialogue window opened with OpenDialog, and bring the window it was opened from back to the front.
            %When a window closes, Windows picks the next window to be the
            %front one, which may be another program's - so the window it
            %was opened from is brought back explicitly
            %
            %Inputs:
            %   fig       - the dialogue's uifigure (already deleted is fine)
            %   reference - the window it was opened from; or [] for none

            if isvalid(fig)
                delete(fig);
            end
            drawnow;
            Palladium.Utilities.GUIUtils.BringToFront(reference);
        end

        function index = ChooseFromList(items, Settings)
            %Ask the user to pick one item from a list, in a small window - like listdlg, but a uifigure.
            %listdlg is an old-style figure: when it closes, the system can
            %hand focus to some other window, sending Palladium's (uifigure)
            %windows to the back. This keeps the exchange in uifigures.
            %Double-clicking an item chooses it. Blocks until the user
            %chooses or cancels
            %
            %Inputs:
            %   items     - the items to show (string array or cell array of text)
            %   Title     - (name-value) window title. Default "Select"
            %   Prompt    - (name-value) text above the list. Default ""
            %   Reference - (name-value) a window to centre on, e.g. the main window. Default: none
            %   Icon      - (name-value) window icon file, e.g. Palladium's. Default: none
            %
            %Outputs:
            %   index - the number of the item chosen, or [] if cancelled

            arguments
                items {mustBeText};
                Settings.Title {mustBeTextScalar} = "Select";
                Settings.Prompt {mustBeTextScalar} = "";
                Settings.Reference = [];
                Settings.Icon = [];
            end

            items = string(items(:))';
            index = [];
            if isempty(items)
                return;
            end

            fig = Palladium.Utilities.GUIUtils.OpenDialog(Settings.Title, [300, 400], ...
                Reference=Settings.Reference, Icon=Settings.Icon, Tag="Palladium.ChooseFromList." + Settings.Title);
            if isempty(fig)
                return;
            end
            grid = uigridlayout(fig, [3, 1], "RowHeight", {"fit", "1x", 30});
            if strlength(Settings.Prompt) > 0
                prompt = uilabel(grid, "Text", Settings.Prompt, "WordWrap", "on", "FontWeight", "bold");
                prompt.Layout.Row = 1;
            end
            list = uilistbox(grid, "Items", items, "ItemsData", 1 : numel(items), "Value", 1, ...
                "DoubleClickedFcn", @(~, ~) choose());
            list.Layout.Row = 2;
            buttons = uigridlayout(grid, [1, 3], "ColumnWidth", {"1x", 80, 80}, "Padding", [0 0 0 0]);
            buttons.Layout.Row = 3;
            ok = uibutton(buttons, "Text", "OK", "ButtonPushedFcn", @(~, ~) choose());
            ok.Layout.Column = 2;
            cancel = uibutton(buttons, "Text", "Cancel", "ButtonPushedFcn", @(~, ~) uiresume(fig));
            cancel.Layout.Column = 3;
            fig.CloseRequestFcn = @(~, ~) uiresume(fig);    %Closing the window cancels

            uiwait(fig);
            Palladium.Utilities.GUIUtils.CloseDialog(fig, Settings.Reference);

            function choose()
                index = list.Value;
                uiresume(fig);
            end
        end

        function propertyList = ComputePropertyList(instrument, exposeSubClassProperties)
            %The names of an instrument's GUI-editable properties: public, SetObservable and not hidden.
            %Properties the instrument hides for its connection type (see
            %`Instrument.ShowProperty`), such as the GPIB address when it is
            %connected by serial, are left out
            %
            %Inputs:
            %   instrument               - the instrument, or [] (giving [])
            %   exposeSubClassProperties - true to include properties it
            %                              inherits; false for only those its
            %                              own class defines
            %
            %Outputs:
            %   propertyList - the property names, as a column string array

            %Handle case of empty reference
            if(isempty(instrument))
                propertyList = [];
                return;
            end

            objectClass = string(class(instrument));

            % If we're exposing subclass properties this is trivial.
            if exposeSubClassProperties
                propertyList = strings(0);
                metaClass = metaclass(instrument);

                for i=1:length(metaClass.PropertyList)
                    prop = metaClass.PropertyList(i);
                    % Add to the list only non-hidden publicly settable
                    % properties. SetObservable are the properties we label
                    % to trigger events when they change - use that to
                    % indicate properties that should appear in the GUI too.
                    if( isequal(prop.SetAccess, 'public') && ~prop.Hidden && prop.SetObservable)
                        if Palladium.Utilities.GUIUtils.IsPropertyValidToUse(prop.Name)
                            propertyList(end+1, 1) = prop.Name; %#ok<AGROW>
                        end
                    end
                end
            else
                % If we only want to expose properties defined in this
                % class, and not its subclasses, it's more complicated. We
                % can use the metaclass, but be wary of exposing private or
                % hidden properties.
                propertyList = strings(0);
                metaClass = metaclass(instrument);

                for i=1:length(metaClass.PropertyList)
                    prop = metaClass.PropertyList(i);
                    % Add to the list only non-hidden publicly settable
                    % properties defined in this class. SetObservable are
                    % the properties we label to trigger events when they
                    % change - use that to indicate properties that should
                    % appear in the GUI too.
                    if( isequal(prop.SetAccess, 'public') && prop.DefiningClass.Name == objectClass && ~prop.Hidden && prop.SetObservable)
                        if Palladium.Utilities.GUIUtils.IsPropertyValidToUse(prop.Name)
                            propertyList(end+1, 1) = prop.Name; %#ok<AGROW>
                        end
                    end
                end
            end

            %Remove any properties from this list that the instrument
            %specifies, e.g. ConnectionSettings that do not apply to the
            %selected ConnectionType
            for i = length(propertyList) : -1 : 1
                if(~instrument.ShowProperty(propertyList{i}))
                    propertyList(i) = [];
                end
            end

        end

        function tf = IsPropertyValidToUse(propName)
            %Whether a property name can be shown in the GUI - it must be a valid MATLAB name.

            tf = isvarname(propName);
        end

        function [da, conversionSuccessful] = ToDoubleArrayFromScalarString(str, delimiter)
            %Turn text such as "200 300 400" or "[1, 2]" into an array of numbers - the reverse of ToScalarString.
            %Square brackets are ignored. If any part isn't a number, the
            %text is returned unchanged and conversionSuccessful is false
            %
            %Inputs:
            %   str       - the text
            %   delimiter - what separates the numbers. Default {' ', ','}
            %
            %Outputs:
            %   da                   - the numbers (row vector), or str if they couldn't all be read
            %   conversionSuccessful - false if any part wasn't a number

            arguments
                str {mustBeTextScalar}
                delimiter = {' ', ','};
            end

            conversionSuccessful = true;

            %Trim leading and trailing whitespace
            str = strtrim(str);

            %Remove any [,] bracket characters, not required
            str = replace(str, '[', '');
            str = replace(str, ']', '');

            %Split the string and convert each element to double
            da =  str2double(strsplit(str, delimiter));

            %Verify that it worked - no NaNs
            if any(isnan(da))
                da = str;
                conversionSuccessful = false;
                return;
            end
        end

        function str = ToScalarString(value)
            %Show a value as one string, for a GUI field - a vector's elements are joined with spaces.
            %Errors for a matrix (more than one row and column)
            %
            %Inputs:
            %   value - a scalar, vector, or text
            %
            %Outputs:
            %   str - e.g. "200 300 400" for [200 300 400]

            if size(value, 2) ~= 1 && size(value, 1) ~= 1
                error("ToScalarStringError:HighDimensionalArray",...
                    "Value isn't a scalar or vector so it's a high-dimensional array, that's probably bad news.") ;
            end

            str = string(value);
            if ~isscalar(str)
                str = join(str, " ");
            end
        end

        function html = MessageToHTML(msg)
            %Turn a plain-text message into HTML for a dialogue box with the HTML interpreter.
            %For `uialert` and `uiconfirm`. The message stays readable as
            %plain text in the log and Command Window:
            %
            %* `<`, `>` and `&` are shown as typed (e.g. "value < 0")
            %* text in backticks is shown as code (a monospaced font), for
            %  file names and paths
            %* `[text](https://address)` becomes a link showing the text
            %* other http(s) web addresses become links
            %* line breaks are kept
            %* MATLAB's own link markup in error messages (`<a href="...">text</a>`,
            %  including `matlab:` command links) is kept as a working link
            %
            %Backslashes are left alone, so Windows paths show correctly.
            %
            %Inputs:
            %   msg - the message
            %
            %Outputs:
            %   html - the message as HTML (string)

            html = string(msg);
            %Set MATLAB's own links aside while the rest is escaped, then put them back
            [linkTokens, linkParts] = regexp(html, "<a\s+href\s*=\s*""([^""]*)""\s*>(.*?)</a>", "match", "tokens", "ignorecase");
            for i = 1 : numel(linkTokens)
                html = replace(html, linkTokens{i}, char(1) + string(i) + char(2));
            end
            html = replace(html, ["&", "<", ">"], ["&amp;", "&lt;", "&gt;"]);
            html = regexprep(html, "`([^`]+)`", "<code>$1</code>");
            html = regexprep(html, "\[([^\]]+)\]\((https?://[^)\s]+)\)", "<a href=""$2"">$1</a>");
            html = regexprep(html, "(?<!"")(https?://[^\s<]*[^\s<.,;:)])", "<a href=""$1"">$1</a>");
            html = replace(html, [sprintf("\r\n"), newline], "<br>");
            for i = 1 : numel(linkTokens)
                linkText = replace(string(linkParts{i}{2}), ["&", "<", ">"], ["&amp;", "&lt;", "&gt;"]);
                html = replace(html, char(1) + string(i) + char(2), "<a href=""" + string(linkParts{i}{1}) + """>" + linkText + "</a>");
            end
        end

        function latex = GreekToLaTeX(text)
            %Turn the Greek letters in text into LaTeX, for labels shown with the LaTeX interpreter.
            %MATLAB's LaTeX interpreter can't show Unicode Greek letters - a
            %label with "Ω" fails to draw, with a warning - but shows
            %LaTeX's math symbols: "Resistance (Ω)" becomes
            %"Resistance ($\Omega$)". Neighbouring letters share one math
            %group ("Δθ" becomes "$\Delta\theta$"). The capitals that look
            %like Latin letters (Alpha, Beta, ...) become those letters, as
            %LaTeX has no symbols for them. Also converts the micro sign (µ)
            %and the ohm sign (Ω, U+2126). Other text is unchanged
            %
            %Inputs:
            %   text - the text (string array, char or cellstr)
            %
            %Outputs:
            %   latex - the text, with LaTeX for the Greek letters (string, same size)

            latex = Palladium.Utilities.GUIUtils.ConvertToLaTeX(text, false);
        end

        function latex = EscapeLaTeX(text)
            %Make text show as typed in a label with the LaTeX interpreter, e.g. a data column header.
            %LaTeX's special characters are escaped - otherwise "_" makes
            %a subscript, "%" hides the rest of the label, and "&", "#",
            %"$", "{", "}", "^", "~" and "\" break it or vanish - and Greek
            %letters become LaTeX symbols, as GreekToLaTeX does. For
            %example "dV/dI_x (kΩ) 50%" becomes
            %"dV/dI\_x (k$\Omega$) 50\%". Each escape is one MATLAB's LaTeX
            %interpreter draws as the character itself: "&" is "{\&}" (it
            %shows "\&" as "&amp;"), and "^", "~" and "\" are math symbols
            %(\hat{}, \tilde{}, \backslash), sharing a math group with any
            %neighbouring Greek letters
            %
            %Inputs:
            %   text - the text (string array, char or cellstr)
            %
            %Outputs:
            %   latex - the text, ready for the LaTeX interpreter (string, same size)

            latex = Palladium.Utilities.GUIUtils.ConvertToLaTeX(text, true);
        end
    end

    %% Methods (Static, Private)
    methods (Static, Access = {?Palladium.Utilities.GUIUtils, ?matlab.unittest.TestCase})    %Permission is Private, but also allow unit tests to see it

        function outFile = DisplayScaleQueryFile()
            %Where the background query for the display scales writes its answer.

            outFile = fullfile(tempdir, "PalladiumDisplayScales.txt");
        end

        function script = DisplayScaleScript()
            %PowerShell that writes each screen's left, top, width, height and DPI, one screen to a line, to the file it is given.
            %Written to the file last as a whole and by a move, so a
            %half-written answer is never read

            script = [ ...
                "param([string]$OutFile)"
                "Add-Type -TypeDefinition @'"
                "using System; using System.Runtime.InteropServices; using System.Text;"
                "public static class MonDpi {"
                "    delegate bool EnumProc(IntPtr h, IntPtr hdc, ref RECT r, IntPtr d);"
                "    [StructLayout(LayoutKind.Sequential)] struct RECT { public int l, t, r, b; }"
                "    [DllImport(""user32.dll"")] static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr clip, EnumProc cb, IntPtr d);"
                "    [DllImport(""shcore.dll"")] static extern int GetDpiForMonitor(IntPtr h, int type, out uint x, out uint y);"
                "    [DllImport(""shcore.dll"")] static extern int SetProcessDpiAwareness(int v);"
                "    public static string Run() {"
                "        SetProcessDpiAwareness(2);"
                "        StringBuilder sb = new StringBuilder();"
                "        EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, delegate(IntPtr h, IntPtr hdc, ref RECT r, IntPtr d) {"
                "            uint x, y; GetDpiForMonitor(h, 0, out x, out y);"
                "            sb.AppendLine(r.l + "","" + r.t + "","" + (r.r - r.l) + "","" + (r.b - r.t) + "","" + x);"
                "            return true; }, IntPtr.Zero);"
                "        return sb.ToString();"
                "    }"
                "}"
                "'@"
                "$tmp = $OutFile + '.tmp'"
                "[MonDpi]::Run() | Set-Content -Path $tmp -Encoding ascii"
                "Move-Item -Path $tmp -Destination $OutFile -Force"
                ];
        end

        function scales = ReadDisplayScaleQuery(outFile, monitors)
            %The display scales (in the order of monitors) from the background query's answer, or [] if it isn't there or doesn't fit the screens.
            %The query lists the screens in its own order, so both lists
            %are put in order of position from the left, and matched by size

            scales = [];
            if ~isfile(outFile)
                return;
            end
            values = sscanf(char(join(string(readlines(outFile)), " ")), "%f,%f,%f,%f,%f", [5 Inf])';
            if size(values, 1) ~= size(monitors, 1)
                return;
            end
            [~, queryOrder] = sortrows(values(:, [1 2]));
            [~, matlabOrder] = sortrows(monitors(:, [1 2]));
            queried = values(queryOrder, :);
            ordered = monitors(matlabOrder, :);
            if ~isequal(queried(:, 3:4), ordered(:, 3:4))
                return;
            end
            scales = zeros(size(monitors, 1), 1);
            scales(matlabOrder) = queried(:, 5) / 96;
            scales(~isfinite(scales) | scales < 1) = 1;
        end

        function latex = ConvertToLaTeX(text, escapeSpecials)
            %Convert text for the LaTeX interpreter, one character at a time - shared by GreekToLaTeX and EscapeLaTeX.
            %Greek letters (and, when escaping, ^ ~ and \) become math
            %symbols, with neighbouring ones in one $...$ group - two groups
            %touching ("$$") would start display maths. When escaping,
            %_ % & # $ { } become their text-mode escapes. Done in one pass,
            %so nothing is escaped twice
            %
            %Inputs:
            %   text           - the text (string array, char or cellstr)
            %   escapeSpecials - true to escape LaTeX's special characters too
            %
            %Outputs:
            %   latex - the converted text (string, same size)

            persistent greek mathSpecials textSpecials
            if isempty(greek)
                %Lower case α-ω (U+03B1-U+03C9, including final sigma ς), the
                %variant forms, then capitals Α-Ω (U+0391-U+03A9, no U+03A2)
                lower = ["\alpha", "\beta", "\gamma", "\delta", "\varepsilon", "\zeta", "\eta", "\theta", "\iota", "\kappa", ...
                    "\lambda", "\mu", "\nu", "\xi", "o", "\pi", "\rho", "\varsigma", "\sigma", "\tau", "\upsilon", "\varphi", ...
                    "\chi", "\psi", "\omega"];
                upper = ["A", "B", "\Gamma", "\Delta", "E", "Z", "H", "\Theta", "I", "K", "\Lambda", "M", "N", "\Xi", "O", ...
                    "\Pi", "P", "\Sigma", "T", "\Upsilon", "\Phi", "X", "\Psi", "\Omega"];
                upperCodes = [913:929, 931:937];
                variants = dictionary(string(char([977, 981, 982, 1009, 1013, 181, 8486]')), ...
                    ["\vartheta"; "\phi"; "\varpi"; "\varrho"; "\epsilon"; "\mu"; "\Omega"]);   %ϑ ϕ ϖ ϱ ϵ, micro sign, ohm sign
                greek = dictionary([string(char((945:969)')); string(char(upperCodes'))], [lower'; upper']);
                greek(keys(variants)) = values(variants);

                %Escapes MATLAB's LaTeX interpreter draws as the character
                mathSpecials = dictionary(["^", "~", "\"], ["\hat{}", "\tilde{}", "\backslash"]);
                textSpecials = dictionary(["_", "%", "&", "#", "$", "{", "}"], ["\_", "\%", "{\&}", "\#", "\$", "\{", "\}"]);
            end

            latex = string(text);
            for i = 1:numel(latex)
                if ismissing(latex(i))
                    continue;
                end
                out = "";
                inMath = false;
                for c = char(latex(i))
                    ch = string(c);
                    if isKey(greek, ch) && startsWith(greek(ch), "\")
                        mathText = greek(ch);
                    elseif escapeSpecials && isKey(mathSpecials, ch)
                        mathText = mathSpecials(ch);
                    else
                        mathText = "";
                    end

                    if strlength(mathText) > 0
                        if ~inMath
                            out = out + "$";
                            inMath = true;
                        end
                        out = out + mathText;
                        continue;
                    end

                    if inMath
                        out = out + "$";
                        inMath = false;
                    end
                    if isKey(greek, ch)
                        out = out + greek(ch);              %A capital that looks like a Latin letter
                    elseif escapeSpecials && isKey(textSpecials, ch)
                        out = out + textSpecials(ch);
                    else
                        out = out + ch;
                    end
                end
                if inMath
                    out = out + "$";
                end
                latex(i) = out;
            end
        end

        function fig = FindUIFigure(owner)
            %The uifigure holding owner - a figure, a component in one, or an App Designer app's window - or [] if none showing.

            fig = [];
            if isempty(owner) || (isobject(owner) && ~all(isvalid(owner)))
                return;
            end

            if isgraphics(owner)
                fig = ancestor(owner, "figure");
            elseif isobject(owner)
                %An App Designer app: its window is one of its properties
                for name = string(properties(owner))'
                    value = owner.(name);
                    if isa(value, "matlab.ui.Figure") && isscalar(value) && isvalid(value)
                        fig = value;
                        break;
                    end
                end
            end

            %uialert needs a uifigure, still open and showing
            if isempty(fig) || ~isvalid(fig) || ~matlab.ui.internal.isUIFigure(fig) || fig.Visible ~= "on"
                fig = [];
            end
        end

    end
end
