import AppKit
import Common

class GlobalObserver {
    private static func onNotif(_ notification: Notification) {
        // Third line of defence against lock screen window. See: closedWindowsCache
        // Second and third lines of defence are technically needed only to avoid potential flickering
        let nsApp = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if nsApp?.bundleIdentifier == lockScreenAppBundleId {
            return
        }
        let notifName = notification.name.rawValue
        Task { @MainActor in
            if let nsApp { MacApp.noteAppChanged(nsApp) }
            if !TrayMenuModel.shared.isEnabled { return }
            if notifName == NSWorkspace.didActivateApplicationNotification.rawValue {
                runRefreshSession(.globalObserver(notifName), screenIsDefinitelyUnlocked: false, optimisticallyPreLayoutWorkspaces: true)
            } else {
                runRefreshSession(.globalObserver(notifName), screenIsDefinitelyUnlocked: false)
            }
        }
    }

    private static func onHideApp(_ notification: Notification) {
        let notifName = notification.name.rawValue
        runDetached("onHideApp") {
            guard let token: RunSessionGuard = .isServerEnabled else { return }
            try await runSession(.globalObserver(notifName), token) {
                if config.automaticallyUnhideMacosHiddenApps {
                    if let w = prevFocus?.windowOrNil,
                       w.macAppUnsafe.nsApp.isHidden,
                       // "Hide others" (cmd-alt-h) -> don't force focus
                       // "Hide app" (cmd-h) -> force focus
                       MacApp.allAppsMap.values.count(where: { $0.nsApp.isHidden }) == 1
                    {
                        // Force focus
                        _ = w.focusWindow()
                        w.nativeFocus()
                    }
                    for app in MacApp.allAppsMap.values {
                        app.nsApp.unhide()
                    }
                }
            }
        }
    }

    @MainActor
    static func initObserver() {
        // Otherwise the first wake reads as a changed monitor set, and rebalances workspaces.
        lastMonitorSignature = monitorSetSignature()
        MacApp.startRegularAppSweep()
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main, using: onNotif)
        nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main, using: onNotif)
        nc.addObserver(forName: NSWorkspace.didHideApplicationNotification, object: nil, queue: .main, using: onHideApp)
        nc.addObserver(forName: NSWorkspace.didUnhideApplicationNotification, object: nil, queue: .main, using: onNotif)
        nc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main, using: onNotif)
        nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main, using: onNotif)

        // Monitor change detection
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                onMonitorConfigurationChanged()
            }
        }

        var press: (id: CGWindowID, point: CGPoint, desktop: Bool)?
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
            // Both ends of the click, and now: a drag can end on the desktop, and a close button uncovers it.
            let id = CGWindowID(clamping: NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0))
            if event.type == .leftMouseDown {
                press = (id, mouseLocation, isDesktop(id))
                return
            }
            let onDesktop = press?.desktop == true && isDesktop(id)
            let start = press
            press = nil
            let end = mouseLocation
            runDetached("didActivateApp") {
                guard let token: RunSessionGuard = .isServerEnabled else { return }
                resetClosedWindowsCache()
                if let start { noteReleasedEdge(start.id, from: start.point, to: end) }
                let clickedMonitor = end.monitorApproximation
                switch () {
                    case _ where clickedMonitor.activeWorkspace != focus.workspace:
                        try await clickedOnOtherMonitor(clickedMonitor.activeWorkspace, onDesktop: onDesktop, token)
                    // Detect close button clicks for unfocused windows. Yes, kAXUIElementDestroyedNotification is that unreliable
                    //  And trigger new window detection that could be delayed due to mouseDown event
                    default:
                        let reason: RefreshSessionEvent = currentlyManipulatedWithMouseWindowId == nil ? .globalObserverLeftMouseUp : .resetManipulatedWithMouse
                        runRefreshSession(reason, screenIsDefinitelyUnlocked: true)
                }
            }
        }
    }

    /// A click on the monitor that shows `workspace`, which is not the focused one. On the bare desktop, the
    /// workspace takes focus and its most recent window comes forward. Anywhere else macOS has already given the
    /// keyboard to what was clicked, and this only follows it: raising a window put another app over the clicked
    /// one whenever AeroSpork did not have that window (#97).
    @MainActor
    static func clickedOnOtherMonitor(_ workspace: Workspace, onDesktop: Bool, _ token: RunSessionGuard) async throws {
        try await runSession(.globalObserverLeftMouseUp, token, pushesFocus: onDesktop) {
            let clicked: Window?
            do {
                clicked = onDesktop ? nil : try await getNativeFocusedWindow()
            } catch is NativeFocusUnknown {
                return // the keyboard may not have moved, and once the app answers, the focus sync follows it (#39)
            }
            // The keyboard stayed on another workspace: a drag that ended here, or the menu bar.
            if let actual = clicked?.visualWorkspace, actual != workspace { return }
            if clicked?.focusWindow() != true { _ = workspace.focusWorkspace() }
        }
    }

    /// The desktop and its icons are windows below the normal level. By hit shape, not by bounds, so an overlay
    /// that lets clicks through does not count. No Accessibility call; about 0.2 ms.
    @MainActor
    private static func isDesktop(_ id: CGWindowID) -> Bool {
        let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]]
        return (info?.first?[kCGWindowLayer as String] as? Int).map { $0 < 0 } ?? false
    }

    // DisplayLink docks fire didChangeScreenParametersNotification in bursts during a single
    // connect (multi-stage settle) and on flap. Coalesce bursts into one refresh+rebalance.
    @MainActor private static var pendingMonitorReconfigTask: Task<Void, Never>?
    // Set-based signal: rebalance when the monitor arrangement actually changes, not just the count.
    @MainActor private static var lastMonitorSignature: String?

    @MainActor
    private static func onMonitorConfigurationChanged() {
        pendingMonitorReconfigTask?.cancel()
        pendingMonitorReconfigTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            applyMonitorConfigurationChange()
        }
    }

    @MainActor
    private static func applyMonitorConfigurationChange() {
        guard let token: RunSessionGuard = .isServerEnabled else { return }

        let signature = monitorSetSignature()

        // Not left to `gcMonitors`, which only looks at the count: two panels trading places keep it.
        if signature != lastMonitorSignature {
            rearrangeWorkspacesOnMonitors()
            // Here and never in `gcMonitors`, which runs on every refresh. DisplayLink flapping and zero-screen
            // sets were not measurable without it. A rearrange onto no screens is skipped.
            let count = monitors.count
            AppLog.session.notice("monitor set changed: \(count, privacy: .public) monitors, rearranged: \(count > 0 ? "yes" : "no", privacy: .public)")
        }

        // Run a refresh session to update monitor state
        // DisplayLink panels drop while the displays sleep, which can be behind the lock screen.
        runRefreshSession(.globalObserver("didChangeScreenParameters"), screenIsDefinitelyUnlocked: !screenIsLocked())

        // Rebalance only when the monitor set changed (count or arrangement) — e.g. reconnecting
        // identical DisplayLink panels in a different layout. Never rebalance when nothing changed.
        if config.autoMoveWorkspacesOnMonitorConnect && signature != lastMonitorSignature {
            runDetached("screenParametersChanged") {
                try await runSession(.globalObserver("autoMoveWorkspaces"), token) {
                    gcMonitors() // the refresh that would do it is only requested so far
                    autoMoveWorkspacesToAssignedMonitors()
                }
            }
        }
        lastMonitorSignature = signature
    }

    /// Not private: covered directly by `MonitorIdentityTest`.
    @MainActor
    static func monitorSetSignature() -> String {
        sortedMonitors
            // The UUID is the only stable per-panel identity. `name` is macOS `localizedName`, whose
            // "(1)"/"(2)" suffixes are handed out by connection order — so two identical panels that
            // swap enumeration order across a DisplayLink flap produced an *unchanged* signature and
            // no rebalance, leaving workspaces on the wrong physical screens.
            .map { "\($0.fingerprint?.displayUUID ?? $0.name)|\($0.rect.topLeftX),\($0.rect.topLeftY),\($0.rect.width),\($0.rect.height)" }
            .joined(separator: ";")
    }
}
