@testable import AppBundle
import Common
import XCTest

@MainActor
final class WorkspaceCommandTest: XCTestCase {
    override func setUp() async throws { setUpWorkspacesForTests() }

    func testParseWorkspaceCommand() {
        testParseCommandFail("workspace my mail", msg: "ERROR: Unknown argument 'mail'")
        testParseCommandFail("workspace 'my mail'", msg: "ERROR: Whitespace characters are forbidden in workspace names")
        assertEquals(parseCommand("workspace").errorOrNil, "ERROR: Argument '(<workspace>|next|prev)' is mandatory")
        testParseCommandSucc("workspace next", WorkspaceCmdArgs(target: .relative(.next)))
        testParseCommandSucc("workspace --auto-back-and-forth W", WorkspaceCmdArgs(target: .direct(.parse("W").getOrDie()), autoBackAndForth: true))
        assertEquals(parseCommand("workspace --wrap-around W").errorOrNil, "--wrap-around requires using (next|prev) argument")
        assertEquals(parseCommand("workspace --auto-back-and-forth next").errorOrNil, "--auto-back-and-forth is incompatible with (next|prev)")
        testParseCommandSucc("workspace next --wrap-around", WorkspaceCmdArgs(target: .relative(.next), wrapAround: true))
    }

    /// Two monitors: `a` on the left, focused `b` on the right. `e` is empty, and was last on the left.
    private func emptyWorkspaceLastOnTheOtherMonitor() -> Workspace {
        testMonitors = (0 ..< 2).map { i in
            let rect = Rect(topLeftX: CGFloat(i) * 1000, topLeftY: 0, width: 1000, height: 1000)
            return MonitorImpl(monitorAppKitNsScreenScreensId: i + 1, name: "m\(i)", rect: rect, visibleRect: rect)
        }
        let (a, b, e) = (Workspace.get(byName: "a"), Workspace.get(byName: "b"), Workspace.get(byName: "e"))
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        TestWindow.new(id: 2, parent: b.rootTilingContainer)
        check(testMonitors[0].setActiveWorkspace(e))
        check(testMonitors[0].setActiveWorkspace(a))
        check(testMonitors[1].setActiveWorkspace(b))
        check(b.focusWorkspace())
        return e
    }

    private func run(_ command: String) async throws -> Int32 {
        try await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin).exitCode
    }

    func testAnEmptyWorkspaceOpensOnItsOwnMonitorByDefault() async throws {
        let e = emptyWorkspaceLastOnTheOtherMonitor()
        assertEquals(try await run("workspace e"), 0)
        assertEquals(e.workspaceMonitor.rect.topLeftX, 0)
        assertEquals(testMonitors.map(\.activeWorkspace.name), ["e", "b"])
    }

    /// i3's way, when the config asks for it: the empty workspace comes to the user.
    func testWithTheOptionAnEmptyWorkspaceOpensOnTheFocusedMonitor() async throws {
        config.openEmptyWorkspacesOnFocusedMonitor = true
        let e = emptyWorkspaceLastOnTheOtherMonitor()
        assertEquals(try await run("workspace e"), 0)
        assertEquals(e.workspaceMonitor.rect.topLeftX, 1000)
        assertEquals(testMonitors.map(\.activeWorkspace.name), ["a", "e"])
    }

    /// A workspace with windows stays where they are, and a pinned one stays on its monitor.
    func testTheOptionMovesNeitherAWorkspaceWithWindowsNorAPinnedOne() async throws {
        config.openEmptyWorkspacesOnFocusedMonitor = true
        _ = emptyWorkspaceLastOnTheOtherMonitor()
        let c = Workspace.get(byName: "c")
        TestWindow.new(id: 3, parent: c.rootTilingContainer)
        c.assignMonitor(testMonitors[0])
        assertEquals(try await run("workspace c"), 0)
        assertEquals(c.workspaceMonitor.rect.topLeftX, 0)

        check(Workspace.get(byName: "b").focusWorkspace())
        config.workspaceToMonitorForceAssignment = ["p": [.sequenceNumber(1)]]
        let p = Workspace.get(byName: "p")
        assertEquals(try await run("workspace p"), 0)
        assertEquals(p.workspaceMonitor.rect.topLeftX, 0)
    }

    func testTheOptionParsesAndIsOffByDefault() {
        XCTAssertFalse(Config().openEmptyWorkspacesOnFocusedMonitor)
        XCTAssertTrue(parseConfig("open-empty-workspaces-on-focused-monitor = true").getOrNil()?.openEmptyWorkspacesOnFocusedMonitor == true)
    }
}
