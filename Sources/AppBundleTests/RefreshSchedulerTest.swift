@testable import AppBundle
import Common
import XCTest

/// Not on wall clock beyond the delays themselves: every wait is on a condition, with a generous ceiling.
@MainActor
final class RefreshSchedulerTest: XCTestCase {
    private final class Recorder {
        var started: [RefreshRequest] = []
        var finished = 0
        var cancelled = 0
        var hold = false
    }

    private func scheduler(_ recorder: Recorder, abandonAfter: Duration = .seconds(60)) -> RefreshScheduler {
        RefreshScheduler(delay: .milliseconds(5), abandonAfter: abandonAfter) { request in
            recorder.started.append(request)
            while recorder.hold, !Task.isCancelled { await Task.yield() }
            if Task.isCancelled { recorder.cancelled += 1 } else { recorder.finished += 1 }
        }
    }

    private func until(_ condition: @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            if ContinuousClock.now > deadline { return XCTFail("timed out", file: file, line: line) }
            try? await Task.sleep(for: .milliseconds(1))
        }
    }

    private func request(_ event: RefreshSessionEvent = .globalObserver("x"), unlocked: Bool = false, preLayout: Bool = false) -> RefreshRequest {
        RefreshRequest(event: event, screenIsDefinitelyUnlocked: unlocked, optimisticallyPreLayoutWorkspaces: preLayout)
    }

    func testABurstBecomesOneRefreshAndKeepsEveryFlag() async {
        let recorder = Recorder()
        let scheduler = scheduler(recorder)
        scheduler.request(request(unlocked: true))
        scheduler.request(request(preLayout: true))
        scheduler.request(request())
        await until { recorder.finished == 1 }
        try? await Task.sleep(for: .milliseconds(30))
        assertEquals(recorder.started.count, 1)
        assertEquals(recorder.started[0].screenIsDefinitelyUnlocked, true)
        assertEquals(recorder.started[0].optimisticallyPreLayoutWorkspaces, true)
    }

    func testStartupSurvivesTheEventsThatMergeAfterIt() {
        var merged = request(.startup)
        merged.merge(request(.ax("moved")))
        assertEquals(merged.event.isStartup, true)
        var late = request(.ax("moved"))
        late.merge(request(.startup))
        assertEquals(late.event.isStartup, true)
    }

    /// The starvation this replaced: an event stream cancelled every refresh before it could finish.
    func testAnEventNeverCancelsARunningRefreshAndRunsOnceAfterIt() async {
        let recorder = Recorder()
        recorder.hold = true
        let scheduler = scheduler(recorder)
        scheduler.request(request())
        await until { recorder.started.count == 1 }
        for _ in 0 ..< 5 {
            scheduler.request(request())
            try? await Task.sleep(for: .milliseconds(10))
        }
        assertEquals(recorder.started.count, 1)
        assertEquals(recorder.cancelled, 0)
        recorder.hold = false
        await until { recorder.started.count == 2 && recorder.finished == 2 }
        assertEquals(recorder.cancelled, 0)
    }

    func testASessionCancelsARunningRefreshAndHoldsBackTheNext() async {
        let recorder = Recorder()
        recorder.hold = true
        let scheduler = scheduler(recorder)
        scheduler.request(request())
        await until { recorder.started.count == 1 }

        let session = scheduler.sessionWillStart()
        await until { recorder.cancelled == 1 }
        scheduler.request(request())
        try? await Task.sleep(for: .milliseconds(30))
        assertEquals(recorder.started.count, 1) // nothing starts underneath a session

        recorder.hold = false
        scheduler.sessionDidEnd(session)
        await until { recorder.started.count == 2 && recorder.finished == 1 }
    }

    /// A request cancelled by a session starting must still happen once the session is over.
    func testASessionDoesNotLoseARefreshThatWasWaiting() async {
        let recorder = Recorder()
        let scheduler = scheduler(recorder)
        scheduler.request(request(unlocked: true))
        let session = scheduler.sessionWillStart()
        try? await Task.sleep(for: .milliseconds(30))
        assertEquals(recorder.started.count, 0)
        scheduler.sessionDidEnd(session)
        await until { recorder.finished == 1 }
        assertEquals(recorder.started[0].screenIsDefinitelyUnlocked, true)
    }

    /// A session body that awaits something that never returns: the gate lets the next session in, and the
    /// scheduler must stop waiting for it too, or no refresh runs again while hotkeys keep working.
    func testASessionThatNeverEndsStopsHoldingBackRefreshes() async {
        let recorder = Recorder()
        let scheduler = scheduler(recorder, abandonAfter: .milliseconds(20))
        let start = ContinuousClock.now
        scheduler.sessionDidAcquireGate(scheduler.sessionWillStart()) // and never ends
        scheduler.request(request())
        await until { recorder.finished == 1 }
        XCTAssertGreaterThanOrEqual(ContinuousClock.now - start, .milliseconds(20))
    }

    /// Only a session holding the gate can be wedged; one still waiting for it is waiting on that one.
    func testAQueuedSessionDoesNotExpire() async {
        let recorder = Recorder()
        let scheduler = scheduler(recorder, abandonAfter: .milliseconds(20))
        let queued = scheduler.sessionWillStart()
        scheduler.request(request())
        try? await Task.sleep(for: .milliseconds(60))
        assertEquals(recorder.started.count, 0)
        scheduler.sessionDidEnd(queued)
        await until { recorder.finished == 1 }
    }

    /// An abandoned session's `defer` still runs, late. It must not end the session that holds the gate now.
    func testALateEndOfAnAbandonedSessionDoesNotFreeALiveOne() async {
        let recorder = Recorder()
        let scheduler = scheduler(recorder, abandonAfter: .milliseconds(200))
        let wedged = scheduler.sessionWillStart()
        scheduler.sessionDidAcquireGate(wedged)
        scheduler.request(request())
        await until { recorder.finished == 1 } // dropped

        let live = scheduler.sessionWillStart()
        scheduler.sessionDidAcquireGate(live)
        scheduler.sessionDidEnd(wedged)
        scheduler.request(request())
        try? await Task.sleep(for: .milliseconds(20))
        assertEquals(recorder.started.count, 1) // nothing starts underneath the live session

        scheduler.sessionDidEnd(live)
        await until { recorder.finished == 2 }
    }

    /// The overlap a dropped session allows: its body holds a window across an await, a refresh collects the
    /// window meanwhile, and then the body binds it where it was going. Nothing collects a window twice, so
    /// that tile stayed for good, with no window behind it.
    func testAWindowCollectedUnderAnAbandonedSessionGetsNoTileBack() async throws {
        setUpWorkspacesForTests()
        let workspace = Workspace.get(byName: "a")
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        let scheduler = RefreshScheduler(delay: .milliseconds(5), abandonAfter: .milliseconds(20)) { _ in
            if window.parent != nil { window.unbindForGood() } // what `refresh` does to a window no app lists
        }
        let session = scheduler.sessionWillStart()
        scheduler.sessionDidAcquireGate(session)
        scheduler.request(request())
        await until { window.parent == nil } // the session's await outlasted `abandonAfter`

        window.bind(to: workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        scheduler.sessionDidEnd(session)

        XCTAssertNil(window.parent, "a collected window took a tile again")
        assertEquals(workspace.rootTilingContainer.children.map { ($0 as? Window)?.windowId }, [2])
        let collect = try sourceBody("func garbageCollect(skipClosedWindowsCache: Bool)", in: "Sources/AppBundle/tree/MacWindow.swift")
        XCTAssertTrue(collect.contains("unbindForGood()"), "a refresh collects windows without marking them")
    }

    func testAWedgedRefreshDoesNotEndRefreshesForGood() async {
        let recorder = Recorder()
        recorder.hold = true
        let scheduler = scheduler(recorder, abandonAfter: .milliseconds(20))
        scheduler.request(request())
        await until { recorder.started.count == 1 }
        try? await Task.sleep(for: .milliseconds(30))
        recorder.hold = false
        scheduler.request(request())
        await until { recorder.started.count == 2 }
    }

    // MARK: - Sessions run one at a time

    func testSessionsRunInTheOrderTheyArrivedWithoutOverlapping() async {
        let gate = FifoGate()
        var log: [String] = []
        var tasks: [Task<Void, Never>] = []
        for name in ["a", "b", "c"] {
            tasks.append(Task { @MainActor in
                let ticket = await gate.enter()
                log.append("\(name)-in")
                await Task.yield()
                await Task.yield()
                log.append("\(name)-out")
                gate.leave(ticket)
            })
            await Task.yield()
        }
        for task in tasks { await task.value }
        assertEquals(log, ["a-in", "a-out", "b-in", "b-out", "c-in", "c-out"])
    }

    func testAWedgedSessionDoesNotHoldEveryoneElseUpForever() async {
        let gate = FifoGate(abandonAfter: .milliseconds(10))
        _ = await gate.enter() // never leaves
        let second = await gate.enter()
        gate.leave(second)
        let third = await gate.enter() // a late `leave` from the first must not free this one's hold
        gate.leave(third)
    }

    /// `FifoGate` deadlocks on a session that awaits another, so nothing a session runs may start one.
    func testNoCommandStartsANestedSession() throws {
        for url in try sourceFiles(in: "Sources/AppBundle/command") {
            let source = try String(contentsOf: url, encoding: .utf8)
            XCTAssertFalse(withoutComments(source).contains("runSession("), "\(url.lastPathComponent) would deadlock on sessionGate")
        }
    }

    // MARK: - Wiring (needs real apps, so pinned in the source)

    /// App activation and mouse-up lay out twice. The first pass parks only what left the screen, or its hide jobs
    /// for windows parked already queue ahead of the enumeration on each app's thread; the second re-checks all.
    func testOnlyThePreLayoutSkipsWindowsParkedAlready() throws {
        let body = try sourceBody("func runRefreshSessionBlocking(", in: "Sources/AppBundle/layout/refresh.swift")
        let pre = try XCTUnwrap(body.range(of: "optimisticallyPreLayoutWorkspaces { try await layoutWorkspaces(parkOnlyUnparked: true) }"))
        let full = try XCTUnwrap(body.range(of: "if shouldLayoutWorkspaces { try await layoutWorkspaces() }"))
        XCTAssertLessThan(pre.lowerBound, full.lowerBound)
    }

    func testARefreshDoesNotAskLaunchServicesAboutEveryProcess() throws {
        let body = try sourceBody("static func refreshAllAndGetAliveWindowIds", in: "Sources/AppBundle/tree/MacApp.swift")
        XCTAssertFalse(body.contains("activationPolicy"))
        XCTAssertFalse(body.contains("runningApplications"))
    }

    /// Its comment promised one comparison, and it was a round trip to LaunchServices on every refresh.
    func testARefreshDoesNotAskLaunchServicesAboutItself() throws {
        let body = try sourceBody("@MainActor func syncAppVisibility()", in: "Sources/AppBundle/ui/TrayMenuModel.swift")
        XCTAssertFalse(body.contains("NSApp.activationPolicy()"))
    }

    /// Reading `localizedName` asks LaunchServices, and the menu bar lists every window's app per refresh.
    /// Any computed `name` brings that back, not only the one spelling that used to be there.
    func testAnAppsNameIsKeptNotAskedFor() throws {
        let source = try String(contentsOf: projectRoot.appending(path: "Sources/AppBundle/tree/MacApp.swift"), encoding: .utf8)
        XCTAssertTrue(source.contains("let name: String?"), "MacApp.name must be stored once, not computed on every read")
    }

    /// An app that turns regular without launching or activating. The sweep is how it gets noticed.
    func testASweepOnlyReportsAppsItDidNotKnow() throws {
        let app = NSRunningApplication.current
        try XCTSkipIf(app.activationPolicy == .regular, "this runner is already regular")
        MacApp.noteAppChanged(app) // not regular, so not known
        defer { MacApp.noteAppChanged(app) }

        XCTAssertTrue(MacApp.noteRegularApps([app]))
        XCTAssertFalse(MacApp.noteRegularApps([app]))
    }

    func testOneWindowListAnswersForEveryWindowItNames() throws {
        let body = try sourceBody("private func refreshAndGetAliveWindowIds", in: "Sources/AppBundle/tree/MacApp.swift")
        let listed = try XCTUnwrap(body.range(of: "if listedIds.contains($0.key)"), "a listed window is asked about one by one")
        let alive = try XCTUnwrap(body.range(of: "return true", range: listed.upperBound ..< body.endIndex))
        let perWindow = try XCTUnwrap(body.range(of: "isDestroyed()"))
        XCTAssertLessThan(alive.lowerBound, perWindow.lowerBound)
    }

    /// The WindowServer verdict acts only where AX cannot answer: before the timeout shortcut that keeps every
    /// window, and never against an app that lists the window.
    func testAWindowGoneFromWindowServerIsDroppedBeforeTheTimeoutKeepsIt() throws {
        let body = try sourceBody("private func refreshAndGetAliveWindowIds", in: "Sources/AppBundle/tree/MacApp.swift")
        let dead = try XCTUnwrap(body.range(of: "if pendingDead.contains($0.key) && !listedIds.contains($0.key) { return false }"))
        let timeout = try XCTUnwrap(body.range(of: "if timedOut { return true }"))
        XCTAssertLessThan(dead.lowerBound, timeout.lowerBound, "a timed-out app keeps a window WindowServer destroyed")
    }

    /// About 1.5 ms a read: the 30 s sweep pays it, a 50 ms-debounced refresh must not.
    func testWindowServerIsReadByTheSweepNotByARefresh() throws {
        let refresh = try sourceBody("private func refresh() async throws", in: "Sources/AppBundle/layout/refresh.swift")
        let pass = try sourceBody("static func refreshAllAndGetAliveWindowIds(", in: "Sources/AppBundle/tree/MacApp.swift")
        let perApp = try sourceBody("private func refreshAndGetAliveWindowIds", in: "Sources/AppBundle/tree/MacApp.swift")
        for body in [refresh, pass, perApp] {
            XCTAssertFalse(body.contains("windowServerWindowIds()"))
            XCTAssertFalse(body.contains("noteWindowsGoneFromWindowServer()"))
        }
        let sweep = try sourceBody("static func startRegularAppSweep()", in: "Sources/AppBundle/tree/MacApp.swift")
        XCTAssertTrue(sweep.contains("noteWindowsGoneFromWindowServer()"))
        let note = try sourceBody("static func noteWindowsGoneFromWindowServer()", in: "Sources/AppBundle/tree/MacApp.swift")
        let registered = try XCTUnwrap(note.range(of: "Set(MacWindow.allWindowsMap.keys)"))
        let read = try XCTUnwrap(note.range(of: "windowServerWindowIds()"))
        XCTAssertLessThan(registered.lowerBound, read.lowerBound, "a window registered after the read would look dead")
    }

    /// While the screen is locked Accessibility can stop listing every window. Only WindowServer's word counts then,
    /// or the panes come back empty after unlock.
    func testALockedScreenCollectsOnlyWindowsWindowServerSaysAreGone() {
        assertEquals(shouldCollect(7, provenDead: [], screenIsLocked: false), true)
        assertEquals(shouldCollect(7, provenDead: [], screenIsLocked: true), false)
        assertEquals(shouldCollect(7, provenDead: [7], screenIsLocked: true), true)
    }

    /// The lock is read, never assumed: DisplayLink panels drop while the displays sleep behind the lock screen, and
    /// a monitor change that called the screen unlocked threw away the places the lock screen needs.
    func testAMonitorChangeDoesNotAssumeTheScreenIsUnlocked() throws {
        let body = try sourceBody("private static func applyMonitorConfigurationChange()", in: "Sources/AppBundle/GlobalObserver.swift")
        XCTAssertFalse(body.contains("screenIsDefinitelyUnlocked: true"))
        XCTAssertTrue(body.contains("screenIsDefinitelyUnlocked: !screenIsLocked()"))
        let refresh = try sourceBody("private func refresh() async throws", in: "Sources/AppBundle/layout/refresh.swift")
        XCTAssertTrue(refresh.contains("shouldCollect(window.windowId, provenDead: MacApp.pendingDead, screenIsLocked: locked)"))
    }

    func testAPopupIsOnlyRecheckedSoonAfterItAppeared() {
        let now = Date()
        assertEquals(shouldRecheckPopup(registeredAt: now - 5, now: now), true)
        assertEquals(shouldRecheckPopup(registeredAt: now - 300, now: now), false)
    }
}
