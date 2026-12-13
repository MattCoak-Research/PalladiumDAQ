classdef test_PlotterPanel < matlab.unittest.TestCase
    %TEST_PLOTTERPANEL Tests that a plotter's x and y selections follow their column names when the list of columns changes, and that one failing plotter does not stop the others updating
    %The panel's selections are private, so these read them with struct();
    %what matters is which data column each plotter takes, and whether it
    %draws any points

    %% Methods (TestMethodSetup)
    methods (TestMethodSetup)
        function silenceStructWarning(testCase)
            warning("off", "MATLAB:structOnObject");
            testCase.addTeardown(@() warning("on", "MATLAB:structOnObject"));
        end
    end

    %% Methods (Test)
    methods (Test)
        function ColumnRemovedBeforeASelectionMovesItTest(testCase)
            %Removing a column ahead of the selected one used to leave its old position, plotting a different column
            [controller, plotters] = testCase.makePlotters(1, ["Time", "A", "B", "C"]);
            plotters{1}.SetXAxisVariable("Time");
            plotters{1}.SetYAxisVariable(1, "C");

            controller.UpdatePlotVariableNames(["Time", "B", "C"]);

            state = struct(plotters{1});
            testCase.verifyEqual(state.SelectedYAxisStrings(1), "C");
            testCase.verifyEqual(state.SelectedYAxisIndices(1), 3);
            testCase.verifyEqual(state.SelectedXAxisIndex, 1);
        end

        function ColumnsReorderedFollowTheirNamesTest(testCase)
            [controller, plotters] = testCase.makePlotters(1, ["Time", "A", "B"]);
            plotters{1}.SetXAxisVariable("Time");
            plotters{1}.SetYAxisVariable(1, "A");
            plotters{1}.SetYAxisVariable(2, "B");

            controller.UpdatePlotVariableNames(["B", "A", "Time"]);

            state = struct(plotters{1});
            testCase.verifyEqual(state.SelectedXAxisIndex, 3);
            testCase.verifyEqual(state.SelectedYAxisIndices(1:2), [2; 1]);
        end

        function LastColumnRemovedClearsTheSelectionTest(testCase)
            %A selection past the end of the columns used to be cleared quietly, with its drop-down still showing the name
            [controller, plotters] = testCase.makePlotters(1, ["Time", "A", "B"]);
            plotters{1}.SetXAxisVariable("Time");
            plotters{1}.SetYAxisVariable(1, "B");

            evalc("controller.UpdatePlotVariableNames([""Time"", ""A""]);");

            state = struct(plotters{1});
            testCase.verifyEqual(state.SelectedYAxisStrings(1), "");
            testCase.verifyEqual(state.SelectedYAxisIndices(1), 0);
            testCase.verifyEqual(string(state.YAxisDropDown_1.Value), string(state.EmptyAxisOptionString), "The drop-down shows nothing selected");
        end

        function RenamedColumnIsClearedTest(testCase)
            [controller, plotters] = testCase.makePlotters(1, ["Time", "Field (T)", "Current (A)"]);
            plotters{1}.SetXAxisVariable("Time");
            plotters{1}.SetYAxisVariable(1, "Field (T)");

            evalc("controller.UpdatePlotVariableNames([""Time"", ""Field (Current Leads) (T)"", ""Current (A)""]);");

            state = struct(plotters{1});
            testCase.verifyEqual(state.SelectedYAxisIndices(1), 0, "A renamed column is not silently replaced by another");
        end

        function XAxisFollowsItsNameTest(testCase)
            [controller, plotters] = testCase.makePlotters(1, ["A", "Time", "B"]);
            plotters{1}.SetXAxisVariable("Time");

            controller.UpdatePlotVariableNames(["Time", "B", "A"]);

            testCase.verifyEqual(struct(plotters{1}).SelectedXAxisIndex, 1);
        end

        function SelectionsStillPlotAfterTheColumnsChangeTest(testCase)
            %The end-to-end version: the panel that selected the last column kept plotting it when a column before it was removed
            [controller, plotters] = testCase.makePlotters(2, ["Time", "A", "B", "C"]);
            for i = 1:2
                plotters{i}.SetXAxisVariable("Time");
            end
            plotters{1}.SetYAxisVariable(1, "B");
            plotters{2}.SetYAxisVariable(1, "C");

            controller.UpdatePlotVariableNames(["Time", "B", "C"]);
            controller.ClearPlots();
            table = zeros(0, 3);
            for k = 1:5
                row = [k, 10 * k, 100 * k];
                table(end+1, :) = row; %#ok<AGROW>
                controller.PlotData(row, table);
            end

            testCase.verifyEqual(testCase.pointsPlotted(plotters{1}), 5);
            testCase.verifyEqual(testCase.pointsPlotted(plotters{2}), 5);
        end

        function OneFailingPlotterDoesNotStopTheOthersTest(testCase)
            %The first plotter selects column 4, which the short data row doesn't have, so it errors; the second must still update
            [controller, plotters] = testCase.makePlotters(2, ["Time", "A", "B", "C"]);
            for i = 1:2
                plotters{i}.SetXAxisVariable("Time");
            end
            plotters{1}.SetYAxisVariable(1, "C");
            plotters{2}.SetYAxisVariable(1, "A");
            controller.ClearPlots();

            table = zeros(0, 3);
            for k = 1:3
                row = [k, 10 * k, 100 * k];     %Three columns, though four were announced
                table(end+1, :) = row; %#ok<AGROW>
                evalc("controller.PlotData(row, table);");
            end

            testCase.verifyEqual(testCase.pointsPlotted(plotters{1}), 0, "The failing plotter plots nothing");
            testCase.verifyEqual(testCase.pointsPlotted(plotters{2}), 3, "The plotter after it keeps updating");
        end
        function OneSeriesIsTitledWithItsColumnNameTest(testCase)
            %So the plot can be read at a glance - the drop-down cuts long names off
            [controller, plotters] = testCase.makePlotters(1, ["Time", "Sample_Temperature (K)", "B"]);
            plotters{1}.SetXAxisVariable("Time");
            plotters{1}.SetYAxisVariable(1, "Sample_Temperature (K)");

            testCase.plotRows(controller, 3, 3);

            title = struct(plotters{1}).UIAxes.Title;
            testCase.verifyEqual(string(title.String), Palladium.Utilities.GUIUtils.EscapeLaTeX("Sample_Temperature (K)"));
            testCase.verifyEqual(title.FontSize, 14);
        end

        function TitleIsClearedWhenMoreOrFewerThanOneSeriesTest(testCase)
            [controller, plotters] = testCase.makePlotters(1, ["Time", "A", "B"]);
            plotters{1}.SetXAxisVariable("Time");
            plotters{1}.SetYAxisVariable(1, "A");
            testCase.plotRows(controller, 3, 3);
            axes = struct(plotters{1}).UIAxes;
            testCase.assertNotEmpty(char(string(axes.Title.String)));

            plotters{1}.SetYAxisVariable(2, "B");
            testCase.plotRows(controller, 3, 3);
            testCase.verifyEmpty(char(string(axes.Title.String)), "No title with two series");

            plotters{1}.SetYAxisVariable(2, "<None>");
            plotters{1}.SetYAxisVariable(1, "<None>");
            testCase.plotRows(controller, 3, 3);
            testCase.verifyEmpty(char(string(axes.Title.String)), "No title with none");
        end
    end

    %% Methods (Private)
    methods (Access = private)
        function plotRows(~, controller, numCols, numRows)
            %Plot a few rows of data, which redraws the plotters (as the first plot after a selection change does)
            controller.ClearPlots();
            table = zeros(0, numCols);
            for k = 1:numRows
                row = k * ones(1, numCols);
                table(end+1, :) = row; %#ok<AGROW>
                evalc("controller.PlotData(row, table);");
            end
        end

        function [controller, plotters] = makePlotters(testCase, number, headers)
            %A PlottingController with this many plotters in a grid, registered with these column headers.
            settings.Colours = [1 0 0, 0 0 1, 0 0.6 0, 1 0 1];
            settings.FontSize = 12;
            settings.LineStyles = ["None", "None", "None", "None"];
            settings.LineWidth = 1;
            settings.MarkerSize = 6;
            settings.Markers = ["o", "o", "+", "*"];
            settings.ShowLegends = true;

            controller = Palladium.Core.PlottingController();
            controller.PlotterSettings = settings;

            fig = uifigure(Visible="off");
            testCase.addTeardown(@() delete(fig));
            grid = uigridlayout(fig, [number 1]);

            plotters = cell(1, number);
            for i = 1:number
                plotters{i} = controller.CreateNewPlotter(grid, "Medium");
                controller.RegisterPlotterObject(plotters{i}, headers);
            end
        end

        function n = pointsPlotted(~, plotter)
            %Number of points on the plotter's lines.
            lines = struct(plotter).DataLines;
            n = 0;
            for k = 1:numel(lines)
                if isgraphics(lines(k))
                    [x, ~] = getpoints(lines(k));
                    n = n + numel(x);
                end
            end
        end
    end
end
