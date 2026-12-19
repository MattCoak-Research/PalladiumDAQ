classdef test_InstrumentOptionsPanel < matlab.unittest.TestCase
    %TEST_INSTRUMENTOPTIONSPANEL Tests the panel's area for an instrument's own setup controls: there only when the instrument adds some, and the settings shrink to make room
    %The panel's own components are private, so they are reached through the
    %panel the instrument is handed (SetupControlsInstrument keeps it)

    %% Methods (TestClassSetup)
    methods (TestClassSetup)
        function pathSetup(testCase)
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(fullfile(fileparts(mfilename("fullpath")), "..", "data", "Instrument Testing")));
        end
    end

    %% Methods (Test)
    methods (Test)
        function NoSetupControlsLeavesNoAreaTest(testCase)
            panel = testCase.makePanel();
            instr = InstrumentTestingInstruments.SetupControlsInstrument();
            instr.SetupHeight = 0;

            panel.OpenInstrument(instr);

            testCase.verifyFalse(isvalid(instr.SetupParent), "No area is left behind");
            testCase.verifyNumElements(instr.SetupGrid.RowHeight, 4, "The designed layout, without the area's row");
        end

        function SetupControlsGetAnAreaTest(testCase)
            panel = testCase.makePanel();
            instr = InstrumentTestingInstruments.SetupControlsInstrument();

            panel.OpenInstrument(instr);

            testCase.verifyNumElements(instr.SetupGrid.RowHeight, 5, "A row for the area");
            testCase.verifyEqual(testCase.areaHeight(instr), 70, "Room made");
            testCase.verifySize(instr.SetupParent.Children, [1 1]);
            first = instr.SetupParent;

            %Drawn again (e.g. a setting changed): rebuilt, not added to
            panel.OpenInstrument(instr);
            testCase.verifyFalse(isvalid(first), "The old area is replaced");
            testCase.verifySize(instr.SetupParent.Children, [1 1]);
            grid = instr.SetupGrid;

            %Another instrument with none: the area goes again
            panel.OpenInstrument(Palladium.Instruments.Keithley2000());
            testCase.verifyFalse(isvalid(instr.SetupParent));
            testCase.verifyNumElements(grid.RowHeight, 4);
        end

        function LockingDisablesTheSetupControlsTest(testCase)
            panel = testCase.makePanel();
            instr = InstrumentTestingInstruments.SetupControlsInstrument();
            panel.OpenInstrument(instr);

            panel.LockInput();
            testCase.verifyEqual(instr.SetupParent.Enable, matlab.lang.OnOffSwitchState.off);

            panel.UnlockInput();
            testCase.verifyEqual(instr.SetupParent.Enable, matlab.lang.OnOffSwitchState.on);
        end

        function PropertyChangeUpdatesTheWidgetsWithoutRebuildingThemTest(testCase)
            %A rebuild is slow and deletes the edit field being typed into, losing its focus and text
            panel = testCase.makePanel();
            instr = InstrumentTestingInstruments.SetupControlsInstrument();
            panel.OpenInstrument(instr);
            ps = testCase.panelState(panel);
            nameField = ps.Widgets.Name.Edit;
            otherField = ps.Widgets.Connection_Type.Edit;

            instr.Name = "Renamed";     %As if set from another widget's callback, or from a script

            ps = testCase.panelState(panel);
            testCase.verifyTrue(isvalid(nameField), "The widgets are kept");
            testCase.verifyTrue(isvalid(otherField));
            testCase.verifyEqual(ps.Widgets.Name.Edit, nameField);
            testCase.verifyEqual(string(nameField.Value), "Renamed", "and show the new value");
        end

        function EditingOneWidgetLeavesTheOthersBeingTypedIntoTest(testCase)
            panel = testCase.makePanel();
            instr = InstrumentTestingInstruments.SetupControlsInstrument();
            panel.OpenInstrument(instr);
            ps = testCase.panelState(panel);
            names = string(fieldnames(ps.Widgets))';
            textProps = names(cellfun(@(n) isa(ps.Widgets.(n).Edit, "matlab.ui.control.EditField"), names));
            testCase.assertNotEmpty(textProps);
            widgets = cellfun(@(n) ps.Widgets.(n).Edit, cellstr(names), UniformOutput=false);

            field = ps.Widgets.(textProps(1)).Edit;
            field.Value = "Typed";
            field.ValueChangedFcn(field, []);        %As the GUI does

            ps = testCase.panelState(panel);
            for i = 1 : numel(names)
                testCase.verifyEqual(ps.Widgets.(names(i)).Edit, widgets{i}, "Widget " + names(i) + " is the same object");
            end
            testCase.verifyEqual(string(instr.(textProps(1))), "Typed");
        end

        function ChangingTheConnectionTypeRebuildsThePanelTest(testCase)
            %The properties shown depend on it (IP address for Ethernet, GPIB address for GPIB...)
            panel = testCase.makePanel();
            instr = InstrumentTestingInstruments.SetupControlsInstrument();
            types = instr.GetSupportedConnectionTypes();
            instr.Connection_Type = types(1);
            panel.OpenInstrument(instr);
            before = string(Palladium.Utilities.GUIUtils.ComputePropertyList(instr, true))';
            nextType = [];
            for type = types(2:end)'
                instr.Connection_Type = type;
                if ~isequal(string(Palladium.Utilities.GUIUtils.ComputePropertyList(instr, true))', before)
                    nextType = type;
                    break;
                end
            end
            testCase.assumeNotEmpty(nextType, "No supported connection type shows different properties");

            after = string(fieldnames(testCase.panelState(panel).Widgets))';
            testCase.verifyNotEqual(after, before, "A different set of properties is shown");
            testCase.verifyEqual(after, string(Palladium.Utilities.GUIUtils.ComputePropertyList(instr, true))');
        end

        function TooltipsComeFromThePropertyDescriptionsTest(testCase)
            panel = testCase.makePanel();
            instr = InstrumentTestingInstruments.SetupControlsInstrument();
            panel.OpenInstrument(instr);
            ps = testCase.panelState(panel);
            helpText = strtrim(string(help(string(class(instr)) + ".Name")));
            tooltip = string(ps.Widgets.Name.Edit.Tooltip);
            testCase.verifyNotEmpty(char(tooltip));
            testCase.verifyTrue(startsWith(helpText, tooltip), "The text help() gives (which adds a note when the property is inherited)");
        end

        function UnusableHeightLeavesNoAreaTest(testCase)
            %A height of zero or less means no area
            panel = testCase.makePanel();
            instr = InstrumentTestingInstruments.SetupControlsInstrument();
            instr.SetupHeight = -1;     %Not an error itself - an unusable height means no area
            panel.OpenInstrument(instr);
            testCase.verifyFalse(isvalid(instr.SetupParent));
            testCase.verifyNumElements(instr.SetupGrid.RowHeight, 4);
        end
    end

    %% Methods (Private)
    methods (Access = private)
        function panel = makePanel(testCase)
            fig = uifigure("Visible", "off");
            testCase.addTeardown(@() delete(fig));
            panel = Palladium.Components.InstrumentOptionsPanel(fig);
            panel.UnlockInput();
        end

        function ps = panelState(~, panel)
            %The panel's private properties, read with struct
            warnState = warning("off", "MATLAB:structOnObject");
            ps = struct(panel);
            warning(warnState);
        end

        function height = areaHeight(~, instr)
            %The height of the setup controls area's row in the panel's layout
            area = instr.SetupParent;
            height = area.Parent.RowHeight{area.Layout.Row};
        end
    end
end
