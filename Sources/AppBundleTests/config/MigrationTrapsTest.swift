@testable import AppBundle
import Common
import Foundation
import TOMLKit
import XCTest

/// What an AeroSpace config trips over when it is dropped in unchanged (#40).
///
/// The worst of these was silent: an unknown top-level key is fatal, a fatal config is replaced by
/// the default, and the user gets a keymap they never wrote with nothing to say why.
@MainActor
final class MigrationTrapsTest: XCTestCase {
    func testAeroSpaceOnlyKeysWarnInsteadOfDiscardingTheConfig() {
        let (loaded, warnings, errors) = parseWithWarnings("""
            config-version = 2
            auto-reload-config = true
            accordion-padding = 7

            [focus-follows-mouse]
            enabled = true
            """)
        guard let config = loaded else { return XCTFail("the whole config was discarded: \(errors)") }
        assertEquals(config.accordionPadding, 7, additionalMsg: "the rest of the config must still apply")
        for key in upstreamOnlyKeyParsers.keys {
            XCTAssertTrue(warnings.contains { $0.hasPrefix(key) }, "no warning for \(key): \(warnings)")
        }
    }

    /// Reported and ignored until AeroSpork honoured it. A config that carried it now runs it.
    func testOnModeChangedIsHonouredNotIgnored() {
        XCTAssertNil(upstreamOnlyKeyParsers["on-mode-changed"])
        let (loaded, warnings, errors) = parseWithWarnings("on-mode-changed = ['exec-and-forget echo $AEROSPORK_MODE']")
        guard let config = loaded else { return XCTFail("\(errors)") }
        assertEquals(config.onModeChanged.count, 1)
        assertEquals(warnings, [])
    }

    /// A binding to a command that does not parse is fatal for the whole config, and `swap` was the one
    /// binding command AeroSpace has that AeroSpork lacked.
    func testABindingToSwapLoadsWithTheRestOfTheConfig() {
        let (loaded, _, errors) = parseWithWarnings("""
            accordion-padding = 7

            [mode.main.binding]
            alt-s = 'swap left'
            alt-h = 'focus left'
            """)
        guard let config = loaded else { return XCTFail("the whole config was discarded: \(errors)") }
        assertEquals(config.accordionPadding, 7)
        let commands = config.modes[mainModeId]?.bindings.values.flatMap(\.commands) ?? []
        assertEquals(commands.count, 2)
        XCTAssertTrue(commands.contains { $0 is SwapCommand })
        XCTAssertTrue(commands.contains { $0 is FocusCommand })
    }

    /// Still an error -- the rule cannot be honoured -- but one that names the fix.
    func testAStringIfSaysWhatToWriteInstead() {
        let (config, _, errors) = parseWithWarnings("""
            [[on-window-detected]]
            if = 'test %{app-bundle-id} == com.apple.finder'
            run = 'layout floating'
            """)
        guard config == nil else { return XCTFail("a string `if` cannot be honoured and must not load") }
        XCTAssertTrue(errors.contains { $0.contains("if.app-id") }, "\(errors)")
    }

    /// `$AEROSPACE_FOCUSED_WORKSPACE` expands to nothing and `aerospace` is not on PATH, so a migrated
    /// status-bar hook runs and does nothing.
    func testAeroSpaceNamesInCommandsWarnButStillLoad() {
        let (config, warnings, errors) = parseWithWarnings("""
            # AEROSPACE_FOCUSED_WORKSPACE became AEROSPORK_FOCUSED_WORKSPACE -- a comment must not warn
            exec-on-workspace-change = ['/bin/bash', '-c', 'sketchybar --trigger change FOCUSED=$AEROSPACE_FOCUSED_WORKSPACE']
            after-startup-command = ['exec-and-forget aerospace list-workspaces --all']
            """)
        if config == nil { return XCTFail("\(errors)") }
        XCTAssertTrue(warnings.contains { $0.contains("Line 2") && $0.contains("AEROSPORK_") }, "\(warnings)")
        XCTAssertTrue(warnings.contains { $0.contains("Line 3") && $0.contains("`aerospork`") }, "\(warnings)")
        XCTAssertFalse(warnings.contains { $0.contains("Line 1") }, "a comment warned: \(warnings)")
    }

    /// One warning per matching line all went into the Settings banner.
    func testRepeatedUpstreamNamesGiveOneWarningPerKind() {
        let warnings = upstreamNameWarnings("""
            exec-on-workspace-change = ['/bin/bash', '-c', 'echo $AEROSPACE_FOCUSED_WORKSPACE']
            after-startup-command = ['exec-and-forget aerospace list-workspaces --all']
            # aerospace reload-config -- a comment must not count
            on-focus-changed = ['exec-and-forget aerospace list-windows --focused', 'exec-and-forget echo $AEROSPACE_PREV_WORKSPACE']
            """).map(\.description)
        assertEquals(warnings.count, 2, additionalMsg: "\(warnings)")
        XCTAssertTrue(warnings.contains { $0.hasPrefix("Lines 1, 4: AEROSPACE_*") }, "\(warnings)")
        XCTAssertTrue(warnings.contains { $0.hasPrefix("Lines 2, 4: runs `aerospace`") }, "\(warnings)")
    }

    func testAnAppIdContainingAerospaceIsNotACliCall() {
        XCTAssertTrue(upstreamNameWarnings("[on-window]\n'bobko.aerospace' = 'layout floating'\n").isEmpty)
    }

    func testAnAeroSpaceConfigLeftBehindIsFound() throws {
        let home = URL(filePath: NSTemporaryDirectory()).appending(path: "aerospace-hint-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        XCTAssertNil(aerospaceConfigLeftBehind(home: home, xdgConfigHome: nil))

        let xdgDir = home.appending(path: ".config").appending(path: "aerospace")
        try FileManager.default.createDirectory(at: xdgDir, withIntermediateDirectories: true)
        try "".write(to: xdgDir.appending(path: "aerospace.toml"), atomically: true, encoding: .utf8)
        assertEquals(aerospaceConfigLeftBehind(home: home, xdgConfigHome: nil)?.lastPathComponent, "aerospace.toml")

        try "".write(to: home.appending(path: ".aerospace.toml"), atomically: true, encoding: .utf8)
        assertEquals(aerospaceConfigLeftBehind(home: home, xdgConfigHome: nil)?.lastPathComponent, ".aerospace.toml")
    }

    // MARK: - Import

    private func tempHome() throws -> URL {
        let home = URL(filePath: NSTemporaryDirectory()).appending(path: "aerospace-import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        return home
    }

    func testTheImportIsOfferedOnlyWhileAeroSporkHasNoConfig() throws {
        let home = try tempHome()
        XCTAssertNil(upstreamConfigToImport(found: .noCustomConfigExists, home: home, xdgConfigHome: nil), "nothing to import")
        let upstream = home.appending(path: ".aerospace.toml")
        try "".write(to: upstream, atomically: true, encoding: .utf8)
        assertEquals(upstreamConfigToImport(found: .noCustomConfigExists, home: home, xdgConfigHome: nil), upstream)
        XCTAssertNil(upstreamConfigToImport(found: .file(home.appending(path: ".aerospork.toml")), home: home, xdgConfigHome: nil))
        XCTAssertNil(upstreamConfigToImport(found: nil, home: home, xdgConfigHome: nil), "under XCTest with no config override")
    }

    func testAnImportRenamesTheUpstreamNamesAndKeepsTheOriginal() throws {
        let home = try tempHome()
        let source = home.appending(path: ".aerospace.toml")
        let original = """
            # aerospace reload-config stays as written in a comment
            mod = 'alt'
            on-focus-changed = ['exec-and-forget /opt/homebrew/bin/aerospace list-windows --focused', 'exec-and-forget echo $AEROSPACE_PREV_WORKSPACE']
            [on-window]
            'bobko.aerospace' = 'layout floating'
            [exec.env-vars]
            TOKEN = 'secret'
            """
        try original.write(to: source, atomically: true, encoding: .utf8)
        let target = home.appending(path: ".config/aerospork/aerospork.toml")

        guard case .success = importUpstreamConfig(from: source, to: target) else { return XCTFail("not imported") }

        assertEquals(try String(contentsOf: source, encoding: .utf8), original)
        let imported = try String(contentsOf: target, encoding: .utf8)
        assertEquals(imported, """
            # aerospace reload-config stays as written in a comment
            mod = 'alt'
            on-focus-changed = ['exec-and-forget /opt/homebrew/bin/aerospork list-windows --focused', 'exec-and-forget echo $AEROSPORK_PREV_WORKSPACE']
            [on-window]
            'bobko.aerospace' = 'layout floating'
            [exec.env-vars]
            TOKEN = 'secret'
            """)
        XCTAssertTrue(upstreamNameWarnings(imported).isEmpty, "\(upstreamNameWarnings(imported))")
        let mode = try FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions] as? NSNumber
        assertEquals(mode?.intValue, 0o600)
    }

    func testAnImportNeverReplacesAConfig() throws {
        let home = try tempHome()
        let source = home.appending(path: ".aerospace.toml")
        try "mod = 'alt'\n".write(to: source, atomically: true, encoding: .utf8)
        let target = home.appending(path: ".aerospork.toml")
        try "mod = 'cmd'\n".write(to: target, atomically: true, encoding: .utf8)
        guard case .failure(let reason) = importUpstreamConfig(from: source, to: target) else { return XCTFail("replaced") }
        XCTAssertTrue(reason.contains("file exists"), reason)
        assertEquals(try String(contentsOf: target, encoding: .utf8), "mod = 'cmd'\n")
    }

    /// A v1 file gets the rewrite a v1 config gets at startup, with its `.pre-v2` copy.
    func testAnImportedV1ConfigIsMigrated() throws {
        let home = try tempHome()
        let source = home.appending(path: ".aerospace.toml")
        try "[mode.main.binding]\nalt-q = 'close'\n".write(to: source, atomically: true, encoding: .utf8)
        let target = home.appending(path: ".aerospork.toml")
        guard case .success = importUpstreamConfig(from: source, to: target) else { return XCTFail("not imported") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path + ".pre-v2"))
        XCTAssertTrue(isConfigV2(try TOMLTable(string: try String(contentsOf: target, encoding: .utf8))))
    }
}
