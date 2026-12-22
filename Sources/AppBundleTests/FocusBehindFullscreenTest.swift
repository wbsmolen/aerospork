@testable import AppBundle
import Common
import XCTest

/// Issue #82: an app brought to the front while its window sits behind another app's native fullscreen window.
/// macOS reports that app as having no focused window, so focus stayed on the fullscreen window, and a binding
/// meant for the app's window acted on the fullscreen one, which cannot be moved.
@MainActor
final class FocusBehindFullscreenTest: XCTestCase {
    override func setUp() async throws {
        setUpWorkspacesForTests()
        resetFocusCacheForTests()
    }

    override func tearDown() async throws {
        appForTests = nil
        resetFocusCacheForTests()
    }

    private func run(_ command: String) async throws -> CmdResult {
        try await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
    }

    /// The reporter's trace, step for step: Safari (`TestApp.other`) plays a video in fullscreen on the workspace
    /// that also holds LibreWolf (`TestApp.shared`). LibreWolf comes to the front, macOS says it has no focused
    /// window, and the move binding should take LibreWolf's window.
    func testTheFrontAppsWindowBehindAFullscreenWindowTakesFocus() async throws {
        let workspace = focus.workspace
        let destination = addDisplay()
        TestWindow.new(id: 122, parent: workspace.rootTilingContainer, app: .other)
        let behind = TestWindow.new(id: 1540, parent: workspace.rootTilingContainer)
        let video = TestWindow.new(id: 1469, parent: workspace.macOsNativeFullscreenWindowsContainer, app: .other)
        XCTAssertTrue(video.focusWindow())

        appForTests = TestApp.shared // in front, with no focused window
        try await syncFocusFromMacOs()
        assertEquals(focus.windowOrNil?.windowId, behind.windowId)

        assertEquals(try await run("move-node-to-workspace \(destination.name)").exitCode, 0)
        XCTAssertTrue(behind.nodeWorkspace === destination)
        XCTAssertTrue(video.parent === workspace.macOsNativeFullscreenWindowsContainer)
    }

    private func addDisplay() -> Workspace {
        let rect = Rect(topLeftX: 1920 * CGFloat(testMonitors.count), topLeftY: 0, width: 1920, height: 1080)
        let display = MonitorImpl(monitorAppKitNsScreenScreensId: testMonitors.count + 1, name: "Side", rect: rect, visibleRect: rect)
        testMonitors.append(display)
        rearrangeWorkspacesOnMonitors()
        return display.activeWorkspace
    }

    func testTwoFullscreenDisplaysPreferTheOneWeJustLeft() async throws {
        let left = focus.workspace
        let right = addDisplay()
        let leftBrowser = TestWindow.new(id: 1, parent: left.rootTilingContainer)
        let rightBrowser = TestWindow.new(id: 2, parent: right)
        let leftVideo = TestWindow.new(id: 3, parent: left.macOsNativeFullscreenWindowsContainer, app: .other)
        let rightVideo = TestWindow.new(id: 4, parent: right.macOsNativeFullscreenWindowsContainer, app: .other)
        appForTests = TestApp.shared

        // Try both directions so dictionary order cannot make a wrong answer pass.
        for (video, browser) in [(leftVideo, leftBrowser), (rightVideo, rightBrowser)] {
            XCTAssertTrue(video.focusWindow())
            try await syncFocusFromMacOs()
            XCTAssertTrue(focus.windowOrNil === browser)
        }

        let third = addDisplay()
        let before = TestWindow.new(id: 5, parent: third.rootTilingContainer, app: .other)
        resetFocusCacheForTests()
        XCTAssertTrue(before.focusWindow())
        try await syncFocusFromMacOs()
        XCTAssertTrue(focus.windowOrNil === before)
    }

    func testFrontAppsOwnFullscreenWindowDoesNotRedirectFocus() async throws {
        let workspace = focus.workspace
        let before = TestWindow.new(id: 1, parent: workspace.rootTilingContainer, app: .other)
        TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        TestWindow.new(id: 3, parent: workspace.macOsNativeFullscreenWindowsContainer)
        XCTAssertTrue(before.focusWindow())
        appForTests = TestApp.shared
        try await syncFocusFromMacOs()
        XCTAssertTrue(focus.windowOrNil === before)
    }

    func testTimeoutDoesNotTriggerTheFullscreenFallback() async throws {
        let workspace = focus.workspace
        let video = TestWindow.new(id: 1, parent: workspace.macOsNativeFullscreenWindowsContainer, app: .other)
        TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        XCTAssertTrue(video.focusWindow())
        appForTests = TestApp.shared
        TestApp.shared.focusedWindowReadTimesOut = true
        defer { TestApp.shared.focusedWindowReadTimesOut = false }
        try await syncFocusFromMacOs()
        XCTAssertTrue(focus.windowOrNil === video)
    }

    /// Clicking the desktop puts Finder in front with no focused window. With no fullscreen window on screen,
    /// the window that had focus keeps it, as before.
    func testNoFullscreenWindowNoChange() async throws {
        let workspace = focus.workspace
        let before = TestWindow.new(id: 1, parent: workspace.rootTilingContainer, app: .other)
        TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        XCTAssertTrue(before.focusWindow())

        appForTests = TestApp.shared
        try await syncFocusFromMacOs()
        assertEquals(focus.windowOrNil?.windowId, before.windowId)
    }

    /// A hidden app's window is not behind the fullscreen window, so focus stays put.
    func testAHiddenWindowIsNotTaken() async throws {
        let workspace = focus.workspace
        let video = TestWindow.new(id: 1469, parent: workspace.macOsNativeFullscreenWindowsContainer, app: .other)
        TestWindow.new(id: 7, parent: workspace.macOsNativeHiddenAppsWindowsContainer)
        XCTAssertTrue(video.focusWindow())

        appForTests = TestApp.shared
        try await syncFocusFromMacOs()
        assertEquals(focus.windowOrNil?.windowId, video.windowId)
    }
}
