@testable import AppBundle
import Common
import TOMLKit
import XCTest

/// Config v2: the schema that replaced 63 lines of `alt-N = 'workspace N'` boilerplate with two.
///
/// v2 is a front-end that desugars into the existing `Config`, so everything here is asserted
/// against the parsed `Config` -- the shape of the file changed, the shape of the program did not.
@MainActor
final class ConfigV2Test: XCTestCase {
    private func parse(_ toml: String) -> Config {
        switch parseConfig(toml) {
            case .success(let config): return config
            case .failure(let errors): XCTFail("did not parse: \(errors.descriptions)"); return Config()
        }
    }

    /// key notation -> command, for one mode. The notation is what the user typed, which is what
    /// these tests are about.
    private func bindings(_ config: Config, _ mode: String = mainModeId) -> [String: String] {
        var result: [String: String] = [:]
        for binding in (config.modes[mode]?.bindings ?? [:]).values {
            result[binding.descriptionWithKeyNotation] = binding.commands.map { $0.args.description }.joined(separator: " ; ")
        }
        return result
    }

    // MARK: - Shape detection

    /// Nobody should have to write `version = 2`.
    func testSchemaIsDetectedByShape() {
        func isV2(_ toml: String) -> Bool { isConfigV2(try! TOMLTable(string: toml)) }
        XCTAssertTrue(isV2("mod = 'alt'"))
        XCTAssertTrue(isV2("workspaces = '1-9'"))
        XCTAssertTrue(isV2("[keys]\nalt-h = 'focus left'"))
        XCTAssertTrue(isV2("[monitors]\n1 = 'main'"))
        XCTAssertTrue(isV2("[on-window]\n'com.apple.mail' = 'layout floating'"))
        XCTAssertFalse(isV2("[mode.main.binding]\nalt-h = 'focus left'"))
        // Silence is v1: generation is opt-in, and an empty file must not sprout thirty bindings.
        XCTAssertFalse(isV2(""))
        XCTAssertFalse(isV2("accordion-padding = 30"))
    }

    // MARK: - Generated bindings

    func testModGeneratesTheI3Defaults() {
        let b = bindings(parse("mod = 'alt'"))
        assertEquals(b["alt-h"], "focus left")
        assertEquals(b["alt-shift-j"], "move down")
        assertEquals(b["alt-minus"], "resize smart -50")
        assertEquals(b["alt-equal"], "resize smart +50")
        assertEquals(b["alt-slash"], "layout tiles horizontal vertical")
        assertEquals(b["alt-comma"], "layout accordion horizontal vertical")
        assertEquals(b["alt-tab"], "workspace-back-and-forth")
        assertEquals(b.count, 13)
    }

    /// The whole point of the schema: two lines instead of sixty-three.
    func testWorkspacesGenerateSwitchAndMoveBindings() {
        let b = bindings(parse("mod = 'alt'\nworkspaces = '1-3'"))
        assertEquals(b["alt-1"], "workspace 1")
        assertEquals(b["alt-3"], "workspace 3")
        assertEquals(b["alt-shift-1"], "move-node-to-workspace 1")
        assertEquals(b["alt-shift-3"], "move-node-to-workspace 3")
        assertEquals(b.count, 13 + 6)
    }

    func testWorkspacesAcceptRangesListsAndBoth() {
        assertEquals(bindings(parse("mod = 'alt'\nworkspaces = ['dev', 'web']"))["alt-d"], "workspace dev")
        assertEquals(bindings(parse("mod = 'alt'\nworkspaces = ['dev', 'web']"))["alt-w"], "workspace web")
        // A hyphen in a multi-character name is a name, not a range.
        assertEquals(bindings(parse("mod = 'alt'\nworkspaces = ['my-space']"))["alt-m"], "workspace my-space")
        let both = bindings(parse("mod = 'alt'\nworkspaces = ['1-2', 'chat']"))
        assertEquals(both["alt-1"], "workspace 1")
        assertEquals(both["alt-c"], "workspace chat")
    }

    /// A capital workspace name is reached by the lower-case key -- `alt-A` is not a thing.
    func testWorkspaceKeyIsTheFirstCharacterLowerCased() {
        assertEquals(bindings(parse("mod = 'alt'\nworkspaces = ['A']"))["alt-a"], "workspace A")
    }

    /// A workspace with no shortcut is the worst possible outcome, so a clash is reported rather
    /// than resolved by whichever one the dictionary happened to iterate last.
    func testTwoWorkspacesSharingAKeyIsAnError() {
        XCTAssertTrue(
            parseErrors("mod = 'alt'\nworkspaces = ['dev', 'docs']").contains { $0.contains("generated twice") },
            "\(parseErrors("mod = 'alt'\nworkspaces = ['dev', 'docs']"))",
        )
    }

    /// Named once, with both commands and the way out, not once per generated key of the pair.
    func testAClashNamesBothWorkspacesAndTheWayOut() {
        assertEquals(parseErrors("mod = 'alt'\nworkspaces = ['dev', 'docs']"), [
            "mod: 'alt-d' is generated twice, for 'workspace dev' and 'workspace docs'. Rename the workspace, or give it a key of its own: { name = 'docs', key = '<key>' }",
        ])
        XCTAssertTrue(parseErrors("mod = 'alt'\nworkspaces = 'h'").first?.contains("'focus left' and 'workspace h'") == true)
    }

    /// The way out of a clash: a workspace reached by a key other than its initial.
    func testAWorkspaceEntryNamesItsOwnKey() {
        let config = parse("mod = 'alt'\nworkspaces = ['dev', { name = 'docs', key = 'o' }, '1-2']")
        let main = bindings(config)
        assertEquals(main["alt-d"], "workspace dev")
        assertEquals(main["alt-o"], "workspace docs")
        assertEquals(main["alt-shift-o"], "move-node-to-workspace docs")
        assertEquals(main["alt-2"], "workspace 2")
        XCTAssertTrue(config.persistentWorkspaces.isSuperset(of: ["dev", "docs", "1", "2"]))
    }

    func testAWorkspaceEntryNeedsANameAndOneKey() {
        for entry in ["{ name = 'docs' }", "{ name = 'docs', key = 'alt-o' }", "{ name = '1-9', key = 'o' }", "{ name = 'next', key = 'n' }", "{ name = 'a', key = 'b', why = 1 }"] {
            XCTAssertNotEqual(parseErrors("mod = 'alt'\nworkspaces = [\(entry)]"), [], entry)
        }
        XCTAssertNotEqual(parseErrors("persistent-workspaces = [{ name = 'docs', key = 'o' }]"), [], "persistent-workspaces generates no key")
    }

    func testUnknownModifierIsReported() {
        assertEquals(parseErrors("mod = 'meta'"), ["mod: 'meta' is not a modifier. Use cmd, alt, ctrl or shift"])
    }

    /// `A-z` runs through `[`, `^` and `_`. Neither punctuation workspaces nor one named `A-z`.
    func testCrossClassRangeIsReported() {
        assertEquals(parseErrors("workspaces = 'A-z'"), ["workspaces: 'A-z': a range stays within digits, lower-case or upper-case letters"])
        assertEquals(parseErrors("workspaces = ['1-3', 'a-c', 'A-C']"), [])
    }

    /// No `mod` means no generation. Without this, migrating a config whose bindings do NOT match
    /// the generated set would silently hand the user thirteen bindings they never had.
    func testWithoutModNothingIsGenerated() {
        let config = parse("[keys]\nalt-q = 'close'")
        assertEquals(bindings(config), ["alt-q": "close"])
    }

    // MARK: - [keys]

    func testKeysIsTheMainMode() {
        let config = parse("[keys]\nalt-h = 'focus left'")
        assertEquals(bindings(config), ["alt-h": "focus left"])
    }

    func testKeysSubTableIsANamedMode() {
        let config = parse("[keys.service]\nesc = ['reload-config', 'mode main']")
        assertEquals(bindings(config, "service"), ["esc": "reload-config ; mode main"])
        // `main` always exists in v2 -- there is nothing to declare.
        XCTAssertNotNil(config.modes[mainModeId])
    }

    /// "Anything in [keys] overrides a generated binding with the same key" -- defaults must never
    /// trap you.
    func testKeysOverridesAGeneratedBinding() {
        let b = bindings(parse("mod = 'alt'\n[keys]\nalt-h = 'close'"))
        assertEquals(b["alt-h"], "close")
        assertEquals(b["alt-j"], "focus down") // the rest still generated
    }

    /// The settings GUI writes `[mode.<name>.binding]` into whatever file it is handed, so a v2
    /// config that has been edited in the GUI is a mixture of both spellings and must keep loading.
    func testModeSectionStillWorksInV2AndWins() {
        let b = bindings(parse("mod = 'alt'\n[keys]\nalt-h = 'close'\n[mode.main.binding]\nalt-h = 'fullscreen'"))
        assertEquals(b["alt-h"], "fullscreen")
        assertEquals(parseErrors("mod = 'alt'\n[mode.service.binding]\nesc = 'mode main'"), [])
    }

    /// v1 keeps its own rule: `[mode.*]` without `main` is a mistake there, because nothing else
    /// would supply it.
    func testV1StillRequiresTheMainMode() {
        assertEquals(parseErrors("[mode.foo.binding]\nalt-h = 'focus left'"), ["mode: Please specify 'main' mode"])
    }

    // MARK: - Gaps, monitors, window rules

    func testScalarGapsBroadcastToEveryEdge() {
        let gaps = parse("mod = 'alt'\n[gaps]\ninner = 8\nouter = 12").gaps
        assertEquals(gaps.inner, Gaps.Inner(vertical: 8, horizontal: 8))
        assertEquals(gaps.outer, Gaps.Outer(left: 12, bottom: 12, top: 12, right: 12))
    }

    /// Scalar gaps are additive: the per-edge and per-monitor spellings still parse.
    func testPerEdgeAndPerMonitorGapsStillParse() {
        let gaps = parse("[gaps]\ninner = { horizontal = 1, vertical = 2 }\nouter = [{ monitor.main = 16 }, 8]").gaps
        assertEquals(gaps.inner.horizontal, .constant(1))
        assertEquals(gaps.inner.vertical, .constant(2))
        assertEquals(gaps.outer.top, .perMonitor([PerMonitorValue(description: .main, value: 16)], default: 8))
    }

    func testMonitorsReplacesTheLongAssignmentKey() {
        let config = parse("[monitors]\n1 = 'main'\n2 = { uuid = 'AAAAAAAA-0000-4000-8000-000000000001' }")
        assertEquals(config.workspaceToMonitorForceAssignment["1"]?.map(\.humanDescription), ["main"])
        assertEquals(
            config.workspaceToMonitorForceAssignment["2"]?.map(\.humanDescription),
            ["fingerprint(uuid AAAAAAAA-0000-4000-8000-000000000001)"],
        )
    }

    /// Both spellings of one pin load, with a warning that names the one that does nothing.
    func testAPinInBothSpellingsWarns() {
        var warnings: [TomlParseError] = []
        let config = try! parseConfig("[monitors]\n1 = 'main'\n[workspace-to-monitor-force-assignment]\n1 = 'secondary'", warnings: &warnings).get()
        assertEquals(config.workspaceToMonitorForceAssignment["1"]?.map(\.humanDescription), ["main"])
        assertEquals(warnings.descriptions, ["workspace-to-monitor-force-assignment.1: Also pinned in [monitors], which wins. Keep one."])
    }

    func testABindingInBothSpellingsWarns() {
        var warnings: [TomlParseError] = []
        let config = try! parseConfig("[keys]\nalt-h = 'close'\n[mode.main.binding]\nalt-h = 'fullscreen'", warnings: &warnings).get()
        assertEquals(bindings(config)["alt-h"], "fullscreen")
        assertEquals(warnings.descriptions, ["keys.alt-h: Also bound in [mode.main.binding], which wins. Keep one."])
    }

    /// The v1 `{ fingerprint = { … } }` wrapper still parses -- the settings GUI writes it.
    func testWrappedFingerprintStillParses() {
        let config = parse("[monitors]\n2 = { fingerprint = { uuid = 'A' } }")
        assertEquals(config.workspaceToMonitorForceAssignment["2"]?.map(\.humanDescription), ["fingerprint(uuid A)"])
    }

    func testOnWindowIsTheCommonCaseOfOnWindowDetected() {
        let config = parse("[on-window]\n'com.apple.mail' = 'move-node-to-workspace 3'")
        assertEquals(config.onWindowDetected.count, 1)
        assertEquals(config.onWindowDetected.first?.matcher.appId, "com.apple.mail")
        assertEquals(config.onWindowDetected.first?.run.map { $0.args.description }, ["move-node-to-workspace 3"])
    }

    /// Same restrictions as the long form -- they are enforced by the same parser, not a copy of it.
    func testOnWindowRejectsCommandsTheLongFormRejects() {
        XCTAssertFalse(parseErrors("[on-window]\n'com.apple.mail' = 'focus left'").isEmpty)
    }

    func testOnWindowAndOnWindowDetectedCoexist() {
        let config = parse("""
            [[on-window-detected]]
            if.app-id = 'com.apple.finder'
            run = ['layout floating']

            [on-window]
            'com.apple.mail' = 'layout floating'
            """)
        assertEquals(config.onWindowDetected.map { $0.matcher.appId }, ["com.apple.finder", "com.apple.mail"])
    }

    // MARK: - Workspace lifetime

    /// `getStubWorkspace` must not hijack a name the user has bound, and a generated binding is
    /// still a binding. (This is only the NAME set `getStubWorkspace` reads; keeping the workspaces
    /// themselves alive is `persistentWorkspaces`, pinned in `PersistentWorkspacesTest`.)
    func testGeneratedWorkspaceNamesArePreserved() {
        assertEquals(parse("mod = 'alt'\nworkspaces = '1-3'").preservedWorkspaceNames.toSet().sorted(), ["1", "2", "3"])
    }

    // MARK: - Settings GUI

    /// The view model shows ONE merged list of assignments, so a deleted row has to go from whichever
    /// spelling of the section holds it. Removing only the v1 name left `[monitors]` behind and
    /// resurrected every row the user had just deleted.
    func testEditingMonitorsInAV2ConfigDoesNotResurrectOldRows() {
        let base = "mod = 'alt'\n\n[monitors]\n1 = 'main'\n2 = 'secondary'\n"
        let vm = ConfigurationViewModel()
        vm.settings.assignments = [.init(workspace: "1", monitor: "main"), .init(workspace: "2", monitor: "secondary")]
        vm.markLoaded()
        vm.settings.assignments.removeLast()

        let out = ConfigurationWriter.render(baseText: base, from: vm)
        assertEquals(parseErrors(out), [])
        XCTAssertFalse(out.contains("secondary"), "deleted assignment came back:\n\(out)")
        XCTAssertTrue(out.contains("[monitors]"), "rewrote a v2 config into the v1 spelling:\n\(out)")
        assertEquals(parse(out).workspaceToMonitorForceAssignment.keys.sorted(), ["1"])
    }

    func testAddingABindingToAV2ConfigStillLoads() {
        let base = "mod = 'alt'\nworkspaces = '1-3'\n\n[keys]\nalt-q = 'close'\n"
        let vm = ConfigurationViewModel()
        vm.markLoaded()
        vm.addBinding(mode: "main", key: "alt-shift-q", command: "focus left")

        let out = ConfigurationWriter.render(baseText: base, from: vm)
        assertEquals(parseErrors(out), [])
        let b = bindings(parse(out))
        assertEquals(b["alt-shift-q"], "focus left") // added
        assertEquals(b["alt-q"], "close") // [keys] survived
        assertEquals(b["alt-1"], "workspace 1") // generation survived
    }

    // MARK: - The shipped default

    func testShippedDefaultIsV2AndParses() throws {
        let text = try String(contentsOf: defaultConfigUrl, encoding: .utf8)
        XCTAssertTrue(isConfigV2(try TOMLTable(string: text)), "the shipped default is still v1")
        assertEquals(parseErrors(text), [])
        let b = bindings(parse(text))
        assertEquals(b["alt-1"], "workspace 1")
        assertEquals(b["alt-9"], "workspace 9")
        assertEquals(b["alt-shift-semicolon"], "mode service")
        XCTAssertNotNil(parse(text).modes["service"])
        // The 1.4 and 1.5 features, bound so that a new user meets them.
        assertEquals(b["alt-shift-minus"], "move-node-to-scratchpad")
        assertEquals(b["alt-backtick"], "scratchpad")
        assertEquals(b["alt-shift-s"], "sticky")
        assertEquals(b["alt-shift-enter"], "swap dfs-next --wrap-around")
    }

    /// `[keys]` wins over a generated binding, so an explicit default on a generated key would take
    /// away focus, move, resize, a layout or a workspace.
    func testTheShippedDefaultTakesNoGeneratedKey() throws {
        let table = try TOMLTable(string: try String(contentsOf: defaultConfigUrl, encoding: .utf8))
        let mod = try XCTUnwrap(table["mod"]?.string)
        let generated = Set(generatedBindingsV2(mod: mod, workspaces: (1 ... 9).map { DeclaredWorkspace(name: String($0)) }).map(\.notation))
        let explicit = Set(try XCTUnwrap(table["keys"]?.table).keys.filter { table["keys"]?.table?[$0]?.table == nil })
        assertEquals(explicit.intersection(generated), [])
        XCTAssertTrue(explicit.contains("alt-backtick"), "\(explicit)")
    }

    func testTheI3LikeExampleBindsTheScratchpadAsI3Does() throws {
        let text = try String(contentsOf: projectRoot.appending(path: "docs/config-examples/i3-like-config-example.toml"), encoding: .utf8)
        let config = parse(text)
        let b = bindings(config)
        assertEquals(b["alt-shift-minus"], "move-node-to-scratchpad")
        assertEquals(b["alt-minus"], "scratchpad")
        assertEquals(b["alt-backtick"], "scratchpad --app-bundle-id com.mitchellh.ghostty")
        assertEquals(config.onWindowDetected.map { $0.matcher.appId }, ["com.mitchellh.ghostty"])
    }
}
