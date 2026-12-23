import Common

extension CmdArgs {
    @MainActor
    var workspace: Workspace? {
        if let workspaceName { Workspace.get(byName: workspaceName.raw) } else { nil }
    }

    @MainActor
    func resolveTargetOrReportError(_ env: CmdEnv, _ io: CmdIo) -> LiveFocus? {
        // Flags
        if let windowId {
            if let wi = Window.get(byId: windowId) {
                return wi.toLiveFocusOrReportError(io)
            } else {
                io.err("Invalid <window-id> \(windowId) passed to --window-id")
                return nil
            }
        }
        if let workspace {
            return workspace.toLiveFocus()
        }
        // Env
        if let windowId = env.windowId {
            if let wi = Window.get(byId: windowId) {
                return wi.toLiveFocusOrReportError(io)
            } else {
                io.err("Invalid <window-id> \(windowId) specified in \(windowIdEnvVar) env variable. " +
                    "The window is gone -- unset \(windowIdEnvVar) or pass --window-id explicitly")
                return nil
            }
        }
        if let wsName = env.workspaceName {
            return Workspace.get(byName: wsName).toLiveFocus()
        }
        // Real Focus
        return focus
    }

    /// For the commands that close windows. The others can be undone, and are of use from the Settings window, to try
    /// a new shortcut. A close can lose work, so it never falls on a window behind the one the user types in.
    @MainActor
    func resolveWindowToCloseOrReportError(_ env: CmdEnv, _ io: CmdIo) -> Window? {
        if windowId == nil, env.windowId == nil, focusedWindowIsBehindAnother {
            io.err("AeroSpork doesn't manage the focused window, so nothing was closed")
            return nil
        }
        guard let target = resolveTargetOrReportError(env, io) else { return nil }
        guard let window = target.windowOrNil else {
            io.err("Empty workspace")
            return nil
        }
        return window
    }
}

extension Window {
    @MainActor
    func toLiveFocusOrReportError(_ io: CmdIo) -> LiveFocus? {
        if let result = toLiveFocusOrNil() {
            return result
        } else {
            io.err("Window \(windowId) doesn't belong to any monitor. And thus can't even define a focused workspace")
            return nil
        }
    }
}
