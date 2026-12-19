classdef PlotterDebugDump
    %PlotterDebugDump - TEMPORARY debugging aid: write everything known about the plotters to a text file.
    %Added to track down a plotter that is occasionally unresponsive after a
    %new plotting window is opened (suspected: a plotter's components were
    %not fully created when it was set up). It is run by the Plotter Debug
    %button in the Settings window, and is to be removed (with that button
    %and Controller.SavePlotterDebugDump) once the problem is fixed.
    %
    %The file has: the programme's state, the plotting windows and tabs, for
    %every plotter panel that exists - registered with the plotting
    %controller or not - its selections, drop-downs, axes, plot lines and the
    %figure it is in, and the Preset (as Save Preset writes it). Each part is
    %read separately, so a failure in one is written into the file and the
    %rest still appear.

    methods (Static, Access = public)

        function Write(filePath, controller, registeredPlotters, view)
            %Write the debug dump to a text file.
            %
            %Inputs:
            %   filePath           - the file to write
            %   controller         - the Palladium.Core.Controller
            %   registeredPlotters - the plotters the plotting controller updates each tick (its Plotters list, a cell array)
            %   view               - the main GUI, or [] for none

            warnState = warning("off", "MATLAB:structOnObject");
            warnCleanup = onCleanup(@() warning(warnState));

            lines = "PLOTTER DEBUG DUMP - " + string(datetime("now", Format = "yyyy-MM-dd HH:mm:ss.SSS"));
            lines = Palladium.Utilities.PlotterDebugDump.Section(lines, "Programme", @() Palladium.Utilities.PlotterDebugDump.ProgrammeLines(controller));
            lines = Palladium.Utilities.PlotterDebugDump.Section(lines, "Plotting windows and tabs", @() Palladium.Utilities.PlotterDebugDump.WindowLines(view));
            lines = Palladium.Utilities.PlotterDebugDump.Section(lines, "Plotters (all that exist)", @() Palladium.Utilities.PlotterDebugDump.AllPlotterLines(registeredPlotters));
            lines = Palladium.Utilities.PlotterDebugDump.Section(lines, "Preset (as Save Preset writes it)", @() Palladium.Utilities.PlotterDebugDump.PresetLines(controller, view));

            folder = fileparts(filePath);
            if strlength(folder) > 0 && ~isfolder(folder)
                mkdir(folder);
            end
            fid = fopen(filePath, "w", "n", "UTF-8");
            if fid == -1
                error("PlotterDebugDump:FileOpen", "%s", "Unable to open " + string(filePath) + " for writing");
            end
            fileCleanup = onCleanup(@() fclose(fid));
            fwrite(fid, char(strjoin(lines, newline) + newline), "char");
        end

    end

    methods (Static, Access = private)

        function lines = AllPlotterLines(registeredPlotters)
            %Every plotter panel that exists, in any figure
            lines = strings(0, 1);
            allPlotters = findall(0, "-isa", "Palladium.Components.PlotterPanel");
            allPlotters = allPlotters(:)';
            lines(end+1, 1) = "plotter panels found in any figure: " + numel(allPlotters);
            lines(end+1, 1) = "plotters registered with the plotting controller: " + numel(registeredPlotters) + " (still valid: " + nnz(cellfun(@isvalid, registeredPlotters)) + ")";

            for i = 1 : numel(allPlotters)
                isRegistered = any(cellfun(@(r) isvalid(r) && r == allPlotters(i), registeredPlotters));
                lines = [lines; Palladium.Utilities.PlotterDebugDump.OnePlotterSafe(allPlotters(i), i, isRegistered)]; %#ok<AGROW>
            end

            for i = 1 : numel(registeredPlotters)
                r = registeredPlotters{i};
                if isvalid(r) && ~any(allPlotters == r)
                    lines(end+1, 1) = "NOTE: registered plotter " + i + " is valid but was not found in any figure"; %#ok<AGROW>
                end
            end
        end

        function lines = AxisLines(ax, indent)
            %The state of a UIAxes
            kv = @(n, v) indent + n + ": " + Palladium.Utilities.PlotterDebugDump.Text(v);
            lines = strings(0, 1);
            lines(end+1, 1) = kv("valid", isvalid(ax));
            lines(end+1, 1) = kv("Visible", ax.Visible);
            lines(end+1, 1) = kv("Position (px)", ax.Position);
            lines(end+1, 1) = kv("number of YAxis", numel(ax.YAxis));
            lines(end+1, 1) = kv("XLim", ax.XLim);
            lines(end+1, 1) = kv("YLim", ax.YLim);
            lines(end+1, 1) = kv("XLabel", ax.XLabel.String);
            lines(end+1, 1) = kv("SortMethod", ax.SortMethod);
            lines(end+1, 1) = kv("ContextMenu set", ~isempty(ax.ContextMenu));
            kids = ax.Children;
            kidClasses = strings(1, 0);
            if ~isempty(kids)
                kidClasses = string(arrayfun(@class, kids, UniformOutput = false))';
            end
            lines(end+1, 1) = kv("children", numel(kids) + ": " + strjoin(kidClasses, ", "));
        end

        function lines = DataLineLines(s, indent)
            %The state of a plotter's data lines (s is struct(plotter))
            lines = strings(0, 1);
            dataLines = s.DataLines;
            for i = 1 : min(4, numel(dataLines))     %A fresh plotter has a 4x4 placeholder array, only the first 4 are used
                dl = dataLines(i);
                if isempty(dl) || ~isgraphics(dl)
                    lines(end+1, 1) = indent + "DataLines(" + i + "): not a graphics object (" + class(dl) + ")"; %#ok<AGROW>
                else
                    [x, y] = getpoints(dl);
                    lastPoint = "none";
                    if ~isempty(x)
                        lastPoint = "(" + x(end) + ", " + y(end) + ")";
                    end
                    lines(end+1, 1) = indent + "DataLines(" + i + "): animatedline, " + numel(x) + " points, last " + lastPoint + ", Visible=" + string(dl.Visible); %#ok<AGROW>
                end
            end
        end

        function DeleteIfExists(file)
            %Delete a file if it exists
            if isfile(file)
                delete(file);
            end
        end

        function line = DropDownLine(dd, name, indent)
            %The state of a drop-down, as one line
            line = indent + name + ": valid=" + isvalid(dd) + " Enable=" + string(dd.Enable) + " Visible=" + string(dd.Visible) ...
                + " Value='" + string(dd.Value) + "' items=" + numel(dd.Items) ...
                + " ValueChangedFcn set=" + ~isempty(dd.ValueChangedFcn) + " Position=" + Palladium.Utilities.PlotterDebugDump.Text(dd.Position);
        end

        function lines = OnePlotter(p, index, isRegistered)
            %Everything about one plotter panel
            s = struct(p);
            ind = "    ";
            kv = @(n, v) ind + n + ": " + Palladium.Utilities.PlotterDebugDump.Text(v);

            lines = strings(0, 1);
            lines(end+1, 1) = "";
            lines(end+1, 1) = "--- Plotter " + index + " ---";
            lines(end+1, 1) = kv("registered with the plotting controller", isRegistered);
            lines(end+1, 1) = kv("valid / BeingDeleted", [string(isvalid(p)), string(p.BeingDeleted)]);

            fig = ancestor(p, "figure");
            if isempty(fig)
                lines(end+1, 1) = kv("figure", "none");
            else
                lines(end+1, 1) = kv("figure", string(fig.Name) + " (Visible=" + string(fig.Visible) + ", Position " + Palladium.Utilities.PlotterDebugDump.Text(fig.Position) + ")");
            end

            try
                lines(end+1, 1) = kv("Layout row, column", [p.Layout.Row, p.Layout.Column]);
            catch
                lines(end+1, 1) = kv("Layout row, column", "unreadable");
            end
            lines(end+1, 1) = kv("Position (px)", p.Position);

            lines(end+1, 1) = kv("SelectedXAxisIndex, String", [string(s.SelectedXAxisIndex), s.SelectedXAxisString]);
            lines(end+1, 1) = kv("SelectedYAxisIndices", s.SelectedYAxisIndices');
            lines(end+1, 1) = kv("SelectedYAxisStrings", s.SelectedYAxisStrings');
            lines(end+1, 1) = kv("PlotRefreshNeeded", s.PlotRefreshNeeded);
            lines(end+1, 1) = kv("XAxisIsTime, StartTimeMins", [string(s.XAxisIsTime), string(s.StartTimeMins)]);
            lines(end+1, 1) = kv("PlotOnRHS", s.PlotOnRHS');
            lines(end+1, 1) = kv("default axes still waiting to be applied (X, Y1-4)", {s.DefaultXAxis, s.DefaultYAxis1, s.DefaultYAxis2, s.DefaultYAxis3, s.DefaultYAxis4});
            lines(end+1, 1) = kv("FontSize, LineWidth, MarkerSize, ShowLegends", [string(p.FontSize), string(p.LineWidth), string(p.MarkerSize), string(p.ShowLegends)]);

            lines(end+1, 1) = ind + "Drop-downs:";
            lines(end+1, 1) = Palladium.Utilities.PlotterDebugDump.DropDownLine(s.XAxisDropDown, "X", ind + "  ");
            names = ["YAxisDropDown_1", "YAxisDropDown_2", "YAxisDropDown_3", "YAxisDropDown_4"];
            for k = 1 : 4
                lines(end+1, 1) = Palladium.Utilities.PlotterDebugDump.DropDownLine(s.(names(k)), "Y" + k, ind + "  "); %#ok<AGROW>
            end

            lines(end+1, 1) = ind + "Other components:";
            others = ["CopyPlotButton", "SavePlotButton", "LogxCheckBox", "LogyCheckBox", "xMinEditField", "xMaxEditField", "yMinEditField", "yMaxEditField", ...
                "AxesToggleButton_1", "AxesToggleButton_2", "AxesToggleButton_3", "AxesToggleButton_4", "GridLayout", "GridLayout2", "GridLayout3"];
            for name = others
                if isfield(s, name)
                    comp = s.(name);
                    enable = "n/a";
                    if isprop(comp, "Enable")
                        enable = string(comp.Enable);
                    end
                    lines(end+1, 1) = ind + "  " + name + ": valid=" + isvalid(comp) + " Enable=" + enable; %#ok<AGROW>
                else
                    lines(end+1, 1) = ind + "  " + name + ": MISSING"; %#ok<AGROW>
                end
            end

            lines(end+1, 1) = ind + "Data lines:";
            lines = [lines; Palladium.Utilities.PlotterDebugDump.DataLineLines(s, ind + "  ")];
            lines(end+1, 1) = ind + "Axes:";
            lines = [lines; Palladium.Utilities.PlotterDebugDump.AxisLines(s.UIAxes, ind + "  ")];
        end

        function lines = OnePlotterSafe(p, index, isRegistered)
            %OnePlotter, with any error written into the dump instead of stopping it
            try
                lines = Palladium.Utilities.PlotterDebugDump.OnePlotter(p, index, isRegistered);
            catch err
                lines = ["", "--- Plotter " + index + " ---"; "    COULD NOT BE READ: " + string(err.message) + " (" + string(err.stack(1).name) + " line " + err.stack(1).line + ")"];
            end
        end

        function lines = PresetLines(controller, view)
            %The preset, as Save Preset writes it
            tmp = string(tempname()) + ".json";
            cleanup = onCleanup(@() Palladium.Utilities.PlotterDebugDump.DeleteIfExists(tmp));
            Palladium.Utilities.PluginLoading.SavePresetToJson(controller, controller.InstrumentController, view, tmp);
            lines = splitlines(string(fileread(tmp)));
        end

        function lines = ProgrammeLines(controller)
            %General state: versions, timing, data
            kv = @(n, v) n + ": " + Palladium.Utilities.PlotterDebugDump.Text(v);
            lines = strings(0, 1);
            lines(end+1, 1) = kv("MATLAB", string(version));
            lines(end+1, 1) = kv("computer", string(computer));
            lines(end+1, 1) = kv("cores", feature("numcores"));
            try
                [~, sys] = memory;
                lines(end+1, 1) = kv("physical memory available (GB)", sys.PhysicalMemory.Available / 1e9);
            catch
                %Not available on this system
            end
            try
                lines(end+1, 1) = kv("graphics", string(evalc("opengl info")));
            catch
                %Not available in this version
            end
            lines(end+1, 1) = kv("timing loop state", string(controller.TimingLoopController.State));
            lines(end+1, 1) = kv("target update time (s)", controller.TimingLoopController.TargetUpdateTime);
            lines(end+1, 1) = kv("number of data columns", numel(controller.Headers));
            lines(end+1, 1) = kv("data columns", string(controller.Headers));
            lines(end+1, 1) = kv("data rows so far", size(controller.DataTable, 1));

            instList = controller.InstrumentController.GetInstruments();
            if ~iscell(instList)
                instList = num2cell(instList);
            end
            lines(end+1, 1) = kv("instruments", cellfun(@(i) string(i.Name), instList));

            %How responsive is the GUI right now?
            t = tic;
            drawnow;
            lines(end+1, 1) = kv("drawnow time (s)", toc(t));
        end

        function lines = Section(lines, title, fcn)
            %Add a titled section to the dump, from fcn() - an error becomes a line in the dump
            lines = [lines; ""; "==================== " + title + " ===================="];
            try
                lines = [lines; fcn()];
            catch err
                lines = [lines; "THIS SECTION FAILED: " + string(err.message)];
                for k = 1 : min(3, numel(err.stack))
                    lines = [lines; "    in " + string(err.stack(k).name) + " line " + err.stack(k).line]; %#ok<AGROW>
                end
            end
        end

        function text = Text(value)
            %A value as one line of text
            if iscell(value)
                parts = cellfun(@(v) Palladium.Utilities.PlotterDebugDump.Text(v), value);
                text = "{" + strjoin(parts, " | ") + "}";
            elseif isempty(value)
                text = "[] (" + class(value) + ")";
            elseif isstring(value) || ischar(value) || iscategorical(value) || isnumeric(value) || islogical(value)
                text = strjoin(string(value(:))', ", ");
            else
                text = "<" + class(value) + ">";
            end
        end

        function lines = WindowLines(view)
            %The plotting windows and tabs the GUI has
            lines = strings(0, 1);
            if isempty(view)
                lines = "no GUI";
                return;
            end

            [tabs, wins] = view.GetPlottingWindowsAndTabs();
            lines(end+1, 1) = "plotting tabs: " + numel(tabs) + ", plotting windows: " + numel(wins);
            items = [tabs(:); wins(:)];
            kinds = [repmat("tab", numel(tabs), 1); repmat("window", numel(wins), 1)];
            for i = 1 : numel(items)
                item = items{i};
                if ~isvalid(item)
                    lines(end+1, 1) = kinds(i) + " " + i + ": deleted"; %#ok<AGROW>
                    continue;
                end
                nPlotters = numel(findobj(item, "-isa", "Palladium.Components.PlotterPanel"));
                lines(end+1, 1) = kinds(i) + " " + i + ": " + string(item.Type) + ", plotter panels inside: " + nPlotters; %#ok<AGROW>
            end
        end

    end
end
