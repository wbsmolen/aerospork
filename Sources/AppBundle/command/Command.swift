import AppKit
import Common

protocol Command: AeroAny, Equatable, Sendable {
    associatedtype T where T: CmdArgs
    var args: T { get }
    @MainActor
    func run(_ env: CmdEnv, _ io: CmdIo) async throws -> Bool
}

extension Command {
    /// Only reads. The commands a status bar runs all the time.
    var isQuery: Bool {
        let kind = T.info.kind
        return kind.rawValue.hasPrefix("list-") || kind == .config || kind == .debugWindows
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        return lhs.args.equals(rhs.args)
    }

    nonisolated func equals(_ other: any Command) -> Bool {
        (other as? Self).flatMap { self == $0 } ?? false
    }
}

extension Command {
    var info: CmdStaticInfo { T.info }
}

extension Command {
    @MainActor
    @discardableResult
    func run(_ env: CmdEnv, _ stdin: CmdStdin) async throws -> CmdResult {
        return try await [self].runCmdSeq(env, stdin)
    }

    var isExec: Bool { self is ExecAndForgetCommand }
}

// There are 4 entry points for running commands:
// 1. config keybindings
// 2. CLI requests to server
// 3. on-window-detected callback
// 4. Tray icon buttons
extension [Command] {
    @MainActor
    func runCmdSeq(_ env: CmdEnv, _ io: sending CmdIo) async throws -> Bool {
        debugLog("CMDSEQ: Running \(self.count) command(s)")
        var isSucc = true
        for (index, command) in self.enumerated() {
            debugLog("CMDSEQ: Executing command \(index + 1)/\(self.count): \(Swift.type(of: command))")
            let errorsBefore = io.stderr.count
            let commandResult = try await command.run(env, io)
            isSucc = commandResult && isSucc
            // With the reason: a binding has no terminal, so the trace is the only place a refusal shows up (#82).
            debugLog("CMDSEQ: Command \(Swift.type(of: command)) returned: \(commandResult)"
                + (commandResult ? "" : ": " + io.stderr.dropFirst(errorsBefore).joined(separator: " ")))
            refreshModel()
        }
        debugLog("CMDSEQ: Sequence completed with overall success: \(isSucc)")
        return isSucc
    }

    @MainActor
    func runCmdSeq(_ env: CmdEnv, _ stdin: CmdStdin) async throws -> CmdResult {
        let io: CmdIo = CmdIo(stdin: stdin)
        let isSucc = try await runCmdSeq(env, io)
        return CmdResult(stdout: io.stdout, stderr: io.stderr, exitCode: isSucc ? 0 : 1)
    }
}
