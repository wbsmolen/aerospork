@testable import AppBundle
import Common
import XCTest

/// A new window has to be managed without the user clicking it (#40).
///
/// Rules that send an app to its workspace and tile it took effect only once the window was clicked.
/// Two paths ended in "nothing happens until something else refreshes": an app whose AX subscription
/// failed while it was still launching (it sends no events, so nothing ever retried), and a window
/// that looked like a popup when it first appeared (re-checked only on some later refresh). A third
/// path could run a rule halfway: a refresh cancelled between `layout tiling` and
/// `move-node-to-workspace` left the window registered, so the rest never ran.
@MainActor
final class WindowDetectionRetryTest: XCTestCase {
    func testAFailedRegistrationSchedulesItsRetry() throws {
        let body = try sourceBody("static func getOrRegister(_ nsApp: NSRunningApplication)", in: "Sources/AppBundle/tree/MacApp.swift")
        let failure = try XCTUnwrap(body.range(of: "failedPids[pid] = (nextAttempt:"))
        let retry = try XCTUnwrap(body.range(of: "scheduleFollowUpRefresh(after: backoff"), "a failed registration no longer schedules a look back")
        XCTAssertLessThan(failure.lowerBound, retry.lowerBound)
    }

    func testAWindowThatArrivesLookingLikeAPopupIsLookedAtAgain() throws {
        let body = try sourceBody("static func getOrRegister(windowId: UInt32", in: "Sources/AppBundle/tree/MacWindow.swift")
        XCTAssertTrue(body.contains("if window.isPopup {"))
        XCTAssertTrue(body.contains(#"scheduleFollowUpRefresh(after: 1, "popupRecheck")"#))
    }

    /// Promoted a second or three after it appeared, by when the user may have switched away.
    func testAPopupThatTurnsOutToBeAWindowGoesWhereItAppeared() throws {
        let body = try sourceBody("private func validateStillPopups", in: "Sources/AppBundle/normalizeLayoutReason.swift")
        XCTAssertTrue(body.contains("popup.workspaceNameAtRegistration"))
        XCTAssertFalse(body.contains("relayoutWindow(on: focus.workspace)"))
    }

    /// `close` may only raise an unsaved-changes sheet. Skipping the cache brought the window back as a
    /// new one, on the focused workspace, with its rules run a second time.
    func testAWindowThatSurvivesItsCloseIsPutBack() throws {
        let body = try sourceBody("override func closeAxWindow()", in: "Sources/AppBundle/tree/MacWindow.swift")
        XCTAssertTrue(body.contains("garbageCollect(skipClosedWindowsCache: false)"))
    }

    // MARK: - A rule, once started, runs to the end

    /// What every AX round trip inside a window rule does -- `checkCancellation` -- must not stop the
    /// rule once its window is registered.
    func testTheShieldFinishesWorkItsCancelledCallerStarted() async {
        @MainActor final class Box { var finished = false }
        let box = Box()
        let caller = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            try await shieldedFromCancellation {
                try checkCancellation()
                box.finished = true
            }
        }
        _ = await caller.result
        XCTAssertTrue(box.finished, "a cancelled refresh stopped a window rule halfway")
    }

    func testWindowRulesRunShieldedEverywhereTheyRun() throws {
        let sites = [
            ("Sources/AppBundle/tree/MacWindow.swift", "static func getOrRegister(windowId: UInt32"),
            ("Sources/AppBundle/normalizeLayoutReason.swift", "private func validateStillPopups"),
        ]
        for (file, declaration) in sites {
            let body = try sourceBody(declaration, in: file)
            let shield = try XCTUnwrap(body.range(of: "shieldedFromCancellation {"), "\(file): window rules run unshielded")
            let rules = try XCTUnwrap(body.range(of: "tryOnWindowDetected("), "\(file): \(declaration) no longer runs window rules")
            XCTAssertLessThan(shield.lowerBound, rules.lowerBound, "\(file): window rules run before the shield")
        }
    }

    /// The move ends the rule and takes the window off the workspace the rest of it worked on, so a
    /// cancellation that stopped short of it would leave the window fullscreen on the wrong monitor.
    func testARuleEndingInMoveNodeToMonitorRunsToTheEndUnderCancellation() async throws {
        setUpWorkspacesForTests()
        let savedMonitors = testMonitors
        defer {
            testMonitors = savedMonitors
            config.onWindowDetected = []
        }
        let left = Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080)
        let right = Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080)
        testMonitors = [
            MonitorImpl(monitorAppKitNsScreenScreensId: 1, name: "Left", rect: left, visibleRect: left),
            MonitorImpl(monitorAppKitNsScreenScreensId: 2, name: "Right", rect: right, visibleRect: right),
        ]
        config.onWindowDetected = [
            WindowDetectedCallback(rawRun: ["fullscreen on", "move-node-to-monitor right"].map { parseCommand($0).cmdOrDie }),
        ]
        let window = TestWindow.new(id: 1, parent: focus.workspace.rootTilingContainer)
        let target = testMonitors[1].activeWorkspace
        XCTAssertFalse(window.nodeWorkspace === target, "the test needs the window to start on the other monitor")

        let caller = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            try await shieldedFromCancellation { try await tryOnWindowDetected(window) }
        }
        _ = await caller.result

        XCTAssertTrue(window.isFullscreen)
        assertEquals(window.nodeWorkspace?.name, target.name, additionalMsg: "a cancelled refresh stopped the rule before its move")
    }

    /// The same for the scratchpad: a rule cut short before its move would leave the window floating on screen.
    func testARuleEndingInMoveNodeToScratchpadRunsToTheEndUnderCancellation() async throws {
        setUpWorkspacesForTests()
        defer { config.onWindowDetected = [] }
        config.onWindowDetected = [
            WindowDetectedCallback(rawRun: ["layout floating", "move-node-to-scratchpad"].map { parseCommand($0).cmdOrDie }),
        ]
        let window = TestWindow.new(id: 1, parent: focus.workspace.rootTilingContainer)

        let caller = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            try await shieldedFromCancellation { try await tryOnWindowDetected(window) }
        }
        _ = await caller.result

        XCTAssertTrue(window.parent === scratchpadContainer, "a cancelled refresh stopped the rule before its move")
        XCTAssertTrue(window.isScratchpad)
    }

    /// A rule runs once, when a window first appears. Running it again after a restart undid a move made
    /// by hand since, so a window AeroSpork remembers only runs the rules that ask for startup.
    func testARememberedWindowOnlyRunsRulesThatAskForStartup() async throws {
        setUpWorkspacesForTests()
        var startupOnly = WindowDetectedCallbackMatcher()
        startupOnly.duringAeroSporkStartup = true
        config.onWindowDetected = [
            WindowDetectedCallback(rawRun: [parseCommand("move-node-to-workspace everyTime").cmdOrDie]),
            WindowDetectedCallback(matcher: startupOnly, rawRun: [parseCommand("move-node-to-workspace startup").cmdOrDie]),
        ]
        let remembered = TestWindow.new(id: 1, parent: focus.workspace.rootTilingContainer)
        let new = TestWindow.new(id: 2, parent: focus.workspace.rootTilingContainer)

        try await $_isStartup.withValue(true) {
            try await tryOnWindowDetected(remembered, onlyStartupRules: true)
            try await tryOnWindowDetected(new)
        }

        assertEquals(remembered.nodeWorkspace?.name, "startup")
        assertEquals(new.nodeWorkspace?.name, "everyTime")
        config.onWindowDetected = []
    }

    /// Each title read is an AX round trip, so every title rule shares one.
    func testTitleRulesReadTheTitleOnce() async throws {
        setUpWorkspacesForTests()
        var byTitle = WindowDetectedCallbackMatcher()
        byTitle.windowTitleRegexSubstring = try Regex("TestWindow")
        config.onWindowDetected = [
            WindowDetectedCallback(matcher: byTitle, checkFurtherCallbacks: true, rawRun: [parseCommand("move-node-to-workspace first").cmdOrDie]),
            WindowDetectedCallback(matcher: byTitle, rawRun: [parseCommand("move-node-to-workspace second").cmdOrDie]),
        ]
        defer { config.onWindowDetected = [] }
        let window = TestWindow.new(id: 1, parent: focus.workspace.rootTilingContainer)

        try await tryOnWindowDetected(window)

        assertEquals(window.nodeWorkspace?.name, "second") // both rules matched
        assertEquals(window.titleReads, 1)
    }

    /// The regex backtracks on the main actor against text the app chose, so it sees a bounded prefix.
    func testATitleRuleReadsABoundedPrefixOfTheTitle() async throws {
        setUpWorkspacesForTests()
        var byTitle = WindowDetectedCallbackMatcher()
        byTitle.windowTitleRegexSubstring = try Regex("needle")
        let rule = WindowDetectedCallback(matcher: byTitle, rawRun: [])
        let window = TestWindow.new(id: 1, parent: focus.workspace.rootTilingContainer)
        let limit = WindowDetectedCallback.matchedTextLimit
        let inside = String(repeating: "x", count: limit - 6) + "needle"
        let atTheLimit = try await rule.matches(window, title: { inside })
        let pastTheLimit = try await rule.matches(window, title: { "x" + inside })
        let farPast = try await rule.matches(window, title: { String(repeating: "x", count: limit) + "needle" })
        XCTAssertTrue(atTheLimit)
        XCTAssertFalse(pastTheLimit, "the needle ends past the limit")
        XCTAssertFalse(farPast)
    }

    /// A status bar asks what is on screen all the time, and that isn't anyone changing a layout.
    func testOnlyQueriesLeaveARestoreRunning() {
        for query in ["list-windows --all", "list-workspaces --all", "list-monitors", "list-apps", "config --major-keys"] {
            XCTAssertTrue(parseCommand(query).cmdOrDie.isQuery, query)
        }
        for change in ["move left", "layout tiles", "workspace 1", "resize width +1"] {
            XCTAssertFalse(parseCommand(change).cmdOrDie.isQuery, change)
        }
    }
}
