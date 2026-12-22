import AppKit
import Common

final class MacWindow: Window {
    let macApp: MacApp
    private var prevUnhiddenProportionalPositionInsideWorkspaceRect: CGPoint?
    /// Where a parked window goes when it is shown again, as a share of its monitor. Nil unless parked.
    var parkedPosition: CGPoint? {
        get { prevUnhiddenProportionalPositionInsideWorkspaceRect }
        set { prevUnhiddenProportionalPositionInsideWorkspaceRect = newValue }
    }
    let registeredAt = Date()
    /// Where a window that first looks like a popup goes once it turns out not to be one: the user may
    /// have switched away by the time the re-check notices.
    private(set) var workspaceNameAtRegistration: String?

    @MainActor
    private init(_ id: UInt32, _ actor: MacApp, lastFloatingSize: CGSize?, parent: NonLeafTreeNodeObject, adaptiveWeight: CGFloat, index: Int) {
        self.macApp = actor
        super.init(id: id, actor, lastFloatingSize: lastFloatingSize, parent: parent, adaptiveWeight: adaptiveWeight, index: index)
    }

    @MainActor static var allWindowsMap: [UInt32: MacWindow] = [:]
    @MainActor static var allWindows: [MacWindow] { Array(allWindowsMap.values) }

    @MainActor
    @discardableResult
    static func getOrRegister(windowId: UInt32, macApp: MacApp) async throws -> MacWindow {
        if let existing = allWindowsMap[windowId] { return existing }
        let rect = try await macApp.getAxRect(windowId)
        // Where this window was before the restart, when it is provably the same window. Any first
        // registration asks, not only startup: an app that answers AX late after a restart would otherwise
        // land on the focused workspace. An entry is spent once used, and ids are monotonic per WindowServer
        // session, so nothing registered later can match -- including a live window collected by mistake
        // and re-detected, which must not be dragged back to where it was at launch.
        //
        // Location is the fallback, not the first answer: at a cold start no workspace is active, so that
        // branch resolves to a stub invented from the first keybound name in sort order -- which a named
        // workspace like `A` can never be.
        // A window in the scratchpad has no workspace, so it is asked first: it must not restore a workspace.
        let toScratchpad = WorkspaceMemory.returnsToScratchpad(windowId: windowId)
        let remembered = toScratchpad ? nil : WorkspaceMemory.restoredWorkspace(forWindowId: windowId, bundleId: macApp.bundleId)
        let workspace = remembered
            ?? (isStartup ? (rect?.center.monitorApproximation ?? mainMonitor).activeWorkspace : focus.workspace)
        var data = try await unbindAndGetBindingDataForNewWindow(windowId, macApp, workspace, window: nil)

        // atomic synchronous section
        if let existing = allWindowsMap[windowId] { return existing }
        let isRemembered = remembered != nil
        if isRemembered { data = WorkspaceMemory.restoredBinding(of: windowId, on: workspace, default: data) }
        if toScratchpad {
            data = BindingData(parent: scratchpadContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
            scratchpadWindowsPutAwayWhileNamed.insert(windowId) // it was put away already; registering is no request to see it
        }
        let window = MacWindow(windowId, macApp, lastFloatingSize: rect?.size, parent: data.parent, adaptiveWeight: data.adaptiveWeight, index: data.index)
        allWindowsMap[windowId] = window
        window.workspaceNameAtRegistration = workspace.name
        if isRemembered { WorkspaceMemory.restoreState(of: window) }

        // Committed: from here the window is registered, and no refresh looks at it as new again. So
        // the rest runs to the end even if this refresh is cancelled; see `shieldedFromCancellation`.
        try await shieldedFromCancellation {
            try await debugWindowsIfRecording(window)
            // A tab beside known tabs is no new window, wherever a rule or the file would put one. It replaces
            // the tab it opened from here and now, before any layout: `syncFocusFromMacOs` registers windows, and
            // some refreshes lay out straight after that, which would squeeze the row for a frame.
            let tabsBeside = try await macApp.knownTabsBeside(windowId)
            if let tab = tabsBeside.compactMap({ MacWindow.allWindowsMap[$0] }).first(where: \.holdsTabPlace) { window.takePlace(of: tab) }
            let isNewTab = !tabsBeside.isEmpty
            if isRemembered, !isNewTab, window.parent is TilingContainer { try await WorkspaceMemory.restoreLayout(of: workspace) }
            if try await !restoreClosedWindowsCacheIfNeeded(newlyDetectedWindow: window) {
                // A rule runs once, when a window first appears, and this one appeared before the restart.
                // Running it again would undo a move made by hand since. `during-aerospork-startup = true`
                // is a request to run at startup, so those still do.
                if !isNewTab { try await tryOnWindowDetected(window, onlyStartupRules: isRemembered) }
                window.applyNewWindowPlacement(isRemembered: isRemembered, isNewTab: isNewTab)
                if window.isPopup, !isRemembered, !isNewTab, !isStartup {
                    window.placesWhenPromoted = true
                    window.tileAtRegistration = workspace.mostRecentWindowRecursive?.windowId
                }
            }
        }
        // A window that arrives looking like a popup is re-checked by `validateStillPopups` -- but only
        // when something refreshes, and an app still drawing its first window (Electron) may send
        // nothing more. Two bounded looks, so it is laid out and its rules run without a click (#40).
        if window.isPopup {
            scheduleFollowUpRefresh(after: 1, "popupRecheck") { window.isPopup }
            scheduleFollowUpRefresh(after: 3, "popupRecheck") { window.isPopup }
        }
        return window
    }

    @MainActor
    private var isPopup: Bool {
        if case .macosPopupWindowsContainer = parent?.cases { true } else { false }
    }

    @MainActor
    func isWindowHeuristic() async throws -> Bool {
        try await macApp.isWindowHeuristic(windowId)
    }

    @MainActor
    func isDialogHeuristic() async throws -> Bool {
        try await macApp.isDialogHeuristic(windowId)
    }

    @MainActor
    override func getAxUiElementWindowType() async throws -> AxUiElementWindowType {
        try await macApp.getAxUiElementWindowType(windowId)
    }

    @MainActor
    func dumpAxInfo() async throws -> [String: Json] {
        try await macApp.dumpWindowAxInfo(windowId: windowId)
    }

    override func setNativeFullscreen(_ value: Bool) {
        macApp.setNativeFullscreen(windowId, value)
    }

    override func setNativeMinimized(_ value: Bool) {
        macApp.setNativeMinimized(windowId, value)
    }

    override func unhideApp() {
        macApp.nsApp.unhide()
    }

    // skipClosedWindowsCache is an optimization when it's definitely not necessary to cache closed window.
    //                        If you are unsure, it's better to pass `false`
    @MainActor
    func garbageCollect(skipClosedWindowsCache: Bool) {
        if MacWindow.allWindowsMap.removeValue(forKey: windowId) == nil {
            return
        }
        macApp.forget(windowId)
        if !skipClosedWindowsCache { cacheClosedWindowIfNeeded(window: self) }
        for workspace in Workspace.all { workspace.rootTilingContainer.forgetAway { $0 == windowId } }
        passTabPlaceOn()
        returnShareToDonor()
        let parent = unbindForGood().parent
        let deadWindowWorkspace = parent.nodeWorkspace
        let focus = focus
        // See `shouldRestoreFocusAfterDeath`. The old test was "the dead window was on the focused
        // workspace", which moved the user whenever ANY window died there -- including one that only
        // looked dead, before the `isDestroyed()` fix above.
        if shouldRestoreFocusAfterDeath(of: windowId, on: deadWindowWorkspace), let deadWindowWorkspace {
            switch parent.cases {
                case .tilingContainer, .workspace, .macosHiddenAppsWindowsContainer, .macosFullscreenWindowsContainer:
                    let deadWindowFocus = deadWindowWorkspace.toLiveFocus()
                    _ = setFocus(to: deadWindowFocus)
                    let successor = deadWindowFocus.windowOrNil?.windowId ?? 0
                    AppLog.session.notice("focus moved by window death: \(self.windowId, privacy: .public) (\(self.app.bundleId ?? "?", privacy: .public)) died on \(deadWindowWorkspace.name, privacy: .public), focus -> \(successor, privacy: .public)")
                    // Guard against the "Apple Reminders popup" bug
                    // -- which is about focus still being on the dead window's workspace. When macOS
                    // has already moved us to another workspace, `focus` is a window over there, often
                    // of the SAME app (cmd-W in Chrome keys Chrome's next window), and skipping the push
                    // on the pid alone left the keyboard on a window parked off screen.
                    if focus.workspace != deadWindowWorkspace || focus.windowOrNil?.app.pid != app.pid {
                        // Force focus: otherwise macOS leaves the app focused with no window to type into. Not
                        // when the keyboard is in a window we don't have, which this would cover (#97).
                        if !nativeFocusIsUnregistered { deadWindowFocus.windowOrNil?.nativeFocus() }
                    }
                case .macosPopupWindowsContainer, .macosMinimizedWindowsContainer, .scratchpadContainer:
                    break // Don't switch back on popup destruction
            }
        }
    }

    @MainActor override var title: String { get async throws { try await macApp.getAxTitle(windowId) ?? "" } }
    @MainActor override var isMacosFullscreen: Bool { get async throws { try await macApp.isMacosNativeFullscreen(windowId) == true } }
    @MainActor override var isMacosMinimized: Bool { get async throws { try await macApp.isMacosNativeMinimized(windowId) == true } }
    @MainActor override func macosNativeState() async throws -> (fullscreen: Bool, minimized: Bool) {
        // Unanswered is not "neither": see `nativeStateTheTreeRecords`.
        try await macApp.macosNativeState(windowId) ?? nativeStateTheTreeRecords(for: self)
    }

    @MainActor
    override func nativeFocus() {
        macApp.nativeFocus(windowId)
    }

    override func closeAxWindow() {
        // Cached, unlike a quit: pressing close may only raise an unsaved-changes sheet, and the window
        // that stays is then detected again. The cache puts it back where it was and doesn't re-run its
        // rules; without it, it came back as a new window on the focused workspace.
        garbageCollect(skipClosedWindowsCache: false)
        macApp.closeAndUnregisterAxWindow(windowId)
    }

    @MainActor
    func hideInCorner(on visibleRect: Rect, otherMonitors: [Rect]) async throws {
        // Don't accidentally override prevUnhiddenEmulationPosition in case of subsequent
        // `hideEmulation` calls
        if !isHiddenInCorner {
            // A tiled window's position is only ever used if it turns floating while parked, and layout put it
            // where it last applied, so that answers without an awaited round trip per departing window.
            let needsRead = parkNeedsFrameRead(
                parentIsTiling: parent is TilingContainer,
                lastApplied: lastAppliedLayoutPhysicalRect,
                appTimedOut: MacApp.timedOutThisPass.contains(macApp.pid),
            )
            // An unreadable frame leaves the window alone, as does an app that timed out this pass: parking it
            // would queue a job that waits out the timeout on that app's thread.
            guard let windowRect = needsRead ? try await getAxRect() : lastAppliedLayoutPhysicalRect else { return }
            prevUnhiddenProportionalPositionInsideWorkspaceRect = proportionalPosition(of: windowRect)
        }
        // Zoom moves its window when a one-pixel sliver of it is left on screen, so it gets none
        let sliver: CGFloat = macApp.isZoom ? 0 : 1
        macApp.hideAxWindow(windowId) { size in
            hideSpot(for: size, on: visibleRect, otherMonitors: otherMonitors, sliver: sliver)
        }
    }

    /// Where this window belongs once it is no longer parked.
    @MainActor
    var unparkedTopLeftCorner: CGPoint? {
        guard let prevUnhiddenProportionalPositionInsideWorkspaceRect, let monitor = unparkedMonitor else { return nil }
        let workspaceRect = monitor.rect
        return workspaceRect.topLeftCorner + CGPoint(
            x: workspaceRect.width * prevUnhiddenProportionalPositionInsideWorkspaceRect.x,
            y: workspaceRect.height * prevUnhiddenProportionalPositionInsideWorkspaceRect.y,
        )
    }

    @MainActor
    func unhideFromCorner() {
        guard prevUnhiddenProportionalPositionInsideWorkspaceRect != nil else { return }
        // Hiding only makes sense for workspace windows, and the scratchpad's, which `enable off` shows.
        guard nodeWorkspace != nil || parent is ScratchpadContainer else { return }
        guard let parent else { return }

        switch getChildParentRelation(child: self, parent: parent) {
            // Just a small optimization to avoid unnecessary AX calls for non floating windows
            // Tiling windows should be unhidden with layoutRecursive anyway
            case .floatingWindow, .scratchpadWindow:
                if let unparkedTopLeftCorner { setAxTopLeftCorner(unparkedTopLeftCorner) }
            case .macosNativeFullscreenWindow, .macosNativeHiddenAppWindow, .macosNativeMinimizedWindow,
                 .macosPopupWindow, .tiling, .rootTilingContainer, .shimContainerRelation: break
        }

        self.prevUnhiddenProportionalPositionInsideWorkspaceRect = nil
    }

    override var isHiddenInCorner: Bool {
        prevUnhiddenProportionalPositionInsideWorkspaceRect != nil
    }

    @MainActor
    override func getAxSize() async throws -> CGSize? {
        try await macApp.getAxSize(windowId)
    }

    override func setAxTopLeftCorner(_ point: CGPoint) {
        macApp.setAxTopLeftCorner(windowId, point)
    }

    override func setAxFrame(_ topLeft: CGPoint?, _ size: CGSize?) {
        macApp.setAxFrame(windowId, topLeft, size)
    }

    @MainActor
    override func setAxFrameBlocking(_ topLeft: CGPoint?, _ size: CGSize?) async throws {
        try await macApp.setAxFrameBlocking(windowId, topLeft, size)
    }

    override func setSizeAsync(_ size: CGSize) {
        macApp.setAxSize(windowId, size)
    }

    override func getAxTopLeftCorner() async throws -> CGPoint? {
        try await macApp.getAxTopLeftCorner(windowId)
    }

    override func getAxRect() async throws -> Rect? {
        try await macApp.getAxRect(windowId)
    }
}

/// Does parking a window need its frame read from the app? Not for a tiled window that layout has placed, of an
/// app that has answered this pass.
func parkNeedsFrameRead(parentIsTiling: Bool, lastApplied: Rect?, appTimedOut: Bool) -> Bool {
    !parentIsTiling || lastApplied == nil || appTimedOut
}

/// Where `rect` sits on its monitor, as a share of the monitor's size. Similar to layoutFloatingWindow. Non idempotent.
func proportionalPosition(of rect: Rect) -> CGPoint {
    let monitorRect = rect.center.monitorApproximation.rect
    let absolutePoint = rect.topLeftCorner - monitorRect.topLeftCorner
    return CGPoint(x: absolutePoint.x / monitorRect.width, y: absolutePoint.y / monitorRect.height)
}

extension Window {
    @MainActor
    func relayoutWindow(on workspace: Workspace, forceTile: Bool = false) async throws {
        let data = forceTile
            ? unbindAndGetBindingDataForNewTilingWindow(workspace, window: self)
            : unbindAndGetBindingDataForNewWindow(try await getAxUiElementWindowType(), workspace, window: self)
        bind(to: data.parent, adaptiveWeight: data.adaptiveWeight, index: data.index)
    }

    /// `new-window-placement = 'nest'`: a new tiled window shares the tile of the focused window with it, in a
    /// container of their own, instead of taking a share of the whole row. `'longer-side'`: it takes half of
    /// that tile, cut across the tile's longer side, so a wide monitor gets columns, not strips. Called once, at registration, after
    /// the window rules, so a window a rule moved nests where it lands, beside that workspace's focused window.
    ///
    /// Never for a window from workspace memory (the file has its place), a new native tab (it took its
    /// group's tile), or the windows already open at startup. A window macOS gives back comes through
    /// `takeAwaySlot`, and `layout tiling` through `relayoutWindow`: neither calls this.
    ///
    /// Also called once more for a window that looked like a popup and turned out not to be one, with the tile
    /// focused when it appeared (`placeWhenPromoted`). That tile wins while it is on the window's workspace.
    @MainActor
    func applyNewWindowPlacement(isRemembered: Bool, isNewTab: Bool, besideTileId: UInt32? = nil) {
        guard config.newWindowPlacement != .sibling, !isRemembered, !isNewTab, !isStartup,
              layoutReason == .standard, parent is TilingContainer, let workspace = nodeWorkspace else { return }
        let own = unbindFromParent()
        let chosen = besideTileId.flatMap { Window.get(byId: $0) }.flatMap { $0.nodeWorkspace === workspace ? $0 : nil }
        // Alone in its container, the tile already is that container's whole space: nesting would only flip it.
        guard let tile = chosen ?? workspace.mostRecentWindowRecursive, let row = tile.parent as? TilingContainer,
              row.layout == .tiles, row.children.count > 1
        else {
            bind(to: own.parent, adaptiveWeight: own.adaptiveWeight, index: own.index)
            return
        }
        let orientation: Orientation
        if config.newWindowPlacement == .longerSide {
            // Across the longer side. An exact square, or a tile not laid out yet, turns the split as `nest` does,
            // without depending on monitor aspect ratio.
            orientation = if let rect = tile.lastAppliedLayoutVirtualRect, rect.width != rect.height {
                rect.width > rect.height ? .h : .v
            } else {
                row.orientation.opposite
            }
            if orientation == row.orientation {
                // Along the row: a container of the row's own orientation would be flipped by normalization, so the
                // window joins the row with half of the tile's share, and gives it back when it closes.
                tile.setWeight(orientation, tile.getWeight(orientation) / 2)
                bind(to: row, adaptiveWeight: tile.getWeight(orientation), index: tile.ownIndex.orDie() + 1)
                shareDonor = tile
                return
            }
        } else if !config.enableNormalizationOppositeOrientationForNestedContainers, let rect = tile.lastAppliedLayoutVirtualRect {
            orientation = rect.width >= rect.height ? .h : .v
        } else {
            orientation = row.orientation.opposite
        }
        let place = tile.unbindFromParent()
        let nest = TilingContainer(parent: row, adaptiveWeight: place.adaptiveWeight, orientation, .tiles, index: place.index)
        tile.bind(to: nest, adaptiveWeight: WEIGHT_AUTO, index: 0)
        bind(to: nest, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
    }

    /// A window `'longer-side'` put beside the tile it split gives that tile its share back when it closes, while the
    /// two are still in one row. Otherwise the row would spread it over everyone, and a tile you keep opening and
    /// closing a window beside would halve its share each time: 1:1, 2:1, 4:1. Every other window has no donor.
    @MainActor
    func returnShareToDonor() {
        guard let donor = shareDonor, let row = parent as? TilingContainer, donor.parent === row, row.layout == .tiles else { return }
        donor.setWeight(row.orientation, donor.getWeight(row.orientation) + getWeight(row.orientation))
    }

    /// The placement a window that looked like a popup missed at registration, now that `validateStillPopups` has
    /// found it is a window. Once: after this it is an ordinary tile.
    @MainActor
    func placeWhenPromoted() {
        guard placesWhenPromoted else { return }
        placesWhenPromoted = false
        applyNewWindowPlacement(isRemembered: false, isNewTab: false, besideTileId: tileAtRegistration)
    }
}

// The function is private because it's unsafe. It leaves the window in unbound state
@MainActor
private func unbindAndGetBindingDataForNewWindow(_ windowId: UInt32, _ macApp: MacApp, _ workspace: Workspace, window: Window?) async throws -> BindingData {
    unbindAndGetBindingDataForNewWindow(try await macApp.getAxUiElementWindowType(windowId), workspace, window: window)
}

// The function is private because it's unsafe. It leaves the window in unbound state
@MainActor
private func unbindAndGetBindingDataForNewWindow(_ type: AxUiElementWindowType, _ workspace: Workspace, window: Window?) -> BindingData {
    switch type {
        case .popup: BindingData(parent: macosPopupWindowsContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        case .dialog: BindingData(parent: workspace, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        case .window: unbindAndGetBindingDataForNewTilingWindow(workspace, window: window)
    }
}

// The function is private because it's unsafe. It leaves the window in unbound state
@MainActor
private func unbindAndGetBindingDataForNewTilingWindow(_ workspace: Workspace, window: Window?) -> BindingData {
    window?.unbindFromParent() // It's important to unbind to get correct data from below
    let mruWindow = workspace.mostRecentWindowRecursive
    if let mruWindow, let tilingParent = mruWindow.parent as? TilingContainer {
        return BindingData(
            parent: tilingParent,
            adaptiveWeight: WEIGHT_AUTO,
            index: mruWindow.ownIndex.orDie() + 1,
        )
    } else {
        return BindingData(
            parent: workspace.rootTilingContainer,
            adaptiveWeight: WEIGHT_AUTO,
            index: INDEX_BIND_LAST,
        )
    }
}

@MainActor
func tryOnWindowDetected(_ window: Window, onlyStartupRules: Bool = false) async throws {
    guard let parent = window.parent else { return }
    switch parent.cases {
        case .tilingContainer, .workspace, .macosMinimizedWindowsContainer,
             .macosFullscreenWindowsContainer, .macosHiddenAppsWindowsContainer:
            try await onWindowDetected(window, onlyStartupRules: onlyStartupRules)
            // After the rules, so `workspace` is where they put it.
            EventBroadcaster.shared.emit(
                .windowDetected,
                subscribeWindowJson(window).merging(["workspace": window.nodeWorkspace.map { .string($0.name) } ?? .null]) { $1 },
            )
        case .macosPopupWindowsContainer, .scratchpadContainer:
            break // a window registered into the scratchpad was there before, and its rules ran then
    }
}

@MainActor
private func onWindowDetected(_ window: Window, onlyStartupRules: Bool) async throws {
    let rules = config.onWindowDetected.filter { !onlyStartupRules || $0.matcher.duringAeroSporkStartup == true }
    // An AX round trip, so read once for every title rule, and only if one asks.
    var title: String?
    func readTitle() async throws -> String {
        if let title { return title }
        let read = try await window.title
        title = read
        return read
    }
    for callback in rules where try await callback.matches(window, title: readTitle) {
        _ = try await callback.run.runCmdSeq(.defaultEnv.copy(\.windowId, window.windowId), .emptyStdin)
        if !callback.checkFurtherCallbacks {
            return
        }
    }
}

extension WindowDetectedCallback {
    /// How much of a title or an app name a rule's regex reads. Swift's `Regex` backtracks, the match
    /// runs on the main actor, and the text is whatever the app sets: a long enough title against a
    /// pattern like `(a+)+$` would stall the window manager.
    static let matchedTextLimit = 1024

    @MainActor
    func matches(_ window: Window, title: () async throws -> String) async throws -> Bool {
        if let startupMatcher = matcher.duringAeroSporkStartup, startupMatcher != isStartup {
            return false
        }
        if let regex = matcher.windowTitleRegexSubstring, !(try await title()).prefix(Self.matchedTextLimit).contains(regex) {
            return false
        }
        if let appId = matcher.appId, appId != window.app.bundleId {
            return false
        }
        if let regex = matcher.appNameRegexSubstring, !(window.app.name ?? "").prefix(Self.matchedTextLimit).contains(regex) {
            return false
        }
        if let workspace = matcher.workspace, workspace != window.nodeWorkspace?.name {
            return false
        }
        return true
    }
}
