@testable import AppBundle
import Common
import Foundation
import XCTest

/// `updateFocusCache` is the one place macOS is allowed to overwrite the model's idea of focus.
/// That is correct for a user clicking a window, and wrong for the echo of a focus request we just
/// issued ourselves -- the two arrive through the same channel and used to be indistinguishable.
@MainActor
final class FocusCacheTest: XCTestCase {
    override func setUp() async throws {
        setUpWorkspacesForTests()
        resetFocusCacheForTests()
    }

    /// The reported bug. Switching to a workspace landed focus -- and therefore the active
    /// workspace, and therefore `move-mouse` -- on a different monitor entirely.
    ///
    /// `MacApp.nativeFocus` raises the target window and activates its app asynchronously, and
    /// `runSession` starts another refresh straight after. In that gap an app can still report its
    /// PREVIOUS frontmost window as focused. If that window lives on another workspace, adopting it
    /// undoes the switch. Only reproducible when both workspaces hold windows of the same app,
    /// which is why it looked intermittent rather than broken.
    func testAnAppEchoingItsOldWindowDoesNotUndoAWorkspaceSwitch() {
        let target = TestWindow.new(id: 1, parent: Workspace.get(byName: "target").rootTilingContainer)
        let stale = TestWindow.new(id: 2, parent: Workspace.get(byName: "elsewhere").rootTilingContainer)

        XCTAssertTrue(target.focusWindow())
        expectNativeFocus(target.windowId) // what MacApp.nativeFocus records before issuing the AX calls

        updateFocusCache(stale) // the app answers with its own, older window
        assertEquals(focus.windowOrNil?.windowId, target.windowId, additionalMsg: "the in-flight focus request was overridden")
        assertEquals(focus.workspace.name, "target")
    }

    /// ...and once macOS agrees, a real user focus change is honoured again. Without this the guard
    /// would be a focus lock rather than a race fix.
    func testFocusFollowsMacOsAgainOnceTheRequestIsAcknowledged() {
        let target = TestWindow.new(id: 1, parent: Workspace.get(byName: "target").rootTilingContainer)
        let other = TestWindow.new(id: 2, parent: Workspace.get(byName: "elsewhere").rootTilingContainer)

        XCTAssertTrue(target.focusWindow())
        expectNativeFocus(target.windowId)
        updateFocusCache(target) // macOS catches up

        updateFocusCache(other) // now the user clicks a window on the other workspace
        assertEquals(focus.windowOrNil?.windowId, other.windowId)
        assertEquals(focus.workspace.name, "elsewhere")
    }

    /// The safety valve. A request macOS silently drops must not wedge focus tracking forever, so
    /// the guard expires and control returns to macOS -- the pre-fix behaviour, which is the right
    /// thing to fall back to.
    func testAnUnacknowledgedRequestExpiresInsteadOfLockingFocus() {
        let target = TestWindow.new(id: 1, parent: Workspace.get(byName: "target").rootTilingContainer)
        let other = TestWindow.new(id: 2, parent: Workspace.get(byName: "elsewhere").rootTilingContainer)

        XCTAssertTrue(target.focusWindow())
        expectNativeFocus(target.windowId, deadline: Date().addingTimeInterval(-1)) // already expired

        updateFocusCache(other)
        assertEquals(focus.windowOrNil?.windowId, other.windowId, additionalMsg: "focus stayed locked after the grace period")
    }

    /// No refresh between a dropped request and cmd-tab to its target, well past the deadline.
    func testAnExpiredRequestDoesNotConsumeCmdTabToItsTarget() {
        let a = TestWindow.new(id: 1, parent: focus.workspace.rootTilingContainer)
        let b = TestWindow.new(id: 2, parent: Workspace.get(byName: "b").rootTilingContainer, app: .other)
        updateFocusCache(a)
        XCTAssertTrue(b.focusWindow())
        expectNativeFocus(b.windowId, deadline: .distantPast)
        XCTAssertTrue(Workspace.get(byName: "empty").focusWorkspace())
        b.isHiddenInCornerForTest = true

        updateFocusCache(b)
        XCTAssertTrue(focus.windowOrNil === b)
    }

    /// The front app keeps its key window but briefly reports no focused window, including on the
    /// read just before the switch. Its next answer must not bring the parked window back (#102).
    func testSameAppReportingNoWindowAcrossASwitchDoesNotUndoIt() async throws {
        let a = TestWindow.new(id: 1, parent: focus.workspace.rootTilingContainer)
        let empty = Workspace.get(byName: "empty")
        appForTests = TestApp.shared
        defer { appForTests = nil }
        TestApp.shared.focusedWindow = a
        try await syncFocusFromMacOs()

        TestApp.shared.focusedWindow = nil
        try await syncFocusFromMacOs()
        XCTAssertTrue(empty.focusWorkspace())
        a.isHiddenInCornerForTest = true
        try await syncFocusFromMacOs()
        TestApp.shared.focusedWindow = a
        try await syncFocusFromMacOs()
        XCTAssertTrue(focus.workspace === empty)

        // Switching via a different app with no windows must still let cmd-tab return to A.
        appForTests = TestApp.other
        try await syncFocusFromMacOs()
        appForTests = TestApp.shared
        try await syncFocusFromMacOs()
        XCTAssertTrue(focus.windowOrNil === a)
    }

    func testReturningFromAnUnregisteredWindowOfTheSameAppFollowsFocus() async throws {
        let a = TestWindow.new(id: 1, parent: focus.workspace.rootTilingContainer)
        appForTests = TestApp.shared
        defer {
            TestApp.shared.focusedWindowIsUnregistered = false
            appForTests = nil
        }
        TestApp.shared.focusedWindow = a
        try await syncFocusFromMacOs()
        XCTAssertTrue(Workspace.get(byName: "empty").focusWorkspace())
        a.isHiddenInCornerForTest = true
        TestApp.shared.focusedWindowIsUnregistered = true
        try await syncFocusFromMacOs()
        TestApp.shared.focusedWindowIsUnregistered = false
        try await syncFocusFromMacOs()
        XCTAssertTrue(focus.windowOrNil === a)
    }

    /// The empty workspace sends no new request. A late answer for B must not undo the switch,
    /// but cmd-tab to A must still work even though both windows are parked.
    func testALateAnswerToOurOwnRequestDoesNotUndoASwitchToAnEmptyWorkspace() {
        let a = TestWindow.new(id: 1, parent: Workspace.get(byName: "a").rootTilingContainer)
        let b = TestWindow.new(id: 2, parent: Workspace.get(byName: "b").rootTilingContainer, app: .other)
        XCTAssertTrue(a.focusWindow())
        updateFocusCache(a)

        XCTAssertTrue(b.focusWindow())
        a.isHiddenInCornerForTest = true
        expectNativeFocus(b.windowId)
        updateFocusCache(a) // still in flight
        XCTAssertTrue(Workspace.get(byName: "empty").focusWorkspace())
        b.isHiddenInCornerForTest = true
        updateFocusCache(b) // macOS agrees, late
        assertEquals(focus.workspace.name, "empty")
        updateFocusCache(b) // the next refresh still names B
        assertEquals(focus.workspace.name, "empty")

        updateFocusCache(a)
        assertEquals(focus.workspace.name, "a")
        XCTAssertTrue(focus.windowOrNil === a)
    }

    /// From an empty workspace, cmd-tab to an app whose window is on a hidden workspace goes to that window.
    /// Staying put would leave the keyboard in a window nobody can see.
    func testCmdTabFromAnEmptyWorkspaceGoesToTheWindow() {
        let a = TestWindow.new(id: 1, parent: Workspace.get(byName: "a").rootTilingContainer)
        let b = TestWindow.new(id: 2, parent: Workspace.get(byName: "b").rootTilingContainer, app: .other)
        XCTAssertTrue(a.focusWindow())
        b.isHiddenInCornerForTest = true
        updateFocusCache(a)
        XCTAssertTrue(Workspace.get(byName: "empty").focusWorkspace())
        a.isHiddenInCornerForTest = true
        updateFocusCache(a) // macOS goes on naming the window we left
        assertEquals(focus.workspace.name, "empty")

        updateFocusCache(b)
        assertEquals(focus.workspace.name, "b")
        XCTAssertTrue(focus.windowOrNil === b)
    }

    /// A window that macOS focuses at our request while it is still in a container outside every workspace, as
    /// an app that was just unhidden can be, takes focus once it is back on its own.
    func testAnAnswerForAWindowThatCannotTakeFocusYetIsRetried() {
        let a = TestWindow.new(id: 1, parent: Workspace.get(byName: "a").rootTilingContainer)
        let b = TestWindow.new(id: 2, parent: macosMinimizedWindowsContainer)
        XCTAssertTrue(a.focusWindow())
        updateFocusCache(a)

        expectNativeFocus(b.windowId)
        updateFocusCache(b)
        assertEquals(focus.workspace.name, "a")

        b.bind(to: Workspace.get(byName: "b").rootTilingContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        updateFocusCache(b)
        assertEquals(focus.workspace.name, "b")
    }
}
