@testable import AppBundle
import AppKit
import Combine
import Common
import Foundation
import XCTest

/// Logic behind the settings surface that is useful to assert without UI automation: navigation
/// metadata, editor behavior, key notation, tray identity, branding, and the deployment floor.
@MainActor
final class UISettingsTest: XCTestCase {
    // MARK: - Pane navigation

    func testSettingsPaneMetadataIsCompleteAndStable() {
        let panes = ConfigurationWindow.SettingsPane.allCases
        XCTAssertEqual(panes.map(\.rawValue), [
            "general", "gaps", "keys", "monitors", "events", "windowRules", "rawToml",
        ])
        XCTAssertEqual(panes.map(\.title), [
            "General", "Gaps", "Keys", "Monitors", "Events", "Window Rules", "Raw TOML",
        ])
        XCTAssertTrue(panes.allSatisfy { !$0.symbol.isEmpty })
        XCTAssertEqual(Set(panes.map(\.symbol)).count, panes.count)
        for pane in panes {
            // A misspelled or too-new SF Symbol renders a blank toolbar icon, silently. This can
            // only catch a deployment-floor violation when run on the floor OS, but it catches a
            // bad name everywhere.
            XCTAssertNotNil(
                NSImage(systemSymbolName: pane.symbol, accessibilityDescription: nil),
                "\(pane.rawValue) pane symbol \"\(pane.symbol)\" is not a resolvable SF Symbol on this OS",
            )
        }
    }

    // MARK: - Key recorder

    /// Every Swift file of the settings UI. Asserts non-empty, so a wrong path cannot make the
    /// source-text invariants below pass vacuously.
    private func uiSources() throws -> [URL] {
        let directory = projectRoot.appending(path: "Sources/AppBundle/ui")
        let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" } ?? []
        XCTAssertFalse(files.isEmpty, "no UI sources found at \(directory.path)")
        return files
    }

    /// `ignoringModifiers` defaults to `chars`, but a real event differs: Shift still applies to
    /// `charactersIgnoringModifiers`, which is how passing one string for both hid the Shift-digit bug.
    private func keyEvent(
        _ chars: String,
        keyCode: UInt16,
        _ flags: NSEvent.ModifierFlags = [],
        ignoringModifiers: String? = nil,
    ) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: flags,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: chars,
            charactersIgnoringModifiers: ignoringModifiers ?? chars,
            isARepeat: false,
            keyCode: keyCode,
        ).orDie("NSEvent.keyEvent returned nil")
    }

    /// The stock config binds `alt-shift-semicolon`, and `mod` generates `<mod>-shift-<digit>`:
    /// the recorder named keys from characters, got `!` and `:`, and recorded nothing.
    func testRecorderNamesShiftedKeysFromTheKeyCode() {
        assertEquals(KeyNotation.from(event: keyEvent("!", keyCode: 18, [.option, .shift], ignoringModifiers: "!")), "alt-shift-1")
        assertEquals(KeyNotation.from(event: keyEvent(":", keyCode: 41, [.option, .shift], ignoringModifiers: ":")), "alt-shift-semicolon")
        assertEquals(KeyNotation.from(event: keyEvent("", keyCode: 122)), "f1")
        // A German layout's ö sits on the semicolon key; the parser has no `ö`.
        assertEquals(KeyNotation.from(event: keyEvent("ö", keyCode: 41, [.option])), "alt-semicolon")
    }

    func testRecorderFollowsTheKeyMapping() {
        let dvorak = KeyMapping(preset: .dvorak)
        // The physical R key types p on Dvorak, and the Dvorak preset maps `p` to it.
        assertEquals(KeyNotation.from(event: keyEvent("r", keyCode: 15, [.option]), keys: dvorak), "alt-p")
        // A custom alias for a key the preset already names does not replace the preset's name.
        let aliased = KeyMapping(rawKeyNotationToKeyCode: ["aaa": .semicolon])
        assertEquals(KeyNotation.from(event: keyEvent(";", keyCode: 41), keys: aliased), "semicolon")
        // A custom notation is used when it is the only name.
        let renamed = KeyMapping(rawKeyNotationToKeyCode: ["h": .j])
        assertNil(KeyNotation.from(event: keyEvent("h", keyCode: 4), keys: renamed))
        assertEquals(KeyNotation.from(event: keyEvent("j", keyCode: 38), keys: renamed), "j")
    }

    /// Focus alone must not arm: a keyboard user who tabbed onto a row recorder and pressed Tab
    /// re-keyed that binding to `tab`, which in `main` mode took Tab away from every app.
    func testRecorderArmsOnlyOnAnExplicitAction() {
        let recorder = RecorderView(frame: .zero)
        // An unarmed key goes up the chain; with nothing above, AppKit would beep.
        let sink = KeySink()
        recorder.nextResponder = sink
        var captured: [String] = []
        recorder.onCapture = { captured.append($0) }
        XCTAssertTrue(recorder.becomeFirstResponder())
        XCTAssertFalse(recorder.isArmed)
        recorder.keyDown(with: keyEvent("\t", keyCode: 48))
        XCTAssertEqual(captured, [])
        XCTAssertFalse(recorder.isArmed)
        XCTAssertEqual(sink.passedOn, [48], "Tab goes on up the chain, so it still moves focus")

        recorder.keyDown(with: keyEvent(" ", keyCode: 49))
        XCTAssertTrue(recorder.isArmed)
        XCTAssertEqual(captured, [], "the Space that arms is not recorded")
        // Once armed, Tab is recorded like any other key.
        recorder.keyDown(with: keyEvent("\t", keyCode: 48))
        XCTAssertEqual(captured, ["tab"])

        let clicked = RecorderView(frame: .zero)
        let click = NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1,
        ).orDie("NSEvent.mouseEvent returned nil")
        clicked.mouseDown(with: click)
        XCTAssertTrue(clicked.isArmed)
        _ = clicked.resignFirstResponder()
        XCTAssertFalse(clicked.isArmed)
        XCTAssertTrue(clicked.accessibilityPerformPress())
        XCTAssertTrue(clicked.isArmed)
        XCTAssertEqual(clicked.accessibilityRole(), .button)
    }

    /// A click on blank background takes no focus, so an armed recorder used to stay armed and record the
    /// ⌘W that followed as a global binding. Any click outside it cancels.
    func testAClickOutsideTheRecorderCancelsIt() {
        func click(at point: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: 0,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1,
            ).orDie("NSEvent.mouseEvent returned nil")
        }
        let recorder = RecorderView(frame: NSRect(x: 0, y: 0, width: 120, height: 22))
        XCTAssertTrue(recorder.accessibilityPerformPress())
        recorder.disarmIfOutside(click(at: NSPoint(x: 10, y: 10)))
        XCTAssertTrue(recorder.isArmed, "a click on the recorder itself keeps it recording")
        recorder.disarmIfOutside(click(at: NSPoint(x: 400, y: 300)))
        XCTAssertFalse(recorder.isArmed)
        var captured: [String] = []
        recorder.onCapture = { captured.append($0) }
        XCTAssertFalse(recorder.performKeyEquivalent(with: keyEvent("w", keyCode: 13, [.command])))
        XCTAssertEqual(captured, [])
    }

    /// Modifier order is not cosmetic: it is the string written into the config, and `ctrl-alt-h`
    /// and `alt-ctrl-h` are two different TOML keys for the same physical shortcut.
    func testRecorderBuildsNotationInCanonicalModifierOrder() {
        assertEquals(KeyNotation.from(event: keyEvent("h", keyCode: 4, [.option, .shift])), "alt-shift-h")
        assertEquals(KeyNotation.from(event: keyEvent("h", keyCode: 4, [.command, .control])), "ctrl-cmd-h")
        assertEquals(KeyNotation.from(event: keyEvent("1", keyCode: 18, [.option])), "alt-1")
    }

    /// Keys with no useful `charactersIgnoringModifiers` have to come from the key code, or the
    /// recorder silently records nothing when you press Tab or an arrow.
    func testRecorderNamesKeysThatHaveNoCharacter() {
        assertEquals(KeyNotation.from(event: keyEvent("", keyCode: 48, [.option])), "alt-tab")
        assertEquals(KeyNotation.from(event: keyEvent("", keyCode: 126)), "up")
        assertEquals(KeyNotation.from(event: keyEvent("[", keyCode: 33, [.option])), "alt-leftSquareBracket")
    }

    /// A modifier-only press must not be captured -- otherwise merely reaching for ⌥⇧H records
    /// nothing useful and closes the recorder before the real key arrives.
    func testRecorderIgnoresPressesWithNoKey() {
        assertNil(KeyNotation.from(event: keyEvent("", keyCode: 999, [.option])))
    }

    private final class KeySink: NSResponder {
        var passedOn: [UInt16] = []
        override func keyDown(with event: NSEvent) { passedOn.append(event.keyCode) }
    }

    func testPrettyRendersModifiersAsGlyphsAndLeavesBareKeysAlone() {
        assertEquals(KeyNotation.pretty("alt-shift-h"), "⌥⇧h")
        assertEquals(KeyNotation.pretty("h"), "h")
        assertEquals(KeyNotation.pretty("ctrl-alt-cmd-space"), "⌃⌥⌘space")
        // An unknown leading token must survive rather than vanish.
        assertEquals(KeyNotation.pretty("hyper-h"), "hyper-h")
    }

    // MARK: - Raw TOML editor

    /// Supplies the undo manager a window would, so the text view registers real undo steps.
    @MainActor private final class UndoHost: NSObject, NSTextViewDelegate {
        let undo: UndoManager = {
            let undo = UndoManager()
            undo.groupsByEvent = false // no run loop here to close the groups
            return undo
        }()

        func undoManager(for view: NSTextView) -> UndoManager? { undo }
    }

    /// Revert, Restore, a reload and every structured save replace the buffer. Assigning `string`
    /// left the typing steps on the stack, recorded against the old text: undo then cut a run out
    /// of a longer new text, or raised `NSRangeException` on a shorter one.
    func testRawTomlReplacementIsOneUndoableStep() {
        let typed = "[gaps]\ninner.horizontal = 8\nouter.left = 4\n"
        for replacement in ["x = 1\n", typed + "[mode.main.binding]\nalt-h = 'focus left'\nalt-j = 'focus down'\n"] {
            let host = UndoHost()
            let textView = NSTextView()
            textView.allowsUndo = true
            textView.delegate = host
            for line in typed.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                host.undo.beginUndoGrouping()
                textView.insertText((line.offset == 0 ? "" : "\n") + line.element, replacementRange: textView.selectedRange())
                host.undo.endUndoGrouping()
            }
            assertEquals(textView.string, typed)

            host.undo.beginUndoGrouping()
            CodeEditor.replaceText(in: textView, with: replacement)
            host.undo.endUndoGrouping()
            assertEquals(textView.string, replacement)

            host.undo.undo()
            assertEquals(textView.string, typed)
            host.undo.redo()
            assertEquals(textView.string, replacement)
        }
    }

    /// In fallback mode Raw TOML holds the file that failed to load. It said "Matches the file on
    /// disk", with no error line, until the user typed.
    /// Every pane and the window observe the view model, so a keystroke that published there re-ran
    /// all seven pane bodies. Only the buffer may announce a change, and edit detection still works.
    func testRawTomlTypingPublishesOnTheBufferAlone() {
        let vm = ConfigurationViewModel()
        vm.load(fromText: "accordion-padding = 30\n")
        var viewModelChanges = 0
        var bufferChanges = 0
        let subscriptions = [
            vm.objectWillChange.sink { viewModelChanges += 1 },
            vm.raw.objectWillChange.sink { bufferChanges += 1 },
        ]
        defer { subscriptions.forEach { $0.cancel() } }

        XCTAssertFalse(vm.rawTomlEdited)
        vm.rawToml = "accordion-padding = 7\n"
        XCTAssertEqual(viewModelChanges, 1, "the first edit flips hasPendingRawEdits, and only that")
        vm.rawToml = "accordion-padding = 70\n"
        vm.rawToml = "accordion-padding = 700\n"
        XCTAssertEqual(viewModelChanges, 1, "a keystroke must not re-render every pane")
        XCTAssertEqual(bufferChanges, 3)
        XCTAssertTrue(vm.rawTomlEdited)
    }

    /// The window locks the structured panes on this flag. It follows `rawTomlEdited` but publishes
    /// only when that flips, so the window does not re-render on every keystroke.
    /// A structured edit made under 600 ms before opening Raw TOML would be refused once typing starts,
    /// then dropped by the next Apply. Opening the pane writes it first.
    func testOpeningRawTomlWritesAPendingAutosaveFirst() throws {
        let source = try readRepoFile("Sources/AppBundle/ui/ConfigurationTabs/RawTomlTab.swift")
        XCTAssertTrue(source.contains("await viewModel.flushPendingAutoSave()"))
    }

    func testPendingRawEditsFlipOnceEachWay() {
        let loadedText = "accordion-padding = 30\n"
        let vm = ConfigurationViewModel()
        vm.load(fromText: loadedText)
        var flips: [Bool] = []
        let subscription = vm.$hasPendingRawEdits.dropFirst().sink { flips.append($0) }
        defer { subscription.cancel() }

        XCTAssertFalse(vm.hasPendingRawEdits)
        vm.rawToml = "accordion-padding = 3\n"
        vm.rawToml = "accordion-padding = 31\n"
        vm.raw.text = "accordion-padding = 310\n" // the editor writes the buffer directly
        XCTAssertTrue(vm.hasPendingRawEdits)
        XCTAssertEqual(flips, [true])

        vm.rawToml = loadedText
        XCTAssertFalse(vm.hasPendingRawEdits)
        XCTAssertEqual(flips, [true, false])

        // A load makes the buffer the baseline again, so its edits are no longer pending.
        vm.rawToml = "accordion-padding = 5\n"
        vm.load(fromText: "accordion-padding = 5\n")
        XCTAssertFalse(vm.hasPendingRawEdits)
        XCTAssertEqual(flips, [true, false, true, false])
    }

    func testRawTomlValidatesTheBrokenFileInFallbackMode() {
        assertTrue(RawTomlTab.needsValidation(edited: false, fallback: true))
        assertTrue(RawTomlTab.needsValidation(edited: true, fallback: false))
        assertFalse(RawTomlTab.needsValidation(edited: false, fallback: false))
    }

    /// "Show config error…" lands on Raw TOML at the line the pane's own diagnostic names. A request
    /// is taken once; without one, a load moves nothing.
    func testShowConfigErrorPublishesTheDiagnosticLine() {
        let broken = "accordion-padding = 30\n[gaps\ninner.horizontal = 8\n"
        let vm = ConfigurationViewModel()
        vm.load(fromText: broken)
        vm.takeErrorJumpRequest()
        XCTAssertNil(vm.pendingJumpLine, "no request, no jump")

        ConfigurationViewModel.errorJumpRequested = true
        vm.takeErrorJumpRequest()
        let expected = ConfigurationWriter.diagnostic(broken)?.line
        XCTAssertNotNil(expected)
        XCTAssertEqual(vm.pendingJumpLine, expected)
        XCTAssertFalse(ConfigurationViewModel.errorJumpRequested, "the request is spent")
    }

    func testRawTomlSectionNavigationKeepsDocumentOrder() {
        let headers = RawTomlTab.sections(in: """
            title = '[not-a-header]'
            [gaps] # visible section
            inner.horizontal = 8
              [[on-window-detected]]
            ["display]rules"] # a quoted key can contain the closing glyph
            [['literal]key']]
            # [commented-out]
            broken [keys]
            [broken] trailing text
            """)
        XCTAssertEqual(headers.map(\.line), [2, 4, 5, 6])
        XCTAssertEqual(headers.map(\.label), [
            "[gaps]", "[[on-window-detected]]", "[\"display]rules\"]", "[['literal]key']]",
        ])
    }

    func testRawTomlHighlightingIsRestrainedAndQuoteAware() {
        let textView = NSTextView()
        textView.string = "[gaps]\nkey = 'a # value' # comment\n"
        TomlSyntaxHighlighter.apply(to: textView)
        let source = textView.string as NSString

        func color(at token: String, occurrence: Int = 1) -> NSColor? {
            var search = NSRange(location: 0, length: source.length)
            var result = NSRange(location: NSNotFound, length: 0)
            for _ in 0 ..< occurrence {
                result = source.range(of: token, options: [], range: search)
                guard result.location != NSNotFound else { return nil }
                let next = NSMaxRange(result)
                search = NSRange(location: next, length: source.length - next)
            }
            return textView.textStorage?.attribute(.foregroundColor, at: result.location, effectiveRange: nil) as? NSColor
        }

        XCTAssertEqual(color(at: "[gaps]"), NSColor.controlAccentColor)
        XCTAssertEqual(color(at: "key"), NSColor.labelColor)
        XCTAssertEqual(color(at: "#", occurrence: 1), NSColor.secondaryLabelColor, "a hash inside a string is not a comment")
        XCTAssertEqual(color(at: "#", occurrence: 2), NSColor.tertiaryLabelColor)
    }

    func testRawTomlHighlightingIgnoresCommentsInsideMultilineStrings() {
        let textView = NSTextView()
        textView.string = "value = \"\"\"first # value\nstill # value\n\"\"\" # comment\n"
        TomlSyntaxHighlighter.apply(to: textView)
        let source = textView.string as NSString
        var search = NSRange(location: 0, length: source.length)
        var colors: [NSColor?] = []
        for _ in 0 ..< 3 {
            let hash = source.range(of: "#", options: [], range: search)
            XCTAssertNotEqual(hash.location, NSNotFound)
            colors.append(textView.textStorage?.attribute(
                .foregroundColor,
                at: hash.location,
                effectiveRange: nil,
            ) as? NSColor)
            let next = NSMaxRange(hash)
            search = NSRange(location: next, length: source.length - next)
        }
        XCTAssertEqual(colors[0], NSColor.secondaryLabelColor)
        XCTAssertEqual(colors[1], NSColor.secondaryLabelColor)
        XCTAssertEqual(colors[2], NSColor.tertiaryLabelColor)
    }

    // MARK: - Guided controls

    func testGuidedWindowRuleActionsParseAndComposeWithoutLosingIntent() {
        let action = parseGuidedWindowAction("move-node-to-workspace 3 ; layout floating")
        XCTAssertEqual(action.layout, .floating)
        XCTAssertEqual(action.workspace, "3")
        XCTAssertFalse(action.isCustom)
        XCTAssertEqual(composeGuidedWindowAction(action), "layout floating ; move-node-to-workspace 3")

        let custom = parseGuidedWindowAction("layout tiling ; exec-and-forget open -a Finder")
        XCTAssertEqual(custom.layout, .tiling)
        XCTAssertTrue(custom.isCustom, "guided controls must not overwrite an unrepresentable command")
        XCTAssertEqual(
            composeGuidedWindowAction(custom), "layout tiling ; exec-and-forget open -a Finder",
            "the unrepresentable part must survive composition verbatim, not just flag itself",
        )
    }

    /// A flag on the move used to show as the workspace (`--focus-follows-window W`), and a second
    /// move would have been dropped by the next guided edit. Both are custom, kept verbatim.
    func testGuidedWindowRuleActionsTreatFlagsAndRepeatedMovesAsCustom() {
        for command in [
            "move-node-to-workspace --focus-follows-window W",
            "layout floating ; move-node-to-workspace --focus-follows-window W",
            "move-node-to-workspace 1 ; move-node-to-workspace 2",
        ] {
            let action = parseGuidedWindowAction(command)
            XCTAssertTrue(action.isCustom, command)
            XCTAssertFalse(action.workspace.hasPrefix("-"), "a flag is not a workspace name: \(command)")
            XCTAssertEqual(
                Set(composeGuidedWindowAction(action).components(separatedBy: " ; ")),
                Set(command.components(separatedBy: " ; ")),
                "every command must survive composition: \(command)",
            )
        }
        XCTAssertEqual(parseGuidedWindowAction("move-node-to-workspace W").workspace, "W")
    }

    /// Every other command a rule may run has a control, and composes in the order the parser
    /// requires: the one move last.
    func testGuidedWindowRuleActionsCoverEveryRuleCommand() {
        let action = parseGuidedWindowAction("move-node-to-monitor secondary ; sticky on ; fullscreen on ; layout floating")
        XCTAssertFalse(action.isCustom)
        XCTAssertTrue(action.fullscreen)
        XCTAssertTrue(action.sticky)
        XCTAssertEqual(action.monitor, "secondary")
        XCTAssertEqual(composeGuidedWindowAction(action), "layout floating ; fullscreen on ; sticky on ; move-node-to-monitor secondary")
        assertEquals(parseErrors("[on-window]\n'com.example.app' = \(ConfigurationWriter.tomlArray(ConfigurationWriter.splitCommands(composeGuidedWindowAction(action))))"), [])

        let scratchpad = parseGuidedWindowAction("move-node-to-scratchpad")
        XCTAssertTrue(scratchpad.scratchpad)
        XCTAssertFalse(scratchpad.isCustom)
        XCTAssertEqual(composeGuidedWindowAction(scratchpad), "move-node-to-scratchpad")

        // A toggle, a flag or a second move is not what the controls say, so it stays custom.
        for command in ["fullscreen", "sticky", "fullscreen on --no-outer-gaps", "move-node-to-monitor --focus-follows-window next",
                        "move-node-to-scratchpad ; move-node-to-monitor main", "move-node-to-monitor main ; move-node-to-workspace 2"]
        {
            XCTAssertTrue(parseGuidedWindowAction(command).isCustom, command)
        }
    }

    func testLinkedGapSettersUpdateEveryEdgeAndAvoidNoOpSaves() {
        let vm = ConfigurationViewModel()
        defer { vm.cancelPendingAutoSave() }

        vm.settings.gaps.innerHorizontal = 4
        vm.settings.gaps.innerVertical = 9
        vm.setInnerGaps(12)
        XCTAssertEqual([vm.settings.gaps.innerHorizontal, vm.settings.gaps.innerVertical], [12, 12])
        XCTAssertTrue(vm.hasUnsavedChanges)

        vm.markLoaded()
        vm.setInnerGaps(12)
        XCTAssertFalse(vm.hasUnsavedChanges, "setting the already-linked value should not schedule a save")

        vm.settings.gaps.outerTop = 1
        vm.settings.gaps.outerBottom = 2
        vm.settings.gaps.outerLeft = 3
        vm.settings.gaps.outerRight = 4
        vm.setOuterGaps(16)
        XCTAssertEqual(
            [vm.settings.gaps.outerTop, vm.settings.gaps.outerBottom, vm.settings.gaps.outerLeft, vm.settings.gaps.outerRight],
            [16, 16, 16, 16],
        )
        XCTAssertTrue(vm.hasUnsavedChanges)

        vm.markLoaded()
        vm.setOuterGaps(16)
        XCTAssertFalse(vm.hasUnsavedChanges, "setting the already-linked value should not schedule a save")
    }

    // MARK: - Monitor pinning

    func testUnpinnedDefinedWorkspacesAreDefinedMinusAssigned() {
        let vm = ConfigurationViewModel()
        vm.definedWorkspaces = ["1", "2", "2", "3"]
        vm.settings.assignments = [.init(workspace: "2", monitor: "main")]
        XCTAssertEqual(vm.unpinnedDefinedWorkspaces, ["1", "3"], "dedupe, config order, assigned excluded")
    }

    /// Identify shows one overlay per connected monitor, numbered as the schematic numbers it, in the
    /// middle of that monitor's AppKit frame (whose y axis goes up from the main screen's bottom).
    func testIdentifyHasOneOverlayPerMonitorNumberedByPosition() {
        let rows = Self.twoMonitors()
        let entries = MonitorIdentifyOverlay.entries(for: rows, mainScreenHeight: 1440)
        XCTAssertEqual(entries.count, rows.count)
        XCTAssertEqual(entries.map(\.position), [1, 2])
        XCTAssertEqual(entries.map(\.name), rows.map(\.name))
        XCTAssertEqual(entries[0].screenFrame, CGRect(x: 0, y: 0, width: 2560, height: 1440))
        XCTAssertEqual(entries[1].screenFrame, CGRect(x: 2560, y: 360, width: 1920, height: 1080))
        XCTAssertEqual(
            MonitorIdentifyOverlay.announcement(for: rows),
            "Position 1: DELL U3223QE (1), main display. Position 2: LG HDR 4K.",
        )
    }

    private static func twoMonitors() -> [ConfigurationViewModel.MonitorRow] {
        [
            ConfigurationViewModel.MonitorRow(
                name: "DELL U3223QE (1)",
                resolution: "3840 × 2160",
                uuid: "AAAAAAAA-0000-4000-8000-000000000001",
                position: 1,
                isMain: true,
                rect: CGRect(x: 0, y: 0, width: 2560, height: 1440),
            ),
            ConfigurationViewModel.MonitorRow(
                name: "LG HDR 4K",
                resolution: "3840 × 2160",
                uuid: nil,
                position: 2,
                isMain: false,
                rect: CGRect(x: 2560, y: 0, width: 1920, height: 1080),
            ),
        ]
    }

    /// The detail strip's chips must resolve every token shape this editor itself writes, with
    /// the runtime's semantics: a name is a case-insensitive substring match, `secondary` only
    /// means anything with exactly two monitors, and a metacharacter regex resolves to nothing
    /// (the `complex` badge owns those).
    func testAssignmentsPinnedToAMonitorResolveEveryEditorToken() {
        let vm = ConfigurationViewModel()
        vm.liveMonitors = Self.twoMonitors()
        let dell = vm.liveMonitors[0]
        let lg = vm.liveMonitors[1]
        vm.settings.assignments = [
            .init(workspace: "a", monitor: "main"),
            .init(workspace: "b", monitor: "secondary"),
            .init(workspace: "c", monitor: "1"),
            .init(workspace: "d", monitor: "lg hdr"),
            .init(workspace: "e", monitor: dell.uuid!),
            .init(workspace: "f", monitor: "dell.*"),
        ]

        XCTAssertEqual(vm.assignments(pinnedTo: dell).map(\.workspace), ["a", "c", "e"])
        XCTAssertEqual(vm.assignments(pinnedTo: lg).map(\.workspace), ["b", "d"])
        XCTAssertNil(vm.monitorRow(forToken: "dell.*"), "a metacharacter regex must not fake-resolve")

        // `secondary` is only defined for exactly two monitors -- with three, its chip must
        // vanish rather than lie.
        vm.liveMonitors.append(ConfigurationViewModel.MonitorRow(
            name: "Sidecar",
            resolution: "2224 × 1668",
            uuid: nil,
            position: 3,
            isMain: false,
            rect: CGRect(x: -2224, y: 0, width: 2224, height: 1668),
        ))
        XCTAssertNil(vm.monitorRow(forToken: "secondary"))
    }

    /// A screen-change notification fires for each DisplayLink connect step and Dock frame change.
    /// Rows that came back with new identities tore down every monitor box (focus, hover) and
    /// re-rendered every pane for a list that had not changed.
    func testMonitorRowsKeepTheirIdentityAndAnUnchangedListDoesNotPublish() {
        let vm = ConfigurationViewModel()
        let first = vm.loadMonitors()
        let second = vm.loadMonitors()
        XCTAssertFalse(first.isEmpty)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.map(\.id), second.map(\.id))

        vm.refreshLiveMonitors()
        var changes = 0
        let subscription = vm.objectWillChange.sink { changes += 1 }
        defer { subscription.cancel() }
        vm.refreshLiveMonitors()
        XCTAssertEqual(changes, 0, "an unchanged monitor list must not publish")
    }

    /// General and Raw TOML read the path from here. General used to look it up in its body, which
    /// ran file-system checks on every Raw TOML keystroke.
    func testLoadingPublishesTheConfigPath() async {
        let vm = ConfigurationViewModel()
        XCTAssertEqual(vm.configPath, "")
        await vm.loadConfiguration()
        XCTAssertFalse(vm.configPath.isEmpty)
    }

    /// The first save creates the config. General and Raw TOML kept showing the bundled default's path,
    /// and the copy button handed out a file AeroSpork no longer read.
    func testTheFirstSaveMovesTheConfigPathToTheNewFile() async throws {
        let url = try useTemporaryConfig("", for: self)
        try FileManager.default.removeItem(at: url)
        let vm = ConfigurationViewModel()
        defer { vm.cancelPendingAutoSave() }
        await vm.loadConfiguration()
        XCTAssertEqual(vm.configPath, defaultConfigUrl.path(percentEncoded: false))

        vm.settings.general.accordionPadding = 42
        await vm.saveConfiguration()
        XCTAssertNil(vm.errorMessage)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(vm.configPath, url.path(percentEncoded: false))
    }

    /// Two configs, or one that can't be read, are in no text Raw TOML has. The banner sent the user
    /// there anyway, and Raw TOML showed the bundled default as "Matches the file on disk".
    func testOnlyAParseErrorIsSentToRawToml() throws {
        let broken = try useTemporaryConfig("accordion-padding = 'thirty'\n", for: self)
        let other = broken.deletingLastPathComponent().appending(path: "other.toml")
        try "accordion-padding = 31\n".write(to: other, atomically: true, encoding: .utf8)
        let latin1 = broken.deletingLastPathComponent().appending(path: "latin1.toml")
        try Data("accordion-padding = 31 # caf\u{E9}\n".data(using: .isoLatin1).orDie()).write(to: latin1)

        let failures: [(String, Result<(Config, URL), String>, [URL])] = [
            ("parse", readConfig(at: broken), [broken]),
            ("ambiguous", readConfig(found: findCustomConfigUrl(among: [broken, other])), [broken, other]),
            ("unreadable", readConfig(at: latin1), [latin1]),
        ]
        for (kind, read, files) in failures {
            guard case .failure(let failure) = read else { return XCTFail("\(kind) loaded") }
            configLoadFailure = failure
            let banner = ConfigurationWindow.fallbackBanner(failure)
            for file in files { XCTAssertTrue(banner.contains(file.path), "\(kind): \(banner)") }
            XCTAssertEqual(configFailureIsInTheText, kind == "parse", kind)
            XCTAssertEqual(banner.contains("Raw TOML"), kind == "parse", "\(kind): \(banner)")
            XCTAssertEqual(banner.contains("Finder"), kind != "parse", "\(kind): \(banner)")
        }
    }

    func testRawTomlDoesNotClaimAFileItCouldNotLoad() async throws {
        let first = try useTemporaryConfig("accordion-padding = 1\n", for: self)
        let second = first.deletingLastPathComponent().appending(path: "second.toml")
        try "accordion-padding = 2\n".write(to: second, atomically: true, encoding: .utf8)
        guard case .failure(let reason) = configBaseText(found: findCustomConfigUrl(among: [first, second])) else {
            return XCTFail("two configs gave Raw TOML the bundled default")
        }
        XCTAssertTrue(reason.contains(second.path), reason)

        let vm = ConfigurationViewModel()
        await vm.loadConfiguration()
        XCTAssertTrue(vm.rawTomlIsTheFile)
        try Data("accordion-padding = 31 # caf\u{E9}\n".data(using: .isoLatin1).orDie()).write(to: first)
        vm.revertChanges()
        XCTAssertFalse(vm.rawTomlIsTheFile, "Raw TOML would say it matches a file it never loaded")
        XCTAssertNotNil(vm.errorMessage)
    }

    func testPinUnpinRoundTripThroughTheMenuFlow() {
        let vm = ConfigurationViewModel()
        defer { vm.cancelPendingAutoSave() }
        vm.liveMonitors = Self.twoMonitors()
        let dell = vm.liveMonitors[0]
        vm.definedWorkspaces = ["1", "2", "3"]

        let id = vm.setAssignment(workspace: "3", monitorToken: dell.uuid!)
        XCTAssertEqual(vm.assignments(pinnedTo: dell).map(\.id), [id])
        XCTAssertEqual(vm.unpinnedDefinedWorkspaces, ["1", "2"])

        vm.markLoaded()
        vm.setAssignment(workspace: "3", monitorToken: dell.uuid!)
        XCTAssertFalse(vm.hasUnsavedChanges, "re-pinning to the same monitor must not schedule a save")

        vm.removeAssignment(id: id)
        vm.cancelPendingAutoSave()
        XCTAssertEqual(vm.unpinnedDefinedWorkspaces, ["1", "2", "3"], "unpinning returns the workspace to the menu")

        let emptyRow = vm.addAssignment(monitorToken: dell.uuid!)
        XCTAssertEqual(
            vm.settings.assignments.first { $0.id == emptyRow }?.monitor, dell.uuid!,
            "Other… must create the row already pinned to the selected monitor",
        )
    }

    // MARK: - Menu bar label

    /// The mode chip and a workspace chip can carry the same text (`[R]` mode next to workspace
    /// `R`). `ForEach` needs those to be distinct or one of them disappears from the menu bar.
    func testTrayItemIdSeparatesModesFromWorkspaces() {
        let mode = TrayItem(type: .mode, name: "R", isActive: true)
        let workspace = TrayItem(type: .workspace, name: "R", isActive: true)
        XCTAssertNotEqual(mode.id, workspace.id)
        assertEquals(Set([mode, workspace]).count, 2)
    }

    /// VoiceOver read the tray text's `*` and `│` aloud, and "S" for a mode named "service".
    func testTraySpokenTextNamesTheModeAndTheFocusedWorkspace() {
        assertEquals(
            traySpokenText(mode: "service", workspaces: [("1", true), ("2", false)]),
            "Service mode. Workspace 1, focused. Workspace 2.",
        )
        assertEquals(traySpokenText(mode: nil, workspaces: [("1", true)]), "Workspace 1.")
    }

    // MARK: - Branding

    /// The fork's own name, enforced over the settings UI. `BrandingTest` scans the rest of the
    /// tree and lists `Sources/AppBundle/ui` as the one directory still out of scope; this closes
    /// it, and keeps it closed.
    ///
    /// No exceptions. There used to be one -- the settings window had to keep *reading*
    /// `during-aerospace-startup`, because `parseOnWindowDetected` still accepted that matcher key
    /// with a deprecation warning, and reading only the new spelling would have dropped the matcher
    /// on the first GUI edit. The parser no longer accepts it, so a config carrying it does not load
    /// and the read was dead code. Both are gone.
    func testSettingsUiDoesNotMentionTheUpstreamProductName() throws {
        var offenders: [String] = []
        for file in try uiSources() {
            let text = try String(contentsOf: file, encoding: .utf8)
            for (i, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
                where line.lowercased().contains("aerospace")
            {
                offenders.append("\(file.lastPathComponent):\(i + 1): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        XCTAssertEqual(offenders, [], "the product is AeroSpork:\n" + offenders.joined(separator: "\n"))
    }

    // MARK: - Deployment floor

    /// `Package.swift` declares macOS 13. APIs newer than that do not fail to build against a newer
    /// SDK -- SwiftUI modifiers are unavailable at *compile* time only if unguarded, and SF Symbols
    /// introduced later simply render as an empty box at runtime. Neither is visible from here, so
    /// the floor is enforced by reading the source.
    func testSettingsUiStaysWithinTheMacOS13Floor() throws {
        // token -> why it is banned
        let banned = [
            "ContentUnavailableView(": "macOS 14; use ContentUnavailableViewCompat",
            ".scrollBounceBehavior": "macOS 14",
            "alternatingRowBackgrounds": "macOS 14",
            ".accessoryBar": "macOS 14 button style",
            ".extraLarge": "macOS 14 control size",
            "MeshGradient": "macOS 15",
            "square.resize": "SF Symbols 5 (macOS 14)",
            "arrow.trianglehead": "SF Symbols 6 (macOS 15)",
        ]
        let files = try uiSources()

        // Anything genuinely newer has to sit behind `#available`, as `MenuBarLabel` does for
        // `ImageRenderer` -- these tokens have no macOS 13 rendering at all, guarded or not.
        for file in files {
            // Comments are stripped first: the whole point of a comment like "square.resize is SF
            // Symbols 5, so we use rectangle.split.3x3" is to record the rule, not break it.
            // TRADEOFF: naive `//` split, so a banned token inside a string containing `//` would
            // be missed. Upgrade path: none needed until a symbol name lives inside a URL.
            let source = try String(contentsOf: file, encoding: .utf8)
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.components(separatedBy: "//").first ?? "" }
                .joined(separator: "\n")
            for (token, reason) in banned where source.contains(token) {
                XCTFail("\(file.lastPathComponent) uses \(token) — \(reason)")
            }
        }
    }
}
