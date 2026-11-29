import AppKit
import Common
import os

/// The CLI reads stdin before it connects, then does exactly one request/response and closes, so
/// nothing legitimate is ever slow on the socket. Anything that is, is a stuck or hostile client
/// holding a thread hostage. Applies to each frame, in each direction. A `subscribe` stream keeps it on
/// each write, and waits for the client's hang-up without it (`streamEvents`).
private let clientFrameTimeoutSec = 30

/// Listens on each of `socketFiles`, each on a thread of its own: the loop never returns, so on
/// `DispatchQueue.global()` it held a pool worker forever. The first is the socket the CLI tries
/// first. The rest are the old `/tmp` path, kept for scripts that name it, and a failure there costs
/// only those scripts.
func startUnixSocketServer(socketFiles: [String] = cliSocketPaths(appId: aeroSporkAppId)) {
    for (index, socketFile) in socketFiles.enumerated() {
        Thread.detachNewThread {
            guard let listener = UnixSocketListener.bind(to: socketFile) else {
                // Not `die`. In /tmp, which is world-writable and sticky, another account can create the
                // path before us, and then we can neither remove it nor bind it. Dying here would let it
                // stop the window manager from starting, and everything but the CLI works without the socket.
                if index == 0 {
                    AppLog.server.fault("Can't bind CLI socket \(socketFile, privacy: .public) -- running without the AeroSpork CLI")
                } else {
                    AppLog.server.error("Can't bind the old CLI socket \(socketFile, privacy: .public) -- scripts that name it can't reach AeroSpork, the CLI still can")
                }
                return
            }
            AppLog.server.notice("CLI socket listening on \(socketFile, privacy: .public)")
            acceptConnections({ listener.accept() }) { admit($0, slots: cliConnectionSlots) }
        }
    }
}

/// Each connection holds a thread while it waits on its client, so a status bar that runs the CLI in a
/// loop that nothing stops could use up the threads of the window manager. `subscribe` streams count
/// too, and have a lower cap of their own (`EventBroadcaster.maxSubscribers`).
let maxCliConnections = 64
private let cliConnectionSlots = ConnectionSlots(limit: maxCliConnections)

/// How many connections are open, out of `limit`. Shared by every listener.
final class ConnectionSlots: Sendable {
    let limit: Int
    private let open = OSAllocatedUnfairLock(initialState: 0)
    init(limit: Int) { self.limit = limit }

    func take() -> Bool {
        open.withLock { count in
            guard count < limit else { return false }
            count += 1
            return true
        }
    }

    func release() { open.withLock { $0 -= 1 } }
}

/// Serves `connection` while a slot is free. Otherwise it answers with a failure that says why and hangs
/// up, without reading the request: on the accept thread, a read would wait for a slow client.
func admit(_ connection: UnixSocketConnection, slots: ConnectionSlots) {
    connection.setFrameTimeout(seconds: clientFrameTimeoutSec)
    guard slots.take() else {
        let refusal = serverAnswer(
            ExitCode.failure,
            stderr: "\(aeroSporkAppName) already serves \(slots.limit) CLI connections. Something runs the CLI in a loop: stop it, then try again",
        )
        if let data = encodedAnswer(refusal) { connection.sendMessage(data) }
        connection.close()
        return
    }
    Task {
        await newConnection(connection)
        slots.release()
    }
}

/// How long the accept loop pauses after `consecutiveFailures` accepts in a row came back empty. nil
/// means retry at once.
///
/// One empty accept is ordinary: a signal (EINTR), or one client run by another user. A streak means
/// accept keeps failing, usually because the process is out of file descriptors (EMFILE), which no
/// retry fixes until a connection closes. Without the pause that streak spins a core inside the
/// window manager. It also slows a flood of connects from another user, which is no loss.
func acceptBackoff(consecutiveFailures: Int) -> Duration? {
    consecutiveFailures <= 1 ? nil : .milliseconds(100)
}

/// The accept loop, with the accept call passed in so a test can hand it one that always fails. It
/// returns only when its thread is cancelled, which only a test does.
func acceptConnections(_ accept: () -> UnixSocketConnection?, handle: (UnixSocketConnection) -> Void) {
    var failures = 0
    while !Thread.current.isCancelled {
        guard let connection = accept() else {
            failures += 1
            // Once per streak, not per failure: `AppLog` is always on.
            if failures == 10 {
                AppLog.server.error("CLI socket: accept failed 10 times in a row (out of file descriptors, or rejected peers); backing off")
            }
            if let pause = acceptBackoff(consecutiveFailures: failures) {
                Thread.sleep(forTimeInterval: Double(pause.components.seconds) + Double(pause.components.attoseconds) / 1e18)
            }
            continue
        }
        failures = 0
        handle(connection)
    }
}

/// The bundle id is the *debug* one in a debug build, but this talks to the release app, which
/// listens under the same id minus the `.debug` suffix (see Common/appMetadata.swift). Deriving it
/// keeps the two ids in sync instead of hardcoding a second literal that can rot.
var releaseServerSocketPaths: [String] {
    check(isDebug && aeroSporkAppId.hasSuffix(".debug"))
    return cliSocketPaths(appId: String(aeroSporkAppId.dropLast(".debug".count)))
}

/// Best effort. It runs on the main actor at launch, before this build's own socket exists, and again at
/// quit, so a release server that is running but wedged must not hang the debug build: after `timeout`
/// it gives up.
func sendCommandToReleaseServer(args: [String], socketPaths: [String] = releaseServerSocketPaths, timeout: Duration = .seconds(2)) {
    check(isDebug)
    guard let socket = UnixSocketConnection.connect(toFirstOf: socketPaths) else { return } // release server not running
    defer { socket.close() }
    socket.setFrameTimeout(timeout)
    guard let data = try? JSONEncoder().encode(ClientRequest(args: args, stdin: "")) else { return }
    socket.sendMessage(data)
    _ = try? socket.recvMessage()
}

func serverAnswer(_ exitCode: Int32, stdout: String = "", stderr: String = "") -> ServerAnswer {
    ServerAnswer(exitCode: exitCode, stdout: stdout, stderr: stderr, serverVersionAndHash: aeroSporkVersionAndHash)
}

/// The answers that need no window tree: help text, argument errors, and commands the socket
/// refuses. nil means the command has to actually run. Split out of `newConnection` so the
/// exit-code mapping is unit-testable without a live socket.
func nonRunningAnswer(command: (any Command)?, help: String?, err: String?) -> ServerAnswer? {
    if let help { return serverAnswer(ExitCode.success, stdout: help) }
    if let err { return serverAnswer(ExitCode.badArgs, stderr: err) }
    // Defence in depth. The socket parses an args array, where `exec-and-forget` is not registered and
    // fails as `err` above, so a request from the socket never reaches this branch.
    if command?.isExec == true { return serverAnswer(ExitCode.badArgs, stderr: "exec-and-forget is prohibited in CLI") }
    return nil
}

/// The frame for `ans`. An answer over the frame limit, which `sendMessage` refuses, becomes a small
/// failure that says so: otherwise the client gets nothing and reports that the server did not answer.
func encodedAnswer(_ ans: ServerAnswer) -> Data? {
    guard let data = try? JSONEncoder().encode(ans) else { return nil }
    if data.count <= Int(UnixSocketConnection.maxFrameSize) { return data }
    return try? JSONEncoder().encode(serverAnswer(
        ExitCode.failure,
        stderr: "The output is too large to send (\(data.count) bytes, the limit is \(UnixSocketConnection.maxFrameSize) bytes)",
    ))
}

/// What makes two CLI failures the same record in the log.
struct CliFailureKey: Equatable {
    let args: [String]
    let exitCode: Int32
    let stderr: String
}

/// Whether to log `failure`, given the failure that answered the command before it (nil after a
/// success). `AppLog` is always on, and a status bar polling a failing query, such as
/// `list-windows --focused` on an empty workspace, wrote a record on every poll.
func shouldLogCliFailure(_ failure: CliFailureKey, last: CliFailureKey?) -> Bool { failure != last }

/// On the main actor because connections run concurrently.
@MainActor private var lastCliFailure: CliFailureKey? = nil
@MainActor private var lastCliFailureRepeats = 0

/// Logs a failed socket command, once per run of identical failures, and the run's length when it
/// ends. Only the socket comes here: keybindings run in-process. Only the command name is public: its
/// arguments and its stderr can hold window titles, paths and workspace names, and a bug report
/// carries the public part of the log.
@MainActor func logCliAnswer(args: [String], _ answer: ServerAnswer) {
    let failure = answer.exitCode == ExitCode.success ? nil : CliFailureKey(args: args, exitCode: answer.exitCode, stderr: answer.stderr)
    if let failure, !shouldLogCliFailure(failure, last: lastCliFailure) {
        lastCliFailureRepeats += 1
        return
    }
    if let last = lastCliFailure, lastCliFailureRepeats > 0 {
        AppLog.server.error("'\(last.args.first ?? "", privacy: .public) \(last.args.dropFirst().joined(separator: " "), privacy: .private)': previous failure repeated \(lastCliFailureRepeats) times")
    }
    lastCliFailure = failure
    lastCliFailureRepeats = 0
    if let failure {
        AppLog.server.error("'\(args.first ?? "", privacy: .public) \(args.dropFirst().joined(separator: " "), privacy: .private)' exited \(failure.exitCode): \(failure.stderr, privacy: .private)")
    }
}

/// Runs a blocking socket call on `queue` and suspends until it returns.
///
/// Called directly it would block a thread of the cooperative pool, which is only as wide as the core
/// count and shared by every async task in the app: that many stuck clients stop all of them. A
/// private serial queue gets a thread of its own while it blocks; `DispatchQueue.global()` is another
/// limited pool.
private func blockingSocketCall<T: Sendable>(on queue: DispatchQueue, _ body: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { continuation in
        queue.async { continuation.resume(returning: body()) }
    }
}

let serverDisabledMessage = "\(aeroSporkAppName) server is disabled and doesn't accept commands. Run 'aerospork enable on' to enable it"

/// `subscribe`: the snapshot, then a frame for each event, until the client hangs up, the broadcaster drops it
/// for falling behind, or `enable off` ends every stream. The main actor is taken only to register, which is
/// where the snapshot is read. The frames are written on the subscriber's own queue.
private func streamEvents(_ events: Set<SubscribeEvent>, to socket: UnixSocketConnection, waitingOn queue: DispatchQueue) async {
    let subscriber = Subscriber(
        events: events,
        send: { answer in encodedAnswer(answer).map { socket.sendMessage($0) } ?? false },
        hangUp: { socket.shutdown() },
    )
    // One main-actor step, so an `enable off` cannot fall between the check and the registration.
    let refusal: String? = await MainActor.run {
        if !TrayMenuModel.shared.isEnabled { return serverDisabledMessage }
        if EventBroadcaster.shared.add(subscriber) { return nil }
        return "\(aeroSporkAppName) already streams to \(EventBroadcaster.maxSubscribers) subscribers. Stop one, then subscribe again"
    }
    if let refusal {
        let data = encodedAnswer(serverAnswer(ExitCode.failure, stderr: refusal))
        _ = await blockingSocketCall(on: queue) { data.map { socket.sendMessage($0) } }
        return
    }
    await blockingSocketCall(on: queue) { socket.waitForHangUp() }
    await EventBroadcaster.shared.remove(subscriber)
    socket.shutdown() // a write blocked on a client that stopped reading fails now, not at its deadline
    await subscriber.drain() // before `newConnection` closes the descriptor the writes use
}

/// Holds nothing while it waits on the client. The main actor is only taken to run the command, and
/// the reply is written after `runSession` has returned and left `sessionGate`, so a client that
/// stops reading delays itself and not the session queued behind it.
func newConnection(_ socket: UnixSocketConnection) async {
    let ioQueue = DispatchQueue(label: "\(aeroSporkAppId).cli-connection")
    func answerToClient(_ ans: ServerAnswer) async {
        guard let data = encodedAnswer(ans) else { return }
        _ = await blockingSocketCall(on: ioQueue) { socket.sendMessage(data) }
    }
    defer {
        socket.close()
    }
    while true {
        let rawRequest: Data
        do {
            let result = await blockingSocketCall(on: ioQueue) { Result { try socket.recvMessage() } }
            guard let received = try result.get() else { return } // peer closed, or the frame timed out
            rawRequest = received
        } catch {
            // Framing is desynchronized after a rejected header, so answer once and hang up.
            await answerToClient(serverAnswer(ExitCode.badArgs, stderr: "Rejected request: \(error)"))
            return
        }
        if rawRequest.isEmpty {
            await answerToClient(serverAnswer(ExitCode.badArgs, stderr: "Empty request"))
            return
        }
        let _request = ClientRequest.decodeJson(rawRequest)
        guard let request: ClientRequest = _request.getOrNil() else {
            await answerToClient(serverAnswer(
                ExitCode.badArgs,
                stderr: """
                    Can't parse request '\(String(decoding: rawRequest.prefix(200), as: UTF8.self))'.
                    Error: \(_request.failureOrNil.prettyDescription)
                    """,
            ))
            continue
        }
        let (command, help, err) = parseCommand(request.args).unwrap()
        guard let token: RunSessionGuard = await .isServerEnabled(orIsEnableCommand: command) else {
            await answerToClient(serverAnswer(ExitCode.failure, stderr: serverDisabledMessage))
            continue
        }
        if let ans = nonRunningAnswer(command: command, help: help, err: err) {
            await answerToClient(ans)
            continue
        }
        // Before `runSession`: a stream holds no session and never waits on `sessionGate`.
        if let command = command as? SubscribeCommand {
            await streamEvents(command.args.subscribedEvents, to: socket, waitingOn: ioQueue)
            return
        }
        if let command {
            let _answer: Result<ServerAnswer, Error> = await Task { @MainActor in
                try await runSession(.socketServer, token) { () throws in
                    if !command.isQuery { WorkspaceMemory.stopRestoringLayouts() }
                    // `defaultEnv`, not the caller's AEROSPORK_ variables. A daemon launched from a callback
                    // inherits the AEROSPORK_WINDOW_ID of the window that fired it, so forwarding them would
                    // aim that daemon's later CLI calls at a window long gone.
                    let cmdResult = try await command.run(.defaultEnv, CmdStdin(request.stdin))
                    return ServerAnswer(
                        exitCode: cmdResult.exitCode,
                        stdout: cmdResult.stdout.joined(separator: "\n"),
                        stderr: cmdResult.stderr.joined(separator: "\n"),
                        serverVersionAndHash: aeroSporkVersionAndHash,
                    )
                }
            }.result
            let answer = _answer.getOrNil() ??
                serverAnswer(ExitCode.failure, stderr: "Fail to await main thread. \(_answer.failureOrNil?.localizedDescription ?? "")")
            await logCliAnswer(args: request.args, answer)
            await answerToClient(answer)
            continue
        }
        die("Unreachable")
    }
}
