@testable import AppBundle
import Common
import XCTest

@MainActor
final class MoveNodeToMonitorCommandTest: XCTestCase {
    override func setUp() async throws { setUpWorkspacesForTests() }

    func testParse() {
        testParseCommandSucc("move-node-to-monitor next", MoveNodeToMonitorCmdArgs(target: .relative(.next)))
        testParseCommandSucc("move-node-to-monitor --fail-if-noop main", MoveNodeToMonitorCmdArgs(target: .patterns([.main])).copy(\.failIfNoop, true))
        assertEquals(parseCommand("move-node-to-monitor --fail-if-noop next").errorOrNil, "--fail-if-noop is incompatible with (left|down|up|right|next|prev)")
        assertEquals(parseCommand("move-node-to-monitor --fail-if-noop left").errorOrNil, "--fail-if-noop is incompatible with (left|down|up|right|next|prev)")
    }

    private func fullScreenOnLeft() -> (Workspace, Workspace, TestWindow) {
        let left = Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)
        let right = Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080)
        testMonitors = [
            MonitorImpl(monitorAppKitNsScreenScreensId: 1, name: "Left", rect: left, visibleRect: left),
            MonitorImpl(monitorAppKitNsScreenScreensId: 2, name: "Right", rect: right, visibleRect: right),
        ]
        rearrangeWorkspacesOnMonitors()
        let source = testMonitors[0].activeWorkspace
        let target = testMonitors[1].activeWorkspace
        let window = TestWindow.new(id: 1, parent: source.rootTilingContainer)
        window.layoutReason = .macos(prevParentKind: .tilingContainer, prevWorkspaceName: source.name)
        window.leaveTilesForMacos(source.macOsNativeFullscreenWindowsContainer, adaptiveWeight: WEIGHT_DOESNT_MATTER)

        return (source, target, window)
    }

    /// #82 distinguishes the fullscreen window from a different window behind it. Exercise the
    /// implicit hotkey target after an app switch, with both workspaces already visible.
    func testMovingTheNewlyFocusedWindowLeavesFullscreenAlone() async throws {
        let (source, target, video) = fullScreenOnLeft()
        let browser = TestWindow.new(id: 2, parent: source.rootTilingContainer)
        resetFocusCacheForTests()
        let previousApp = appForTests
        appForTests = TestApp.shared
        defer {
            TestApp.shared.focusedWindow = nil
            appForTests = previousApp
            resetFocusCacheForTests()
        }
        TestApp.shared.focusedWindow = video
        try await syncFocusFromMacOs()
        TestApp.shared.focusedWindow = browser
        try await syncFocusFromMacOs()
        XCTAssertTrue(focus.windowOrNil === browser)

        let result = try await parseCommand("move-node-to-monitor right").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode, 0)
        XCTAssertTrue(browser.nodeWorkspace === target)
        XCTAssertTrue(video.parent === source.macOsNativeFullscreenWindowsContainer)
    }

    /// The same refusal as `move-node-to-workspace`, which it goes through: a native-fullscreen window stays in
    /// its Space instead of becoming a tile on the other monitor.
    func testANativeFullscreenWindowIsRefused() async throws {
        let (source, target, window) = fullScreenOnLeft()
        let result = try await parseCommand("move-node-to-monitor --window-id 1 right").cmdOrDie.run(.defaultEnv, .emptyStdin)

        assertEquals(result.exitCode, 1)
        assertEquals(result.stderr, [moveOutMacosUnconventionalWindow])
        XCTAssertTrue(window.parent === source.macOsNativeFullscreenWindowsContainer, "the window moved")
        XCTAssertTrue(target.isEffectivelyEmpty)
    }
}
