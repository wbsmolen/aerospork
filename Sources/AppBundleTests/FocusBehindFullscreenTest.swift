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
    }

    private func run(_ command: String) async throws -> CmdResult {
        try await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
    }

    /// The reporter's trace, step for step: Safari (`TestApp.other`) plays a video in fullscreen on the workspace
    /// that also holds LibreWolf (`TestApp.shared`). LibreWolf comes to the front, macOS says it has no focused
    /// window, and the move binding should take LibreWolf's window.
    func testTheFrontAppsWindowBehindAFullscreenWindowTakesFocus() async throws {
        let workspace = focus.workspace
        TestWindow.new(id: 122, parent: workspace.rootTilingContainer, app: .other)
        let behind = TestWindow.new(id: 1540, parent: workspace.rootTilingContainer)
        let video = TestWindow.new(id: 1469, parent: workspace.macOsNativeFullscreenWindowsContainer, app: .other)
        XCTAssertTrue(video.focusWindow())

        appForTests = TestApp.shared // in front, with no focused window
        try await syncFocusFromMacOs()
        assertEquals(focus.windowOrNil?.windowId, behind.windowId)

        assertEquals(try await run("move-node-to-workspace other").exitCode, 0)
        assertEquals(behind.nodeWorkspace?.name, "other")
        XCTAssertTrue(video.parent is MacosFullscreenWindowsContainer)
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
