@testable import AppBundle
import Common
import Foundation
import XCTest

/// Restoring window placement across a restart.
///
/// The first version of this feature was reverted, and the reason shapes these tests: it restored a
/// workspace *name* and nothing else, so every restored workspace reported `mainMonitor` and a
/// multi-monitor layout collapsed onto one display. Its own suite stayed green through all of it,
/// because it only ever exercised the pure lookup API — emptying `save()` or deleting the restore
/// hook changed nothing. So the tests that matter here are the ones about the **monitor** and about
/// the hook being wired at all.
@MainActor
final class WorkspaceMemoryTest: XCTestCase {
    private var tempDir: URL!
    private var savedMonitors: [Monitor]!

    /// Two monitors that differ only by UUID — the case the whole fingerprint design exists for, and
    /// the one a name or a size cannot tell apart.
    private let leftUuid = "11111111-1111-1111-1111-111111111111"
    private let rightUuid = "22222222-2222-2222-2222-222222222222"

    private func fingerprint(uuid: String) -> MonitorFingerprint {
        MonitorFingerprint(
            vendorID: nil, modelID: nil, serialNumber: nil,
            displayName: "ACME 32", widthPixels: 3840, heightPixels: 2160,
            displayUUID: uuid,
        )
    }

    override func setUp() async throws {
        WorkspaceMemory.resetForTests()
        savedMonitors = testMonitors
        tempDir = URL(filePath: NSTemporaryDirectory()).appending(path: "wsmem-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        // Never the real file: the previous suite wrote to the live debug state path and deleted it
        // in setUp, so running the tests destroyed a running debug app's state.
        WorkspaceMemory.fileUrlOverride = tempDir.appending(path: "state.json")

        let left = Rect(topLeftX: 0, topLeftY: 0, width: 3840, height: 2160)
        let right = Rect(topLeftX: 3840, topLeftY: 0, width: 3840, height: 2160)
        testMonitors = [
            MonitorImpl(monitorAppKitNsScreenScreensId: 1, name: "ACME 32", rect: left, visibleRect: left,
                        fingerprint: fingerprint(uuid: leftUuid)),
            MonitorImpl(monitorAppKitNsScreenScreensId: 2, name: "ACME 32", rect: right, visibleRect: right,
                        fingerprint: fingerprint(uuid: rightUuid)),
        ]
    }

    override func tearDown() async throws {
        testMonitors = savedMonitors
        WorkspaceMemory.resetForTests()
        try? FileManager.default.removeItem(at: tempDir)
    }

    /// Runs `body` as though AeroSpork were still starting up. `_isStartup` is a `@TaskLocal`, so
    /// it is bound for the scope rather than assigned -- the same way `runRefreshSession` does it.
    private func withStartup(_ body: () throws -> Void) rethrows {
        try $_isStartup.withValue(true) { try body() }
    }

    private func write(_ state: WorkspaceMemory.State) {
        try! JSONEncoder().encode(state).write(to: WorkspaceMemory.fileUrl)
    }

    private func state(
        session: String,
        windows: [String: WorkspaceMemory.WindowEntry],
        monitors: [String: MonitorFingerprint] = [:],
    ) -> WorkspaceMemory.State {
        WorkspaceMemory.State(session: session, windows: windows, workspaceMonitors: monitors)
    }

    // MARK: - The defect that forced the revert

    /// A restored workspace must come back on the monitor it was on, not on the main one.
    ///
    /// This is the whole point. Restoring only the name gives a `Workspace` whose
    /// `assignedMonitorPoint` is nil, and `workspaceMonitor` then falls through to `mainMonitor` —
    /// so every remembered workspace piles onto one display. That version passed its own tests.
    func testARestoredWorkspaceKeepsItsMonitor() {
        write(state(
            session: WorkspaceMemory.currentSession(),
            windows: ["42": .init(workspace: "A", bundleId: "com.apple.finder")],
            monitors: ["A": fingerprint(uuid: rightUuid)],
        ))
        WorkspaceMemory.load()

        let workspace = try! XCTUnwrap(
            WorkspaceMemory.restoredWorkspace(forWindowId: 42, bundleId: "com.apple.finder"),
        )
        assertEquals(workspace.name, "A")
        XCTAssertEqual(
            workspace.workspaceMonitor.rect.topLeftX, 3840,
            "restored onto the main monitor instead of the one it was on -- this is the revert defect",
        )
    }

    /// What the UUID-first branch is actually for: the panel is the same one, but something else
    /// about it changed while AeroSpork was not running.
    ///
    /// Whole-fingerprint equality fails here — the resolution and the name both moved — so without
    /// the UUID check the workspace silently loses its monitor. Note that the *other* obvious test,
    /// two monitors differing only by UUID, proves nothing about ordering: plain equality already
    /// includes the UUID and picks correctly.
    func testAMonitorIsStillFoundAfterItsResolutionOrNameChanges() {
        let stale = MonitorFingerprint(
            vendorID: nil, modelID: nil, serialNumber: nil,
            displayName: "ACME 32 (old name)", widthPixels: 1920, heightPixels: 1080,
            displayUUID: rightUuid,
        )
        write(state(
            session: WorkspaceMemory.session(),
            windows: ["5": .init(workspace: "D", bundleId: "com.apple.finder")],
            monitors: ["D": stale],
        ))
        WorkspaceMemory.load()

        let monitor = WorkspaceMemory.monitor(forWorkspace: "D")
        XCTAssertEqual(
            monitor?.rect.topLeftX, 3840,
            "the panel was not recognised after its resolution changed, so the workspace lost its monitor",
        )
    }

    /// Two monitors differing only by UUID must not be confused for one another.
    func testTheMonitorIsMatchedByUuidNotByName() {
        write(state(
            session: WorkspaceMemory.currentSession(),
            windows: ["7": .init(workspace: "B", bundleId: "com.apple.finder")],
            monitors: ["B": fingerprint(uuid: leftUuid)],
        ))
        WorkspaceMemory.load()

        let workspace = try! XCTUnwrap(WorkspaceMemory.restoredWorkspace(forWindowId: 7, bundleId: "com.apple.finder"))
        assertEquals(workspace.workspaceMonitor.rect.topLeftX, 0)
    }

    /// A monitor that is no longer attached must degrade to today's behaviour, not to a wrong one.
    func testAnUnpluggedMonitorLeavesTheWorkspaceUnpinned() {
        write(state(
            session: WorkspaceMemory.currentSession(),
            windows: ["9": .init(workspace: "C", bundleId: "com.apple.finder")],
            monitors: ["C": fingerprint(uuid: "33333333-3333-3333-3333-333333333333")],
        ))
        WorkspaceMemory.load()

        XCTAssertNotNil(WorkspaceMemory.restoredWorkspace(forWindowId: 9, bundleId: "com.apple.finder"))
        XCTAssertNil(WorkspaceMemory.monitor(forWorkspace: "C"), "an absent monitor must not resolve to something else")
    }

    // MARK: - The generation guard

    /// `CGWindowID`s are reissued from the bottom when WindowServer restarts, which a log out does
    /// without rebooting. A file from a previous session names ids that now mean something else.
    func testStateFromAnotherWindowServerSessionRestoresNothing() {
        write(state(session: "ws:1:1.1", windows: ["42": .init(workspace: "A", bundleId: "com.apple.finder")]))
        WorkspaceMemory.load()

        assertEquals(WorkspaceMemory.workspace(forWindowId: 42, bundleId: "com.apple.finder"), nil)
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: WorkspaceMemory.fileUrl.path),
            "a file from a dead session should be deleted, not left to be reconsidered",
        )
    }

    /// An empty token means we could not identify the session at all. It must never compare equal to
    /// a stored one, or the guard degrades open.
    func testAnEmptySessionTokenNeverMatches() {
        write(state(session: "", windows: ["42": .init(workspace: "A", bundleId: "com.apple.finder")]))
        WorkspaceMemory.load()

        assertEquals(WorkspaceMemory.workspace(forWindowId: 42, bundleId: "com.apple.finder"), nil)
    }

    /// The token must really name the running WindowServer.
    ///
    /// A shape-only assertion is not enough: stubbing `currentSession()` to a constant passes
    /// `hasPrefix("ws:")` while making the guard incapable of ever rejecting a stale file — which is
    /// the whole defect it exists to prevent. Verified by doing exactly that and watching the weaker
    /// version stay green. So this cross-checks the pid against `pgrep`, which reaches the process
    /// list by a different route than the `sysctl` under test.
    func testTheSessionTokenNamesTheRunningWindowServer() throws {
        let token = WorkspaceMemory.currentSession()
        let parts = token.split(separator: ":")
        try XCTSkipIf(parts.count != 3 && !FileManager.default.fileExists(atPath: "/usr/bin/pgrep"),
                      "no WindowServer and no pgrep: not a graphical session")
        assertEquals(parts.count, 3, additionalMsg: "unexpected token shape: \(token)")
        assertEquals(String(parts[0]), "ws")

        let pgrep = Process()
        pgrep.executableURL = URL(filePath: "/usr/bin/pgrep")
        pgrep.arguments = ["-x", "WindowServer"]
        let pipe = Pipe()
        pgrep.standardOutput = pipe
        try XCTSkipIf((try? pgrep.run()) == nil, "could not run pgrep")
        pgrep.waitUntilExit()
        let pids = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .split(whereSeparator: \.isNewline).map(String.init)
        try XCTSkipIf(pids.isEmpty, "WindowServer is not running; nothing to cross-check against")

        XCTAssertTrue(
            pids.contains(String(parts[1])),
            "token names pid \(parts[1]) but pgrep reports WindowServer at \(pids) -- the token does "
                + "not identify the real session, so the guard can never reject a stale file",
        )
        XCTAssertTrue(Double(parts[2]) != nil, "start time is not a number: \(parts[2])")
    }

    /// The name proves nothing: any process can call itself WindowServer, and a token built from one
    /// that outlives the real WindowServer can never reject a stale file. Only the real one runs as
    /// `_windowserver`. That is its *effective* uid; its real uid is 0.
    func testOnlyUid88CountsAsTheWindowServer() {
        func proc(pid: Int32, uid: uid_t, comm: String) -> kinfo_proc {
            var proc = kinfo_proc()
            proc.kp_proc.p_pid = pid
            proc.kp_eproc.e_ucred.cr_uid = uid
            withUnsafeMutableBytes(of: &proc.kp_proc.p_comm) { $0.copyBytes(from: Array(comm.utf8)) }
            return proc
        }
        let impostor = proc(pid: 100, uid: getuid(), comm: "WindowServer")
        let real = proc(pid: 200, uid: 88, comm: "WindowServer")
        assertEquals(WorkspaceMemory.windowServerSession(in: [impostor, real]), "ws:200:0.0")
        assertEquals(WorkspaceMemory.windowServerSession(in: [impostor]), "")
        assertEquals(WorkspaceMemory.windowServerSession(in: [proc(pid: 300, uid: 88, comm: "other")]), "")
    }

    /// Two calls in the same session must agree, or every load would discard a valid file.
    func testTheSessionTokenIsStable() {
        assertEquals(WorkspaceMemory.currentSession(), WorkspaceMemory.currentSession())
    }

    /// `""` is a failure to look, not an answer. A cache that kept it turned one transient `sysctl`
    /// failure at startup into every save silently doing nothing for the life of the process, since
    /// `write()` refuses to persist a state with an empty session.
    func testAFailedSessionLookupIsRetriedRatherThanCached() throws {
        try XCTSkipIf(WorkspaceMemory.currentSession().isEmpty, "no WindowServer visible to this process")
        WorkspaceMemory.cacheSessionForTests("")
        XCTAssertFalse(WorkspaceMemory.session().isEmpty, "an empty session token was served from the cache")
    }

    // MARK: - Refusals

    func testAnUnknownWindowIdIsNotAnswered() {
        write(state(session: WorkspaceMemory.currentSession(),
                    windows: ["42": .init(workspace: "A", bundleId: "com.apple.finder")]))
        WorkspaceMemory.load()
        assertEquals(WorkspaceMemory.workspace(forWindowId: 99, bundleId: "com.apple.finder"), nil)
    }

    func testAnIdNowOwnedByADifferentAppIsNotAnswered() {
        write(state(session: WorkspaceMemory.currentSession(),
                    windows: ["42": .init(workspace: "A", bundleId: "com.apple.finder")]))
        WorkspaceMemory.load()
        assertEquals(WorkspaceMemory.workspace(forWindowId: 42, bundleId: "com.googlecode.iterm2"), nil)
    }

    /// Unknown is not the same as equal, in either direction.
    func testAMissingBundleIdIsNeverAMatch() {
        write(state(session: WorkspaceMemory.currentSession(), windows: [
            "42": .init(workspace: "A", bundleId: "com.apple.finder"),
            "43": .init(workspace: "B", bundleId: nil),
        ]))
        WorkspaceMemory.load()
        assertEquals(WorkspaceMemory.workspace(forWindowId: 42, bundleId: nil), nil)
        assertEquals(WorkspaceMemory.workspace(forWindowId: 43, bundleId: "com.apple.finder"), nil)
        assertEquals(WorkspaceMemory.workspace(forWindowId: 43, bundleId: nil), nil)
    }

    func testNoFileAndCorruptFileBothRestoreNothing() {
        WorkspaceMemory.load()
        assertEquals(WorkspaceMemory.workspace(forWindowId: 42, bundleId: "com.apple.finder"), nil)

        try! Data("not json".utf8).write(to: WorkspaceMemory.fileUrl)
        WorkspaceMemory.load()
        assertEquals(WorkspaceMemory.workspace(forWindowId: 42, bundleId: "com.apple.finder"), nil)
    }

    // MARK: - Writing

    /// Exercises `save()`, the function production actually calls — not `saveBlocking`.
    ///
    /// The previous version of these tests only ever went through a test-only helper, so every
    /// mutation of the real write path survived: emptying `save()`, deleting the write inside its
    /// detached task, returning before scheduling it. All of them left the suite green.
    func testSaveWritesAFileThatLoadAccepts() throws {
        WorkspaceMemory.load() // no file yet
        XCTAssertFalse(FileManager.default.fileExists(atPath: WorkspaceMemory.fileUrl.path))

        WorkspaceMemory.save()
        WorkspaceMemory.waitForWrites()

        let data = try XCTUnwrap(
            try? Data(contentsOf: WorkspaceMemory.fileUrl),
            "save() wrote nothing, so nothing can ever be restored",
        )
        let written = try JSONDecoder().decode(WorkspaceMemory.State.self, from: data)
        assertEquals(written.session, WorkspaceMemory.session())
    }

    /// And what it writes must survive the next load rather than being discarded as stale.
    func testWhatSaveWritesIsStillValidOnTheNextLoad() throws {
        WorkspaceMemory.load()
        WorkspaceMemory.save()
        WorkspaceMemory.waitForWrites()

        WorkspaceMemory.load()

        XCTAssertTrue(
            FileManager.default.fileExists(atPath: WorkspaceMemory.fileUrl.path),
            "load() deleted the file save() had just written, so the memory can never survive a restart",
        )
    }

    /// A signal arriving between `initTerminationHandler` and `load()` would otherwise persist an
    /// empty tree over a good file.
    func testSaveBeforeLoadDoesNotTouchTheFile() throws {
        write(state(session: WorkspaceMemory.session(),
                    windows: ["42": .init(workspace: "A", bundleId: "com.apple.finder")]))
        let before = try Data(contentsOf: WorkspaceMemory.fileUrl)

        WorkspaceMemory.save() // no load() first
        WorkspaceMemory.waitForWrites()

        assertEquals(try Data(contentsOf: WorkspaceMemory.fileUrl), before)
    }

    /// The quit path must take a real snapshot and *then* stop.
    ///
    /// Asserting only "nothing changed after the freeze" is vacuous: swapping the two statements in
    /// `freezeAndSave` so quitting persists nothing at all passes that. So this asserts the content
    /// actually landed.
    func testTheQuitSaveWritesTheTreeAndThenFreezes() throws {
        WorkspaceMemory.load()

        WorkspaceMemory.freezeAndSave()
        WorkspaceMemory.waitForWrites()

        let data = try XCTUnwrap(
            try? Data(contentsOf: WorkspaceMemory.fileUrl),
            "quitting wrote nothing -- the freeze happened before the save",
        )
        let written = try JSONDecoder().decode(WorkspaceMemory.State.self, from: data)
        assertEquals(written.session, WorkspaceMemory.session())

        // And then nothing more is accepted. The change check has to be invalidated first, or an
        // unchanged tree short-circuits `save()` and the freeze guard looks tested when it is not.
        try FileManager.default.removeItem(at: WorkspaceMemory.fileUrl)
        WorkspaceMemory.invalidateChangeCheckForTests()
        WorkspaceMemory.save()
        WorkspaceMemory.waitForWrites()
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: WorkspaceMemory.fileUrl.path),
            "a save after the freeze landed, so the cleanup's own refresh can overwrite the snapshot",
        )
    }

    /// A state whose session could not be determined must never be written: `load()` would reject
    /// it, so persisting it only destroys what was there.
    func testAStateWithNoSessionIsNeverWritten() throws {
        write(state(session: WorkspaceMemory.session(),
                    windows: ["42": .init(workspace: "A", bundleId: "com.apple.finder")]))
        let before = try Data(contentsOf: WorkspaceMemory.fileUrl)
        WorkspaceMemory.load()

        WorkspaceMemory.writeForTests(state(session: "", windows: [:]))
        WorkspaceMemory.waitForWrites()

        assertEquals(try Data(contentsOf: WorkspaceMemory.fileUrl), before)
    }

    /// A failed write was silent. Now it logs once per episode, not once per refresh, and the first
    /// write that lands ends the episode.
    func testAFailedWriteIsRecordedOncePerEpisode() throws {
        let directory = tempDir.appending(path: "gone")
        WorkspaceMemory.fileUrlOverride = directory.appending(path: "state.json")
        let snapshot = state(session: WorkspaceMemory.session(), windows: ["42": .init(workspace: "A", bundleId: "com.apple.finder")])
        func writeTwice() {
            WorkspaceMemory.writeForTests(snapshot)
            WorkspaceMemory.writeForTests(snapshot)
            WorkspaceMemory.waitForWrites()
        }

        writeTwice()
        assertEquals(WorkspaceMemory.writeFailureNotices, 1)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        writeTwice()
        assertEquals(WorkspaceMemory.writeFailureNotices, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: WorkspaceMemory.fileUrl.path))

        try FileManager.default.removeItem(at: directory)
        writeTwice()
        assertEquals(WorkspaceMemory.writeFailureNotices, 2, additionalMsg: "a write that landed did not end the episode")
    }

    /// Failing to identify the session is not proof the file is stale. Deleting it on that basis
    /// destroys a perfectly good memory whenever the process table read happens to fail.
    func testAnUnidentifiableLiveSessionLeavesTheFileAlone() throws {
        write(state(session: "ws:1:1.1", windows: ["42": .init(workspace: "A", bundleId: "com.apple.finder")]))
        WorkspaceMemory.forceSessionForTests("")

        WorkspaceMemory.load()

        XCTAssertTrue(
            FileManager.default.fileExists(atPath: WorkspaceMemory.fileUrl.path),
            "the file was deleted because we could not read the session, not because it was stale",
        )
        assertEquals(WorkspaceMemory.workspace(forWindowId: 42, bundleId: "com.apple.finder"), nil)
    }

    /// `save()` must record the monitor each workspace is on, or a restore has only half of what it
    /// needs — the half whose absence forced the previous version to be reverted.
    ///
    /// Tested against the extracted helper: a headless suite has no windows, so a full `save()`
    /// always yields an empty map and cannot see this at all.
    func testTheSnapshotRecordsEachWorkspacesMonitor() {
        let workspace = Workspace.get(byName: "A")
        workspace.assignMonitor(testMonitors[1])

        let recorded = WorkspaceMemory.workspaceMonitors(for: ["A"])

        assertEquals(recorded["A"]?.displayUUID, rightUuid)
    }

    /// At login, a window whose app has not answered Accessibility yet is absent from the startup
    /// snapshot. Overwriting the file with that snapshot deletes its entry — and the memory is only
    /// consulted while `isStartup`, so by the time the app appears its one chance is gone.
    func testTheStartupSaveDoesNotPruneWindowsThatHaveNotAppearedYet() throws {
        write(state(
            session: WorkspaceMemory.session(),
            windows: [
                "42": .init(workspace: "A", bundleId: "com.apple.finder"),
                "43": .init(workspace: "B", bundleId: "com.googlecode.iterm2"),
            ],
            monitors: ["A": fingerprint(uuid: rightUuid), "B": fingerprint(uuid: leftUuid)],
        ))
        WorkspaceMemory.load()

        // A headless suite has no windows at all, which is exactly the "nothing has appeared yet"
        // case: without the merge this save would write an empty map.
        withStartup {
            WorkspaceMemory.save()
            WorkspaceMemory.waitForWrites()
        }

        let data = try Data(contentsOf: WorkspaceMemory.fileUrl)
        let written = try JSONDecoder().decode(WorkspaceMemory.State.self, from: data)
        assertEquals(written.windows.count, 2)
        assertEquals(written.windows["42"]?.workspace, "A")
        // And the monitor must survive with it, or the window is restored with half its placement.
        assertEquals(written.workspaceMonitors["A"]?.displayUUID, rightUuid)
    }

    /// Once startup is over, a window that has genuinely gone must be forgotten -- otherwise the
    /// file grows without bound and stale ids linger for the whole session.
    func testAfterStartupAWindowThatIsGoneIsForgotten() throws {
        write(state(session: WorkspaceMemory.session(),
                    windows: ["42": .init(workspace: "A", bundleId: "com.apple.finder")]))
        WorkspaceMemory.load()

        WorkspaceMemory.save() // not startup
        WorkspaceMemory.waitForWrites()

        let written = try JSONDecoder().decode(
            WorkspaceMemory.State.self, from: try Data(contentsOf: WorkspaceMemory.fileUrl),
        )
        assertEquals(written.windows.count, 0)
    }

    /// A logout that another app vetoes leaves this process running. Staying frozen would mean
    /// nothing is saved again for the rest of the session.
    func testACancelledQuitLeavesTheMemoryWritable() throws {
        WorkspaceMemory.load()
        WorkspaceMemory.freezeAndSave()
        try FileManager.default.removeItem(at: WorkspaceMemory.fileUrl)

        WorkspaceMemory.unfreezeAfterCancelledQuit()
        WorkspaceMemory.invalidateChangeCheckForTests()
        WorkspaceMemory.save()
        WorkspaceMemory.waitForWrites()

        XCTAssertTrue(
            FileManager.default.fileExists(atPath: WorkspaceMemory.fileUrl.path),
            "the memory stayed frozen after a cancelled quit, so nothing is saved for the rest of the session",
        )
    }

    /// The file names every running app's bundle id and every monitor's UUID, and it is read at
    /// startup and acted on. Owner-only, and out of the world-writable directory the socket uses.
    func testTheStateFileIsNotReadableByOtherUsers() throws {
        WorkspaceMemory.load()
        WorkspaceMemory.save()
        WorkspaceMemory.waitForWrites()

        let attributes = try FileManager.default.attributesOfItem(atPath: WorkspaceMemory.fileUrl.path)
        let mode = try XCTUnwrap(attributes[.posixPermissions] as? NSNumber).intValue
        assertEquals(
            mode & 0o077, 0,
            additionalMsg: "state file is group/other-accessible (mode \(String(mode, radix: 8)))",
        )
    }

    /// Not in `/tmp`: a file another local user can plant decides where this user's windows go.
    func testTheDefaultLocationIsNotWorldWritable() {
        WorkspaceMemory.resetForTests() // clear the test override
        let path = WorkspaceMemory.fileUrl.path
        XCTAssertFalse(
            path.hasPrefix("/tmp/") || path.hasPrefix("/private/tmp/"),
            "state lives in a world-writable directory: \(path)",
        )
    }

    // MARK: - The hook

    /// The restore is only reachable through `MacWindow.getOrRegister`, which needs a real
    /// Accessibility window, so this pins the call *shape* in the source.
    ///
    /// A grep for the function name alone is not enough, and the previous version proved it: passing
    /// `bundleId: nil` makes every lookup reject its entry — the feature permanently dead — while the
    /// name is still there. So the arguments are pinned too, whitespace-normalised.
    func testWindowRegistrationRestoresUsingTheWindowsOwnApp() throws {
        let source = try String(
            contentsOf: projectRoot.appending(path: "Sources/AppBundle/tree/MacWindow.swift"),
            encoding: .utf8,
        )
        let normalised = source.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        XCTAssertTrue(
            normalised.contains(
                "WorkspaceMemory.restoredWorkspace(forWindowId: windowId, bundleId: macApp.bundleId)",
            ),
            """
            window registration does not consult the memory with this window's own id and app.
            Passing anything else -- `nil` in particular -- makes every lookup fail and the feature
            silently does nothing.
            """,
        )
    }

    /// And the result has to be what the window is bound to, not something computed and dropped:
    /// `remembered` wins over the location fallback, and the workspace it picks is the one bound to.
    /// Only those tokens, in that order: the fallback expression is not this rule.
    func testTheRestoredWorkspaceIsWhatTheWindowIsBoundTo() throws {
        let body = try sourceBody("static func getOrRegister(windowId: UInt32", in: "Sources/AppBundle/tree/MacWindow.swift")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let message = """
            the remembered workspace is not the value bound to the window -- location is being used
            regardless, so the memory is computed and thrown away.
            """
        let lookup = try XCTUnwrap(body.range(of: "let remembered = toScratchpad ? nil : WorkspaceMemory.restoredWorkspace("), message)
        let preferred = try XCTUnwrap(body.range(of: "let workspace = remembered ??"), message)
        let bound = try XCTUnwrap(body.range(of: "unbindAndGetBindingDataForNewWindow(windowId, macApp, workspace,"), message)
        XCTAssertLessThan(lookup.lowerBound, preferred.lowerBound, message)
        XCTAssertLessThan(preferred.lowerBound, bound.lowerBound, message)
    }

    /// Restoring the name without the monitor is the reverted defect. `restoredWorkspace` is the one
    /// entry point that does both, so the raw name lookup must not be what registration calls.
    func testWindowRegistrationDoesNotUseTheNameOnlyLookup() throws {
        let source = try String(
            contentsOf: projectRoot.appending(path: "Sources/AppBundle/tree/MacWindow.swift"),
            encoding: .utf8,
        )
        XCTAssertFalse(
            source.contains("WorkspaceMemory.workspace(forWindowId:"),
            "registration takes the workspace name without its monitor -- that collapses every "
                + "restored workspace onto the main display",
        )
        // A window going back into the scratchpad restores no workspace at all, so it is asked first.
        let body = try sourceBody("static func getOrRegister(", in: "Sources/AppBundle/tree/MacWindow.swift")
        let scratchpad = try XCTUnwrap(body.range(of: "WorkspaceMemory.returnsToScratchpad("), "registration forgot the scratchpad")
        let workspace = try XCTUnwrap(body.range(of: "WorkspaceMemory.restoredWorkspace("))
        XCTAssertLessThan(scratchpad.lowerBound, workspace.lowerBound)
        XCTAssertTrue(body.contains("toScratchpad ? nil : WorkspaceMemory.restoredWorkspace("), "a window in the scratchpad also restored a workspace")
    }

    /// `load()` must be called, and before anything can register a window.
    func testLoadIsCalledAtStartupBeforeRegistrationCanHappen() throws {
        let source = try String(
            contentsOf: projectRoot.appending(path: "Sources/AppBundle/initAppBundle.swift"),
            encoding: .utf8,
        )
        let load = try XCTUnwrap(
            source.range(of: "WorkspaceMemory.load()")?.lowerBound,
            "nothing loads the memory, so the whole feature is inert",
        )
        let observers = try XCTUnwrap(source.range(of: "GlobalObserver.initObserver()")?.lowerBound)
        XCTAssertLessThan(load, observers, "windows can be registered before the memory is loaded")
    }

    /// The refresh-time save is what covers a crash or force quit, neither of which reaches the quit
    /// path at all.
    func testTheRefreshLoopPersistsTheTree() throws {
        let source = try String(
            contentsOf: projectRoot.appending(path: "Sources/AppBundle/layout/refresh.swift"),
            encoding: .utf8,
        )
        XCTAssertTrue(
            source.contains("WorkspaceMemory.save()"),
            "nothing persists between quits, so a crash or `killall -9` loses the layout",
        )
    }

    func testTheQuitPathSnapshotsBeforeTheCleanupMovesAnything() throws {
        let source = try String(
            contentsOf: projectRoot.appending(path: "Sources/AppBundle/util/appBundleUtil.swift"),
            encoding: .utf8,
        )
        let save = try XCTUnwrap(source.range(of: "WorkspaceMemory.freezeAndSave()")?.lowerBound)
        let cleanup = try XCTUnwrap(source.range(of: "makeAllWindowsVisibleAndRestoreSize()")?.lowerBound)
        XCTAssertLessThan(save, cleanup, "the snapshot must be taken before the windows are moved")
    }

    // MARK: - A restart keeps the whole arrangement

    /// Late answerers are restored whenever they turn up, but an entry is good for one registration: a
    /// live window collected by mistake and re-detected must not be dragged back to where it was at launch.
    func testAnEntryIsSpentByTheRegistrationThatUsesIt() {
        write(state(session: WorkspaceMemory.session(), windows: ["42": .init(workspace: "A", bundleId: "com.apple.finder")]))
        WorkspaceMemory.load()

        assertEquals(WorkspaceMemory.restoredWorkspace(forWindowId: 42, bundleId: "com.apple.finder")?.name, "A")
        assertNil(WorkspaceMemory.restoredWorkspace(forWindowId: 42, bundleId: "com.apple.finder"))
    }

    /// `setUpWorkspacesForTests` puts back the one monitor the rest of the suite runs on.
    private func setUpWorkspacesOnTheseMonitors() {
        let these = testMonitors
        setUpWorkspacesForTests()
        testMonitors = these
    }

    func testEachMonitorComesBackShowingWhatItShowed() {
        setUpWorkspacesOnTheseMonitors()
        let session = WorkspaceMemory.session()
        var saved = state(session: session, windows: [:], monitors: [
            "x": fingerprint(uuid: rightUuid), "y": fingerprint(uuid: rightUuid), "hidden": fingerprint(uuid: leftUuid),
        ])
        saved.visibleWorkspaces = ["x"]
        write(saved)
        WorkspaceMemory.load()
        // What a cold start leaves: a stub on the right monitor, and another remembered workspace as that stub.
        check(testMonitors[1].setActiveWorkspace(Workspace.get(byName: "hidden")))

        WorkspaceMemory.restoreVisibleWorkspaces()

        assertEquals(testMonitors[1].activeWorkspace.name, "x")
        // The stand-in went hidden on the monitor it stood in on; the memory puts it back on its own.
        assertEquals(Workspace.get(byName: "hidden").workspaceMonitor.rect.topLeftX, 0)
    }

    func testAStartupSaveKeepsWhatWasOnScreenBeforeTheRestart() throws {
        var saved = state(session: WorkspaceMemory.session(), windows: [:])
        saved.visibleWorkspaces = ["x"]
        write(saved)
        WorkspaceMemory.load()

        withStartup {
            WorkspaceMemory.save()
            WorkspaceMemory.waitForWrites()
        }

        let written = try JSONDecoder().decode(WorkspaceMemory.State.self, from: Data(contentsOf: WorkspaceMemory.fileUrl))
        assertEquals(written.visibleWorkspaces, ["x"])
    }

    func testTheFocusedMonitorKeepsWhatFocusAdopted() {
        setUpWorkspacesOnTheseMonitors()
        let session = WorkspaceMemory.session()
        var saved = state(session: session, windows: [:], monitors: ["x": fingerprint(uuid: leftUuid)])
        saved.visibleWorkspaces = ["x"]
        write(saved)
        WorkspaceMemory.load()
        let focused = focus.workspace
        assertEquals(focused.workspaceMonitor.rect.topLeftX, 0)

        WorkspaceMemory.restoreVisibleWorkspaces()

        assertEquals(testMonitors[0].activeWorkspace.name, focused.name)
    }

    /// A file from before this was added has no list, and must still load.
    func testAFileWithoutVisibleWorkspacesStillLoads() throws {
        let json = #"{"session":"\#(WorkspaceMemory.session())","windows":{"42":{"workspace":"A","bundleId":"b"}},"workspaceMonitors":{}}"#
        try Data(json.utf8).write(to: WorkspaceMemory.fileUrl)
        WorkspaceMemory.load()
        assertEquals(WorkspaceMemory.workspace(forWindowId: 42, bundleId: "b"), "A")
        WorkspaceMemory.restoreVisibleWorkspaces() // nothing to restore, nothing to trip over
    }

    func testAMinimizedWindowIsRememberedByTheWorkspaceItCameFrom() {
        setUpWorkspacesOnTheseMonitors()
        let window = TestWindow.new(id: 77, parent: macosMinimizedWindowsContainer)
        assertNil(WorkspaceMemory.rememberedWorkspaceName(of: window))
        window.layoutReason = .macos(prevParentKind: .tilingContainer, prevWorkspaceName: "A")
        assertEquals(WorkspaceMemory.rememberedWorkspaceName(of: window), "A")
        window.unbindFromParent()
    }

    func testStartupDoesNotOverrideTheConfiguredLayout() throws {
        let source = try String(contentsOf: projectRoot.appending(path: "Sources/AppBundle/initAppBundle.swift"), encoding: .utf8)
        XCTAssertFalse(source.contains(".layout = "), "startup is deciding a workspace's layout again, over `default-root-container-layout`")
    }

    // MARK: - The whole arrangement

    private func w(_ id: UInt32, _ weight: CGFloat = 100) -> FrozenTreeNode { .window(FrozenWindow(id: id, weight: weight)) }

    private func container(_ orientation: Orientation, layout: Layout = .tiles, weight: CGFloat = 100, _ children: FrozenTreeNode...) -> FrozenContainer {
        FrozenContainer(children: children, layout: layout, orientation: orientation, weight: weight)
    }

    private func writeTree(_ tree: FrozenContainer, on workspace: String = "A", windows: [UInt32]) {
        var saved = state(session: WorkspaceMemory.session(), windows: Dictionary(uniqueKeysWithValues: windows.map {
            (String($0), WorkspaceMemory.WindowEntry(workspace: workspace, bundleId: "b"))
        }))
        saved.trees = [workspace: tree]
        write(saved)
        WorkspaceMemory.load()
    }

    /// One window at a time, the way registration does it, in the order their apps happened to answer.
    /// `normalizing` is what a refresh does between two windows that arrive in different passes.
    private func arrive(_ ids: [UInt32], on workspace: Workspace, normalizing: Bool = false) async throws {
        for id in ids {
            TestWindow.new(id: id, parent: workspace.rootTilingContainer)
            try await WorkspaceMemory.restoreLayout(of: workspace)
            if normalizing { workspace.normalizeContainers() }
        }
    }

    private let nested: (WorkspaceMemoryTest) -> FrozenContainer = { test in
        test.container(.h, weight: 1, test.w(1), .container(test.container(.v, test.w(2), test.w(3))), test.w(4))
    }

    func testATreeComesBackWhicheverAppAnswersFirst() async throws {
        setUpWorkspacesOnTheseMonitors()
        for order: [UInt32] in [[1, 2, 3, 4], [4, 3, 2, 1], [3, 1, 4, 2], [2, 4, 1, 3]] {
            writeTree(nested(self), windows: [1, 2, 3, 4])
            let workspace = Workspace.get(byName: "A")
            workspace.rootTilingContainer.unbindFromParent()

            try await arrive(order, on: workspace)

            assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([
                .window(1), .v_tiles([.window(2), .window(3)]), .window(4),
            ]), additionalMsg: "arrival order \(order)")
        }
    }

    /// Windows that answer in different passes have a normalization between them, which flattens a
    /// container with one window in it, and promotes one that is alone at the top to be the root.
    func testATreeSurvivesBeingFlattenedBetweenArrivals() async throws {
        setUpWorkspacesOnTheseMonitors()
        config.enableNormalizationFlattenContainers = true // tests run with it off
        for order: [UInt32] in [[2, 3, 1, 4], [3, 4, 1, 2], [2, 1, 3, 4]] {
            writeTree(nested(self), windows: [1, 2, 3, 4])
            let workspace = Workspace.get(byName: "A")
            workspace.rootTilingContainer.unbindFromParent()

            try await arrive(order, on: workspace, normalizing: true)

            assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([
                .window(1), .v_tiles([.window(2), .window(3)]), .window(4),
            ]), additionalMsg: "arrival order \(order)")
        }
    }

    func testAWindowThatNeverComesBackLeavesNoGap() async throws {
        setUpWorkspacesOnTheseMonitors()
        writeTree(container(.h, weight: 1, w(1), .container(container(.v, w(2), w(3))), w(4)), windows: [1, 2, 3, 4])
        let workspace = Workspace.get(byName: "A")

        try await arrive([4, 1], on: workspace)

        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(4)]))
    }

    func testAWorkspaceKeepsItsLayoutAndOrientation() async throws {
        setUpWorkspacesOnTheseMonitors()
        writeTree(container(.v, layout: .accordion, weight: 1, w(1), w(2)), windows: [1, 2])
        let workspace = Workspace.get(byName: "A")

        try await arrive([2, 1], on: workspace)

        assertEquals(workspace.rootTilingContainer.layoutDescription, .v_accordion([.window(1), .window(2)]))
    }

    func testWindowsComeBackAtTheirSizes() async throws {
        setUpWorkspacesOnTheseMonitors()
        writeTree(container(.h, weight: 1, w(1, 1584), w(2, 941), w(3, 1317)), windows: [1, 2, 3])
        let workspace = Workspace.get(byName: "A")

        try await arrive([3, 2, 1], on: workspace)

        assertEquals(workspace.rootTilingContainer.children.map { $0.getWeight(.h) }, [1584, 941, 1317])
    }

    /// Something the tree doesn't name, like a window that opened during the restart, stays and is tiled.
    func testAWindowNotInTheTreeIsKept() async throws {
        setUpWorkspacesOnTheseMonitors()
        writeTree(container(.h, weight: 1, w(1), w(3)), windows: [1, 3])
        let workspace = Workspace.get(byName: "A")

        try await arrive([3, 9, 1], on: workspace)

        let root = workspace.rootTilingContainer
        assertEquals(Set(root.allLeafWindowsRecursive.map(\.windowId)), [1, 3, 9])
        let order = root.allLeafWindowsRecursive.map(\.windowId).filter { $0 != 9 }
        assertEquals(order, [1, 3])
    }

    /// A window that has gone elsewhere since isn't pulled back.
    func testRestoringDoesNotReachIntoOtherWorkspaces() async throws {
        setUpWorkspacesOnTheseMonitors()
        writeTree(container(.h, weight: 1, w(1), w(2)), windows: [1, 2])
        let elsewhere = Workspace.get(byName: "elsewhere")
        let moved = TestWindow.new(id: 2, parent: elsewhere.rootTilingContainer)

        try await arrive([1], on: Workspace.get(byName: "A"))

        XCTAssertTrue(moved.nodeWorkspace === elsewhere)
    }

    /// Once the user has changed a layout, a late arrival must not undo it.
    func testALateWindowDoesNotUndoWhatTheUserDid() async throws {
        setUpWorkspacesOnTheseMonitors()
        writeTree(container(.h, weight: 1, w(1), w(2), w(3)), windows: [1, 2, 3])
        let workspace = Workspace.get(byName: "A")
        try await arrive([3, 1], on: workspace)

        WorkspaceMemory.stopRestoringLayouts()
        swapWindows(Window.get(byId: 1)!, Window.get(byId: 3)!) // what they did
        try await arrive([2], on: workspace)

        assertEquals(workspace.rootTilingContainer.allLeafWindowsRecursive.map(\.windowId), [3, 1, 2])
    }

    /// End to end: what `save` writes is what a restart rebuilds.
    func testWhatIsSavedIsWhatComesBack() async throws {
        setUpWorkspacesOnTheseMonitors()
        WorkspaceMemory.load()
        let workspace = Workspace.get(byName: "A")
        let root = workspace.rootTilingContainer
        TestWindow.new(id: 1, parent: root)
        let accordion = TilingContainer(parent: root, adaptiveWeight: 300, .v, .accordion, index: INDEX_BIND_LAST)
        TestWindow.new(id: 2, parent: accordion)
        TestWindow.new(id: 3, parent: accordion)
        WorkspaceMemory.save()
        WorkspaceMemory.waitForWrites()

        root.unbindFromParent()
        WorkspaceMemory.load()
        try await arrive([3, 2, 1], on: workspace)

        assertEquals(workspace.rootTilingContainer.layoutDescription, .h_tiles([
            .window(1), .v_accordion([.window(2), .window(3)]),
        ]))
        assertEquals(workspace.rootTilingContainer.children[1].getWeight(.h), 300)
    }

    func testAFileFromBeforeTreesStillLoads() throws {
        let json = #"{"session":"\#(WorkspaceMemory.session())","windows":{"42":{"workspace":"A","bundleId":"b"}},"workspaceMonitors":{}}"#
        try Data(json.utf8).write(to: WorkspaceMemory.fileUrl)
        WorkspaceMemory.load()
        assertEquals(WorkspaceMemory.workspace(forWindowId: 42, bundleId: "b"), "A")
    }

    /// 1.3.1 wrote order and size per window. The update from it should keep both.
    func testAFileFrom131KeepsOrderAndSizes() async throws {
        setUpWorkspacesOnTheseMonitors()
        write(state(session: WorkspaceMemory.session(), windows: [
            "1": .init(workspace: "A", bundleId: "b", index: 0, weight: 2267),
            "2": .init(workspace: "A", bundleId: "b", index: 1, weight: 1426),
            "3": .init(workspace: "A", bundleId: "b", index: 2, weight: 1426),
        ]))
        WorkspaceMemory.load()
        let workspace = Workspace.get(byName: "A")

        try await arrive([3, 1, 2], on: workspace)

        let root = workspace.rootTilingContainer
        assertEquals(root.allLeafWindowsRecursive.map(\.windowId), [1, 2, 3])
        assertEquals(root.children.map { $0.getWeight(root.orientation) }, [2267, 1426, 1426])
    }

    func testAFloatingWindowComesBackFloating() {
        setUpWorkspacesOnTheseMonitors()
        write(state(session: WorkspaceMemory.session(), windows: ["1": .init(workspace: "A", bundleId: "b", isFloating: true)]))
        WorkspaceMemory.load()
        let workspace = Workspace.get(byName: "A")
        let fallback = BindingData(parent: workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)

        XCTAssertTrue(WorkspaceMemory.restoredBinding(of: 1, on: workspace, default: fallback).parent === workspace)
    }

    /// Whatever it was before, a window that looks like a popup now stays one until proven otherwise.
    func testAPopupIsNotMadeFloating() {
        setUpWorkspacesOnTheseMonitors()
        write(state(session: WorkspaceMemory.session(), windows: ["1": .init(workspace: "A", bundleId: "b", isFloating: true)]))
        WorkspaceMemory.load()
        let popup = BindingData(parent: macosPopupWindowsContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)

        XCTAssertTrue(WorkspaceMemory.restoredBinding(of: 1, on: Workspace.get(byName: "A"), default: popup).parent === macosPopupWindowsContainer)
    }

    func testAFullscreenWindowComesBackFullscreen() {
        setUpWorkspacesOnTheseMonitors()
        write(state(session: WorkspaceMemory.session(), windows: [
            "1": .init(workspace: "A", bundleId: "b", isFullscreen: true, noOuterGapsInFullscreen: true),
        ]))
        WorkspaceMemory.load()
        let window = TestWindow.new(id: 1, parent: Workspace.get(byName: "A").rootTilingContainer)

        WorkspaceMemory.restoreState(of: window)

        XCTAssertTrue(window.isFullscreen)
        XCTAssertTrue(window.noOuterGapsInFullscreen)
    }

    /// Layout re-splits weights on every pass and they wobble in their last bits. If that counted as a
    /// change, the file would be rewritten on every refresh.
    func testAWeightOnlyWobblingIsNotAChange() {
        XCTAssertEqual(FrozenWindow(id: 1, weight: 1426.5), FrozenWindow(id: 1, weight: 1426.5000000001))
        XCTAssertNotEqual(FrozenWindow(id: 1, weight: 1426.5), FrozenWindow(id: 1, weight: 1500))
        XCTAssertEqual(
            container(.h, w(1, 1426.5)),
            container(.h, w(1, 1426.5000000001)),
        )
        XCTAssertNotEqual(container(.h, w(1)), container(.v, w(1)))
        XCTAssertNotEqual(container(.h, w(1)), container(.h, layout: .accordion, w(1)))
    }

    /// Not registered until it's unminimized, so it isn't in the live tree. Its place has to survive being
    /// written back out, or a second restart loses it. Unminimizing it after the user has changed a layout
    /// has to find it too, when the tree is no longer being rebuilt.
    func testAWindowAwayAcrossTwoRestartsKeepsItsPlace() async throws {
        setUpWorkspacesOnTheseMonitors()
        writeTree(container(.h, weight: 1, w(1), w(2), w(3)), windows: [1, 2, 3])
        let workspace = Workspace.get(byName: "A")
        try await arrive([3, 1], on: workspace)
        assertEquals(workspace.rootTilingContainer.allLeafWindowsRecursive.map(\.windowId), [1, 3])
        WorkspaceMemory.invalidateChangeCheckForTests()
        WorkspaceMemory.save()
        WorkspaceMemory.waitForWrites()

        // The second restart.
        workspace.rootTilingContainer.unbindFromParent()
        WorkspaceMemory.load()
        try await arrive([3, 1], on: workspace)
        WorkspaceMemory.stopRestoringLayouts()

        let root = workspace.rootTilingContainer
        let fallback = BindingData(parent: root, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        let place = WorkspaceMemory.restoredBinding(of: 2, on: workspace, default: fallback)
        TestWindow.new(id: 2, parent: place.parent).bind(to: place.parent, adaptiveWeight: place.adaptiveWeight, index: place.index)

        assertEquals(root.allLeafWindowsRecursive.map(\.windowId), [1, 2, 3])
    }

    /// cmd-H can leave nothing tiled on a workspace, which is no reason to forget where everything goes.
    func testAWorkspaceWithEveryWindowAwayKeepsItsTree() throws {
        setUpWorkspacesOnTheseMonitors()
        WorkspaceMemory.load()
        let workspace = Workspace.get(byName: "A")
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        window.leaveTilesForMacos(workspace.macOsNativeHiddenAppsWindowsContainer, adaptiveWeight: WEIGHT_DOESNT_MATTER)

        WorkspaceMemory.save()
        WorkspaceMemory.waitForWrites()

        let saved = try JSONDecoder().decode(WorkspaceMemory.State.self, from: Data(contentsOf: WorkspaceMemory.fileUrl))
        assertEquals(saved.trees?["A"]?.allWindowIds, [1])
    }

    /// A minimized window isn't in its app's window list, so nothing registers it until it's unminimized.
    /// Its entry has to outlive that, or a second restart loses its place.
    func testAWindowThatHasNotComeBackKeepsItsEntryWhileItExists() {
        write(state(session: WorkspaceMemory.session(), windows: [
            "1": .init(workspace: "A", bundleId: "b"),
            "2": .init(workspace: "B", bundleId: "b"),
        ]))
        WorkspaceMemory.load()
        _ = WorkspaceMemory.restoredWorkspace(forWindowId: 1, bundleId: "b") // came back: the snapshot has it now

        assertEquals(WorkspaceMemory.unclaimedWindows(alive: [1, 2]), ["2": .init(workspace: "B", bundleId: "b")])
        assertEquals(WorkspaceMemory.unclaimedWindows(alive: [1]), [:]) // closed, so gone for good
    }

    /// A window minimized across a restart is unclaimed, and can be the only window on its workspace.
    /// Its workspace must keep its monitor in the file, or the next restart restores the workspace onto
    /// the main monitor: half a restore.
    func testAnUnclaimedWindowKeepsItsWorkspaceMonitor() {
        write(state(
            session: WorkspaceMemory.session(),
            windows: ["1": .init(workspace: "A", bundleId: "b"), "2": .init(workspace: "B", bundleId: "b")],
            monitors: ["A": fingerprint(uuid: leftUuid), "B": fingerprint(uuid: rightUuid)],
        ))
        WorkspaceMemory.load()
        _ = WorkspaceMemory.restoredWorkspace(forWindowId: 1, bundleId: "b")

        let kept = WorkspaceMemory.keptWindowsAndMonitors(
            live: ["1": .init(workspace: "A", bundleId: "b")],
            unclaimed: WorkspaceMemory.unclaimedWindows(alive: [1, 2]),
            liveMonitors: [:], // neither workspace is visible or holds a registered window
            remembered: [
                "A": fingerprint(uuid: leftUuid),
                "B": fingerprint(uuid: rightUuid),
                "C": fingerprint(uuid: leftUuid), // no window names it any more
            ],
        )

        assertEquals(kept.windows["2"]?.workspace, "B")
        assertEquals(kept.monitors["B"]?.displayUUID, rightUuid)
        assertEquals(kept.monitors["A"]?.displayUUID, leftUuid)
        assertEquals(kept.monitors["C"], nil)
    }

    /// An empty declared workspace is only its name, so nothing but the file says which monitor it was on.
    /// It went back to the main monitor at every restart.
    func testAnEmptyDeclaredWorkspaceKeepsItsMonitorAcrossARestart() throws {
        setUpWorkspacesOnTheseMonitors()
        config.persistentWorkspaces = ["5"]
        Workspace.garbageCollectUnusedWorkspaces()
        Workspace.get(byName: "5").assignMonitor(testMonitors[1]) // shown on the right one, then left there
        WorkspaceMemory.load()
        WorkspaceMemory.save()
        WorkspaceMemory.waitForWrites()

        // The restart: the workspace exists again, as a declared one does, with no monitor of its own yet.
        let file = WorkspaceMemory.fileUrl
        setUpWorkspacesOnTheseMonitors()
        config.persistentWorkspaces = ["5"]
        Workspace.garbageCollectUnusedWorkspaces()
        assertEquals(Workspace.get(byName: "5").workspaceMonitor.rect.topLeftX, 0, additionalMsg: "the test needs a fresh workspace")
        WorkspaceMemory.resetForTests()
        WorkspaceMemory.fileUrlOverride = file
        WorkspaceMemory.load()
        // A refresh saves before the startup session restores, and must not forget the monitor meanwhile.
        withStartup {
            WorkspaceMemory.save()
            WorkspaceMemory.waitForWrites()
        }
        let written = try JSONDecoder().decode(WorkspaceMemory.State.self, from: Data(contentsOf: file))
        assertEquals(written.workspaceMonitors["5"]?.displayUUID, rightUuid)

        WorkspaceMemory.restoreVisibleWorkspaces()

        assertEquals(Workspace.get(byName: "5").workspaceMonitor.rect.topLeftX, 3840)
    }

    /// One that was never on a monitor of its own is not pinned to today's main monitor.
    func testADeclaredWorkspaceThatWasNeverShownIsNotPinned() throws {
        setUpWorkspacesOnTheseMonitors()
        config.persistentWorkspaces = ["5"]
        Workspace.garbageCollectUnusedWorkspaces()
        WorkspaceMemory.load()
        WorkspaceMemory.save()
        WorkspaceMemory.waitForWrites()
        let written = try JSONDecoder().decode(WorkspaceMemory.State.self, from: Data(contentsOf: WorkspaceMemory.fileUrl))
        assertNil(written.workspaceMonitors["5"])
    }

    /// A failed WindowServer read is not proof that every window died: away places and unclaimed entries stay.
    func testAFailedWindowServerReadForgetsNothing() {
        setUpWorkspacesOnTheseMonitors()
        write(state(session: WorkspaceMemory.session(), windows: ["7": .init(workspace: "B", bundleId: "b")]))
        WorkspaceMemory.load()
        let workspace = Workspace.get(byName: "A")
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let away = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        away.leaveTilesForMacos(workspace.macOsNativeHiddenAppsWindowsContainer, adaptiveWeight: WEIGHT_DOESNT_MATTER)

        WorkspaceMemory.forgetGoneAwayWindows(alive: nil)
        assertEquals(workspace.rootTilingContainer.awayWindows.map(\.id), [2])
        assertEquals(WorkspaceMemory.unclaimedWindows(alive: nil), ["7": .init(workspace: "B", bundleId: "b")])

        // A read that worked and does not list them: gone for good.
        WorkspaceMemory.forgetGoneAwayWindows(alive: [1])
        assertEquals(workspace.rootTilingContainer.awayWindows.map(\.id), [])
        assertEquals(WorkspaceMemory.unclaimedWindows(alive: [1]), [:])
    }

    /// The other half of the quit fix: a dragged floating window, on a monitor that isn't the first.
    func testDraggingAFloatingWindowToAnotherMonitorTakesItThere() async throws {
        setUpWorkspacesOnTheseMonitors()
        let left = testMonitors[0].activeWorkspace
        let right = testMonitors[1].activeWorkspace
        let window = LayoutTestWindow.new(id: 1, parent: left, axRect: Rect(topLeftX: 3900, topLeftY: 100, width: 400, height: 300))

        try await moveWithMouse(window)

        XCTAssertTrue(window.parent === right)
    }
}
