@testable import AppBundle
import AppKit
import Common
import XCTest

/// Issue #97: a window macOS names and AeroSpork does not have. It must get another chance to register, and until
/// then nothing may be raised over it.
@MainActor
final class UnregisteredWindowTest: XCTestCase {
    private var left: Workspace!
    private var right: Workspace!

    override func setUp() async throws {
        setUpWorkspacesForTests()
        resetFocusCacheForTests()
        left = focus.workspace
        let rect = Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080)
        testMonitors.append(MonitorImpl(monitorAppKitNsScreenScreensId: 2, name: "Right", rect: rect, visibleRect: rect))
        rearrangeWorkspacesOnMonitors()
        right = testMonitors[1].activeWorkspace
        appForTests = TestApp.shared // the clicked app is in front
    }

    override func tearDown() async throws {
        TestApp.shared.focusedWindowIsUnregistered = false
        TestApp.shared.focusedWindowReadTimesOut = false
        appForTests = nil
        resetFocusCacheForTests()
    }

    private func click(onDesktop: Bool) async throws {
        try await GlobalObserver.clickedOnOtherMonitor(right, onDesktop: onDesktop, .forceRun)
    }

    // MARK: - Clicks

    /// The reporter's trace: a click on a Qt window AeroSpork did not have brought Finder up over it.
    func testAClickOnAWindowWeDoNotHaveRaisesNothing() async throws {
        TestWindow.new(id: 38381, parent: right.rootTilingContainer, app: .other)
        TestApp.shared.focusedWindowIsUnregistered = true
        try await click(onDesktop: false)
        assertNil(TestApp.other.focusedWindow)
        XCTAssertTrue(appForTests === TestApp.shared)
        XCTAssertTrue(focus.workspace === right, "the window lands on the focused workspace once it registers")
    }

    /// Focus may not have moved at all: the drag below, out of a busy app. The model must not leave the keyboard.
    func testAnAppThatDoesNotAnswerKeepsFocusUntilItDoes() async throws {
        let typing = TestWindow.new(id: 1, parent: left.rootTilingContainer)
        TestWindow.new(id: 2, parent: right.rootTilingContainer, app: .other)
        let clicked = TestWindow.new(id: 3, parent: right.rootTilingContainer)
        TestApp.shared.focusedWindow = typing
        try await syncFocusFromMacOs()
        TestApp.shared.focusedWindowReadTimesOut = true
        try await click(onDesktop: false)
        assertEquals(focus.windowOrNil?.windowId, typing.windowId)
        assertNil(TestApp.other.focusedWindow)

        TestApp.shared.focusedWindowReadTimesOut = false
        TestApp.shared.focusedWindow = clicked // it was a click, and the app answers now
        try await syncFocusFromMacOs()
        assertEquals(focus.windowOrNil?.windowId, clicked.windowId)
    }

    /// macOS named the clicked window all along, while the model went to an empty workspace, so the focus sync
    /// leaves it alone. The clicked window takes focus, not the most recent one.
    func testAClickOnTheWindowMacOsNeverLeftFocusesThatWindow() async throws {
        let clicked = TestWindow.new(id: 1, parent: right.rootTilingContainer)
        let recent = TestWindow.new(id: 2, parent: right.rootTilingContainer, app: .other)
        TestApp.shared.focusedWindow = clicked
        try await syncFocusFromMacOs()
        XCTAssertTrue(left.focusWorkspace())
        recent.markAsMostRecentChild() // after the switch, which marks the window it leaves
        try await click(onDesktop: false)
        assertEquals(focus.windowOrNil?.windowId, clicked.windowId)
        assertNil(TestApp.other.focusedWindow)
    }

    /// A selection dragged across the edge ends over the other monitor, and the keyboard stays where it was.
    func testADragThatEndsOnTheOtherMonitorKeepsFocus() async throws {
        let typing = TestWindow.new(id: 1, parent: left.rootTilingContainer)
        TestWindow.new(id: 2, parent: right.rootTilingContainer, app: .other)
        XCTAssertTrue(typing.focusWindow())
        TestApp.shared.focusedWindow = typing
        try await click(onDesktop: false)
        assertEquals(focus.windowOrNil?.windowId, typing.windowId)
        assertNil(TestApp.other.focusedWindow)
    }

    func testAClickOnTheDesktopStillBringsTheWorkspacesWindowForward() async throws {
        let window = TestWindow.new(id: 1, parent: right.rootTilingContainer, app: .other)
        try await click(onDesktop: true)
        assertEquals(focus.windowOrNil?.windowId, window.windowId)
        assertEquals(TestApp.other.focusedWindow?.windowId, window.windowId)
    }

    // MARK: - The window that dies

    func testOnlyAnAnsweredReadChangesWhetherTheKeyboardIsInAWindowWeDoNotHave() async throws {
        TestApp.shared.focusedWindowIsUnregistered = true
        try await syncFocusFromMacOs()
        XCTAssertTrue(nativeFocusIsUnregistered)

        TestApp.shared.focusedWindowReadTimesOut = true
        try await syncFocusFromMacOs()
        XCTAssertTrue(nativeFocusIsUnregistered)

        TestApp.shared.focusedWindowReadTimesOut = false
        TestApp.shared.focusedWindowIsUnregistered = false
        try await syncFocusFromMacOs()
        XCTAssertFalse(nativeFocusIsUnregistered)
    }

    /// The other half of the report: closing an extra window of the app raised another app over its main window.
    func testAWindowDeathDoesNotRaiseAnythingOverAWindowWeDoNotHave() throws {
        let body = try sourceBody("func garbageCollect(skipClosedWindowsCache", in: "Sources/AppBundle/tree/MacWindow.swift")
        XCTAssertTrue(body.contains("if !nativeFocusIsUnregistered { deadWindowFocus.windowOrNil?.nativeFocus() }"))
    }

    // MARK: - Commands that close

    private func assertCloseClosesNothing(line: UInt = #line) async throws {
        let before = Workspace.all.flatMap(\.allLeafWindowsRecursive).map(\.windowId)
        for command in ["close", "close-all-windows-but-current"] {
            let result = try await runSession(.hotkeyBinding, .forceRun) { try await self.run(command) }
            XCTAssertEqual(result.exitCode, 1, command, line: line)
            XCTAssertEqual(result.stderr, ["AeroSpork doesn't manage the focused window, so nothing was closed"], line: line)
        }
        XCTAssertEqual(Workspace.all.flatMap(\.allLeafWindowsRecursive).map(\.windowId), before, line: line)
    }

    /// The Settings window is in front, and `close` closed the window behind it.
    func testCloseDoesNotFallOnTheWindowBehindOneWeDoNotHave() async throws {
        let behind = TestWindow.new(id: 1, parent: left.rootTilingContainer)
        let other = TestWindow.new(id: 2, parent: left.rootTilingContainer)
        XCTAssertTrue(behind.focusWindow())
        TestApp.shared.focusedWindowIsUnregistered = true
        try await assertCloseClosesNothing()

        // An id names a window all the same, and so does a callback's environment.
        try await runSession(.hotkeyBinding, .forceRun) {
            _ = try await self.run("close --window-id 2")
            _ = try await self.run("close", .defaultEnv.copy(\.windowId, 1))
        }
        XCTAssertFalse(behind.isBound || other.isBound)
    }

    /// A terminal's dropdown window, for one, is a popup, which `focus` never names.
    func testCloseDoesNotFallOnTheWindowBehindAPopup() async throws {
        let behind = TestWindow.new(id: 1, parent: left.rootTilingContainer)
        TestWindow.new(id: 2, parent: left.rootTilingContainer)
        XCTAssertTrue(behind.focusWindow())
        let popup = TestWindow.new(id: 3, parent: macosPopupWindowsContainer)
        defer { popup.unbindFromParent() } // no test resets that container
        TestApp.shared.focusedWindow = popup
        try await assertCloseClosesNothing()
    }

    /// We know the app in front, if not its window, and it is not the one of the window `focus` still names.
    func testCloseWaitsForAnAppThatCameToTheFrontAndDoesNotAnswer() async throws {
        let behind = TestWindow.new(id: 1, parent: left.rootTilingContainer, app: .other)
        let busy = TestWindow.new(id: 2, parent: left.rootTilingContainer)
        XCTAssertTrue(behind.focusWindow())
        TestApp.shared.focusedWindowReadTimesOut = true
        try await assertCloseClosesNothing()

        // A busy app the user was in all along can still lose its window.
        TestApp.shared.focusedWindowReadTimesOut = false
        TestApp.shared.focusedWindow = busy
        try await syncFocusFromMacOs()
        TestApp.shared.focusedWindowReadTimesOut = true
        try await syncFocusFromMacOs()
        assertEquals(try await run("close").exitCode, 0)
        XCTAssertFalse(busy.isBound)
    }

    /// The click moves the model to the other workspace without raising anything there.
    func testCloseAfterAClickOnAWindowWeDoNotHaveClosesNothingEvenWhenItsAppStopsAnswering() async throws {
        XCTAssertTrue(TestWindow.new(id: 1, parent: left.rootTilingContainer).focusWindow())
        TestWindow.new(id: 2, parent: right.rootTilingContainer)
        TestApp.shared.focusedWindowIsUnregistered = true
        try await click(onDesktop: false)
        XCTAssertTrue(focus.workspace === right)
        TestApp.shared.focusedWindowReadTimesOut = true
        try await assertCloseClosesNothing()
    }

    /// A `focus` binding, then `close` before macOS carried the first one out.
    func testCloseFollowsAFocusRequestThatIsStillInFlight() async throws {
        let target = TestWindow.new(id: 1, parent: left.rootTilingContainer)
        XCTAssertTrue(target.focusWindow())
        TestApp.shared.focusedWindowIsUnregistered = true
        expectNativeFocus(target.windowId)
        try await syncFocusFromMacOs()
        assertEquals(try await run("close").exitCode, 0)
        XCTAssertFalse(target.isBound)
    }

    func testAnAppThatCannotRegisterIsNotReportedAsNoWindow() throws {
        let body = try sourceBody("private var focusedApp:", in: "Sources/AppBundle/getNativeFocusedWindow.swift")
        XCTAssertTrue(body.contains("if app == nil, MacApp.failedPids[front.processIdentifier] != nil { throw NativeFocusUnregistered() }"))
    }

    private func run(_ command: String, _ env: CmdEnv = .defaultEnv) async throws -> CmdResult {
        try await parseCommand(command).cmdOrDie.run(env, .emptyStdin)
    }

    // MARK: - Registration

    func testAWindowThatCannotRegisterIsNotReportedAsNoWindow() throws {
        let body = try sourceBody("func getFocusedWindow()", in: "Sources/AppBundle/tree/MacApp.swift")
        XCTAssertTrue(body.contains("throw NativeFocusUnregistered()"))
    }

    private func subscribe(_ answers: [AXError]) throws -> Set<String>? {
        let pid = ProcessInfo.processInfo.processIdentifier
        let keys = [kAXMovedNotification, kAXResizedNotification]
        return try $axTaskLocalAppThreadToken.withValue(AxAppThreadToken(pid: pid, idForDebug: "test")) {
            let observer = try XCTUnwrap(AXObserver.new(pid, axNotified))
            var answers = answers
            return AxSubscription.subscribe(observer, AXUIElementCreateApplication(pid), keys, windowId: 1) { _, _, _, _ in answers.removeFirst() }?.notifKeys
        }
    }

    /// An add that timed out was carried out later, so macOS answers "already registered" from then on.
    func testANotificationMacOsAlreadyRegisteredCountsAsSubscribed() throws {
        assertEquals(try subscribe([.success, .cannotComplete]), nil)
        assertEquals(try subscribe([.notificationAlreadyRegistered, .success]), [kAXMovedNotification, kAXResizedNotification])
        assertEquals(try subscribe([.success, .notificationUnsupported]), nil)
    }
}
