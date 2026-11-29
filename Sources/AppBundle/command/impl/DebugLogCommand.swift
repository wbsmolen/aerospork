import AppKit
import Common

/// Switches verbose tracing in the running app. It took setting `AEROSPORK_DEBUG_LOG` with `launchctl`
/// and a restart that had to wait for the old copy to exit, both ways. The variable still turns it on
/// at launch.
struct DebugLogCommand: Command {
    let args: DebugLogCmdArgs

    func run(_ env: CmdEnv, _ io: CmdIo) -> Bool {
        isDebugLoggingEnabled = resolveToggle(args.targetState.val, current: isDebugLoggingEnabled)
        // `.notice`, which `log show` keeps, in the words of the startup record, so the check that the
        // trace is on is the same whichever way it was switched.
        AppLog.config.notice("Verbose tracing: \(isDebugLoggingEnabled ? "on" : "off", privacy: .public), switched by debug-log")
        return true
    }
}
