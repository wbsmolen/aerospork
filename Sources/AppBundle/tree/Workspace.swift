import AppKit
import Common

@MainActor private var workspaceNameToWorkspace: [String: Workspace] = [:]

@MainActor private var screenPointToPrevVisibleWorkspace: [CGPoint: String] = [:]
@MainActor private var screenPointToVisibleWorkspace: [CGPoint: Workspace] = [:]
@MainActor private var visibleWorkspaceToScreenPoint: [Workspace: CGPoint] = [:]

// The returned workspace must be invisible and it must belong to the requested monitor
@MainActor func getStubWorkspace(for monitor: Monitor) -> Workspace {
    getStubWorkspace(forPoint: monitor.rect.topLeftCorner)
}

@MainActor
private func getStubWorkspace(forPoint point: CGPoint) -> Workspace {
    if let prev = screenPointToPrevVisibleWorkspace[point].map({ Workspace.get(byName: $0) }),
       !prev.isVisible && prev.workspaceMonitor.rect.topLeftCorner == point && prev.forceAssignedMonitor == nil
    {
        return prev
    }
    // Not one kept for a panel that is away: another panel at that point would take it by position.
    let keptForAbsentPanels = Set(lastVisibleWorkspaceByUuid.values)
    if let candidate = Workspace.all
        .first(where: { !$0.isVisible && $0.workspaceMonitor.rect.topLeftCorner == point && !keptForAbsentPanels.contains($0.name) })
    {
        return candidate
    }
    // Prefer a workspace the user actually BOUND. Otherwise an idle monitor shows a name no
    // keybinding can reach: the fallback below counts up from 1 and skips every preserved name, so
    // a config binding 1-9 gets "10", 11, ... -- workspaces the user cannot switch to, on the
    // monitor they are looking at. Ordered by the same logical sort as `Workspace.all`, so "2"
    // comes before "10" and before "A".
    //
    // Stop at the first match rather than materializing every binding in the keymap.
    let names = config.preservedWorkspaceNames.sorted { $0.toLogicalSegments() < $1.toLogicalSegments() }
    // At cold start the pinned workspaces may not exist yet. Prefer this panel's bindings
    // before an unassigned one, without materializing the rest of the keymap.
    for name in names where config.workspaceToMonitorForceAssignment[name] != nil && !keptForAbsentPanels.contains(name) {
        let ws = Workspace.get(byName: name)
        if !ws.isVisible, ws.isEffectivelyEmpty, ws.forceAssignedMonitor?.rect.topLeftCorner == point { return ws }
    }
    let isSuitable = { (ws: Workspace) in
        ws.isEffectivelyEmpty && !ws.isVisible && ws.forceAssignedMonitor == nil && !keptForAbsentPanels.contains(ws.name)
    }
    if let bound = names
        .lazy
        .map({ Workspace.get(byName: $0) })
        .first(where: isSuitable)
    {
        return bound
    }
    // Every bound name is taken (or the config binds none). Fall back to inventing one, skipping
    // preserved names so a stub never hijacks a name the user has bound to something else.
    let preservedNames = config.preservedWorkspaceNames.toSet()
    return (1 ... Int.max).lazy
        .map { Workspace.get(byName: String($0)) }
        .first { isSuitable($0) && !preservedNames.contains($0.name) }
        .orDie("Can't create empty workspace")
}

class Workspace: TreeNode, NonLeafTreeNodeObject, Hashable, Comparable {
    let name: String
    private nonisolated let nameLogicalSegments: StringLogicalSegments
    /// `assignedMonitorPoint` must be interpreted only when the workspace is invisible
    fileprivate var assignedMonitorPoint: CGPoint? = nil

    @MainActor
    private init(_ name: String) {
        self.name = name
        self.nameLogicalSegments = name.toLogicalSegments()
        super.init(parent: NilTreeNode.instance, adaptiveWeight: 0, index: 0)
    }

    /// One per monitor, unsorted. Cheaper than filtering `all`, which sorts every workspace.
    @MainActor static var visible: Dictionary<Workspace, CGPoint>.Keys { visibleWorkspaceToScreenPoint.keys }

    @MainActor static var all: [Workspace] {
        workspaceNameToWorkspace.values.sorted()
    }

    /// The workspace with this name if it is still live. Never creates one.
    ///
    /// `get(byName:)` mints on a miss, and a minted workspace has no `assignedMonitorPoint`, so
    /// `workspaceMonitor` answers `mainMonitor` however far from the main display the original was.
    /// Anything restoring a node to a *remembered* workspace has to be able to tell "still there"
    /// from "collected", or it parks the node on the wrong display -- the same half-restore that
    /// `WorkspaceMemory` documents at length.
    @MainActor static func existing(byName name: String) -> Workspace? { workspaceNameToWorkspace[name] }

    @MainActor static func get(byName name: String) -> Workspace {
        if let existing = workspaceNameToWorkspace[name] {
            return existing
        } else {
            let workspace = Workspace(name)
            workspaceNameToWorkspace[name] = workspace
            return workspace
        }
    }

    nonisolated static func < (lhs: Workspace, rhs: Workspace) -> Bool {
        lhs.nameLogicalSegments < rhs.nameLogicalSegments
    }

    override func getWeight(_ targetOrientation: Orientation) -> CGFloat {
        workspaceMonitor.visibleRectPaddedByOuterGaps.getDimension(targetOrientation)
    }

    override func setWeight(_ targetOrientation: Orientation, _ newValue: CGFloat) {
        die("It's not possible to change weight of Workspace")
    }

    @MainActor
    var description: String {
        let description = [
            ("name", name),
            ("isVisible", String(isVisible)),
            ("isEffectivelyEmpty", String(isEffectivelyEmpty)),
            ("doKeepAlive", String(config.persistentWorkspaces.contains(name))),
        ].map { "\($0.0): '\(String(describing: $0.1))'" }.joined(separator: ", ")
        return "Workspace(\(description))"
    }

    @MainActor
    static func garbageCollectUnusedWorkspaces() {
        // Declared workspaces -- `workspaces`, `persistent-workspaces`, force-assigned names -- always
        // exist, empty or not, visible or not. The user listed them, so `list-workspaces --all`, the
        // menu bar and `workspace next/prev` have to show them: that is upstream's
        // `persistent-workspaces` rule, and a migrated config listing nine workspaces used to watch
        // the empty ones vanish (#40). Created here rather than at startup or on reload because this
        // runs at both and on every refresh, so a name removed from the config simply stops being
        // exempt.
        //
        // Every OTHER empty invisible workspace is released: it is pure identity, and switching to it
        // recreates it indistinguishably. This used to force-materialize every name any keybinding
        // mentions, and with an i3-style keymap (alt-1..9, alt-a..z) that is ~35 objects that exist
        // only because a shortcut says the name, every one walked on every refresh for layout,
        // normalization and tray text. `preservedWorkspaceNames` still matters -- `getStubWorkspace`
        // must not hijack a bound name -- but that needs only the NAME SET.
        let persistent = config.persistentWorkspaces
        for name in persistent { _ = get(byName: name) }
        // Once, before the filter: `focus` creates the focused workspace when it is missing, and inside the
        // filter that write went into the dictionary being replaced, so the workspace was created and lost.
        let focusedName = focus.workspace.name
        workspaceNameToWorkspace = workspaceNameToWorkspace.filter { (_, workspace: Workspace) in
            persistent.contains(workspace.name) ||
                !workspace.isEffectivelyEmpty ||
                workspace.isVisible ||
                workspace.name == focusedName
        }
    }

    /// Identity, same as the inherited ``TreeNode/==``.
    ///
    /// It used to be `===` *guarded* by `check((lhs === rhs) == (lhs.name == rhs.name))` -- a fatal
    /// assertion that `get(byName:)` interning is never broken. `garbageCollectUnusedWorkspaces`
    /// breaks it on purpose: it drops empty invisible workspaces from the registry, so anything
    /// still holding one -- a local in an `async` function that released the main actor across an
    /// `await`, which `layoutWorkspaces` does per workspace -- then meets the freshly created
    /// namesake. Comparing the two took the whole window manager down.
    ///
    /// Not switched to name equality, tempting as that is: this overload is only picked at call
    /// sites where BOTH sides are statically `Workspace`. Generic contexts (`Dictionary`, `Set`,
    /// `assertEquals`) go through the `Equatable` witness, which `TreeNode` already provides and a
    /// subclass cannot replace -- so name equality here would mean `a == b` answering differently
    /// depending on the static type of the expression. Identity is the answer that agrees with
    /// every other path.
    nonisolated static func == (lhs: Workspace, rhs: Workspace) -> Bool { lhs === rhs }

    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(name) }
}

extension Workspace {
    @MainActor
    var isVisible: Bool { visibleWorkspaceToScreenPoint.keys.contains(self) }
    /// Where the workspace is shown, raw: no monitor approximation, and never creates anything, unlike
    /// `Monitor.activeWorkspace`. For `debug-windows --tree`, which must report a stale point as stale.
    @MainActor
    var visibleScreenPoint: CGPoint? { visibleWorkspaceToScreenPoint[self] }
    @MainActor
    var workspaceMonitor: Monitor {
        forceAssignedMonitor
            ?? visibleWorkspaceToScreenPoint[self]?.monitorApproximation
            ?? assignedMonitorPoint?.monitorApproximation
            ?? mainMonitor
    }

    // MARK: - Container Access

    @MainActor var rootTilingContainer: TilingContainer {
        let containers = children.filterIsInstance(of: TilingContainer.self)
        switch containers.count {
            case 0:
                let orientation: Orientation = switch config.defaultRootContainerOrientation {
                    case .horizontal: .h
                    case .vertical: .v
                    case .auto: workspaceMonitor.then { $0.width >= $0.height } ? .h : .v
                }
                return TilingContainer(parent: self, adaptiveWeight: 1, orientation, config.defaultRootContainerLayout, index: INDEX_BIND_LAST)
            case 1:
                return containers.singleOrNil().orDie()
            default:
                die("Workspace must contain zero or one tiling container as its child")
        }
    }

    var floatingWindows: [Window] {
        children.filterIsInstance(of: Window.self)
    }

    @MainActor var macOsNativeFullscreenWindowsContainer: MacosFullscreenWindowsContainer {
        let containers = children.filterIsInstance(of: MacosFullscreenWindowsContainer.self)
        return switch containers.count {
            case 0: MacosFullscreenWindowsContainer(parent: self)
            case 1: containers.singleOrNil().orDie()
            default: dieT("Workspace must contain zero or one MacosFullscreenWindowsContainer")
        }
    }

    @MainActor var macOsNativeHiddenAppsWindowsContainer: MacosHiddenAppsWindowsContainer {
        let containers = children.filterIsInstance(of: MacosHiddenAppsWindowsContainer.self)
        return switch containers.count {
            case 0: MacosHiddenAppsWindowsContainer(parent: self)
            case 1: containers.singleOrNil().orDie()
            default: dieT("Workspace must contain zero or one MacosHiddenAppsWindowsContainer")
        }
    }

    /// Pins an *invisible* workspace to a monitor.
    ///
    /// `assignedMonitorPoint` is otherwise only written when a workspace becomes visible or is
    /// force-assigned, so a workspace materialized by name -- as `WorkspaceMemory` does when
    /// restoring after a restart -- had no monitor at all and `workspaceMonitor` answered
    /// `mainMonitor` for it.
    @MainActor func assignMonitor(_ monitor: Monitor) {
        assignedMonitorPoint = monitor.rect.topLeftCorner
    }

    /// Whether the workspace was shown on a monitor, or put on one, since it was created. One that was
    /// not is on whichever monitor is the main one.
    @MainActor var hasOwnMonitor: Bool { assignedMonitorPoint != nil }

    @MainActor var forceAssignedMonitor: Monitor? {
        guard let monitorDescriptions = config.workspaceToMonitorForceAssignment[name] else {
            return nil
        }
        let sortedMonitors = sortedMonitors
        // No logging here. This is the first thing `workspaceMonitor` checks, and that runs from
        // layout, focus, tray updates and hideInCorner -- i.e. many times per refresh.
        return monitorDescriptions.lazy
            .compactMap { $0.resolveMonitor(sortedMonitors: sortedMonitors) }
            .first
    }
}

extension Monitor {
    @MainActor
    var activeWorkspace: Workspace {
        let point = rect.topLeftCorner
        if let existing = screenPointToVisibleWorkspace[point] {
            return existing
        }
        // Monitor configuration changed (frame.origin moved), so rebuild the mapping -- ONCE.
        // This used to `return self.activeWorkspace`, which is unbounded recursion, not a retry:
        // `rearrangeWorkspacesOnMonitors` only ever populates points belonging to the CURRENT
        // `monitors`, so any `Monitor` value whose rect is no longer among them (a stale one held
        // across an `await`, or one rejected below) recursed until the stack ran out.
        rearrangeWorkspacesOnMonitors()
        return screenPointToVisibleWorkspace[point] ?? getStubWorkspace(forPoint: point)
    }

    @MainActor
    func setActiveWorkspace(_ workspace: Workspace) -> Bool {
        rect.topLeftCorner.setActiveWorkspace(workspace)
    }
}

@MainActor
func gcMonitors() {
    if screenPointToVisibleWorkspace.count != monitors.count {
        rearrangeWorkspacesOnMonitors()
    }
}

extension CGPoint {
    @MainActor
    fileprivate func setActiveWorkspace(_ workspace: Workspace) -> Bool {
        if !isValidAssignment(workspace: workspace, screen: self) {
            return false
        }
        // Already shown here, as on every focus change inside a workspace. Going on would record the
        // workspace as this monitor's previous one, and the monitor would forget what it showed before.
        if screenPointToVisibleWorkspace[self] == workspace {
            workspace.assignedMonitorPoint = self
            return true
        }
        let prevMonitorPoint = visibleWorkspaceToScreenPoint[workspace]
        if let prevMonitorPoint {
            visibleWorkspaceToScreenPoint.removeValue(forKey: workspace)
            screenPointToPrevVisibleWorkspace[prevMonitorPoint] =
                screenPointToVisibleWorkspace.removeValue(forKey: prevMonitorPoint)?.name
        }
        if let prevWorkspace = screenPointToVisibleWorkspace[self] {
            screenPointToPrevVisibleWorkspace[self] =
                screenPointToVisibleWorkspace.removeValue(forKey: self)?.name
            visibleWorkspaceToScreenPoint.removeValue(forKey: prevWorkspace)
        }
        visibleWorkspaceToScreenPoint[workspace] = self
        screenPointToVisibleWorkspace[self] = workspace
        workspace.assignedMonitorPoint = self
        // A monitor left showing nothing makes `gcMonitors` rearrange every monitor, which can shuffle
        // workspaces that had nothing to do with this.
        if let prevMonitorPoint, prevMonitorPoint != self, monitors.contains(where: { $0.rect.topLeftCorner == prevMonitorPoint }) {
            _ = prevMonitorPoint.setActiveWorkspace(getStubWorkspace(forPoint: prevMonitorPoint))
        }
        return true
    }
}

/// The stable id of the panel at each screen point, as of the last rearrange. See `matchMonitors`.
@MainActor private var screenPointToMonitorUuid: [CGPoint: String] = [:]
/// What each panel that left showed, by UUID, so it gets that workspace back when it returns at any origin.
/// Keyed by UUID, never by point: a different panel can sit at the old point by then.
@MainActor private var lastVisibleWorkspaceByUuid: [String: String] = [:]

/// Forgets which workspace each screen point showed before and which panel was at it, so a test's stub
/// workspace is never a name an earlier test left behind. Production never calls it.
@MainActor func resetWorkspaceScreensForTests() {
    screenPointToPrevVisibleWorkspace = [:]
    screenPointToMonitorUuid = [:]
    lastVisibleWorkspaceByUuid = [:]
}

/// Which old screen each new screen continues: the same panel by UUID, then the same position, then the
/// nearest. Position alone sends every workspace to the wrong panel when two monitors trade places, and
/// taking the nearest screen in monitor order lets one monitor steal another's exact match.
func matchMonitors(
    new: [(point: CGPoint, uuid: String?)],
    oldPoints: Set<CGPoint>,
    oldUuids: [CGPoint: String],
) -> [CGPoint: CGPoint] {
    var old = oldPoints
    var result: [CGPoint: CGPoint] = [:]
    func match(_ strategy: (CGPoint, String?) -> CGPoint?) {
        for (point, uuid) in new where result[point] == nil {
            if let found = strategy(point, uuid) {
                result[point] = found
                old.remove(found)
            }
        }
    }
    match { _, uuid in uuid.flatMap { uuid in old.first { oldUuids[$0] == uuid } } }
    match { point, _ in old.contains(point) ? point : nil }
    match { point, _ in old.min { ($0 - point).vectorLength < ($1 - point).vectorLength } }
    return result
}

@MainActor
func rearrangeWorkspacesOnMonitors() {
    let monitors = monitors
    // No screens is transient (displays asleep, a DisplayLink dock mid-reconnect). Rearranging onto
    // nothing would make every workspace invisible and erase the UUID map, so the reconnect could
    // only match by position. Here, not in a caller: `gcMonitors`, the monitor-change observer and
    // `Monitor.activeWorkspace` all come through this function.
    guard !monitors.isEmpty else { return }
    let newScreens = monitors.map(\.rect.topLeftCorner)
    let newUuids = monitors.map { $0.fingerprint?.displayUUID }
    let newScreenToOldScreenMapping = matchMonitors(
        new: Array(zip(newScreens, newUuids)).map { (point: $0, uuid: $1) },
        oldPoints: screenPointToVisibleWorkspace.keys.toSet(),
        oldUuids: screenPointToMonitorUuid,
    )
    let oldScreenToNewScreen = Dictionary(newScreenToOldScreenMapping.map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    for (oldScreen, workspace) in screenPointToVisibleWorkspace where oldScreenToNewScreen[oldScreen] == nil {
        if let uuid = screenPointToMonitorUuid[oldScreen] { lastVisibleWorkspaceByUuid[uuid] = workspace.name }
    }
    screenPointToMonitorUuid = Dictionary(zip(newScreens, newUuids).compactMap { point, uuid in uuid.map { (point, $0) } }, uniquingKeysWith: { first, _ in first })
    // Hidden workspaces follow their panel too; the visible ones get it from `setActiveWorkspace` below.
    for workspace in Workspace.all {
        if let moved = workspace.assignedMonitorPoint.flatMap({ oldScreenToNewScreen[$0] }) { workspace.assignedMonitorPoint = moved }
    }

    let oldScreenPointToVisibleWorkspace = screenPointToVisibleWorkspace
    screenPointToVisibleWorkspace = [:]
    visibleWorkspaceToScreenPoint = [:]

    for (newScreen, uuid) in zip(newScreens, newUuids) {
        if let existingVisibleWorkspace = newScreenToOldScreenMapping[newScreen].flatMap({ oldScreenPointToVisibleWorkspace[$0] }),
           newScreen.setActiveWorkspace(existingVisibleWorkspace)
        {
            continue
        }
        // A panel back from away, wherever it now sits, unless its workspace went on screen elsewhere meanwhile.
        if let name = uuid.flatMap({ lastVisibleWorkspaceByUuid.removeValue(forKey: $0) }),
           let kept = Workspace.all.first(where: { $0.name == name }),
           !kept.isVisible, newScreen.setActiveWorkspace(kept)
        {
            continue
        }
        let stubWorkspace = getStubWorkspace(forPoint: newScreen)
        if !newScreen.setActiveWorkspace(stubWorkspace) {
            // Was a `check`, i.e. fatal. It fires when the chosen stub turns out to be
            // force-assigned to a different monitor, which `getStubWorkspace` filters for -- but
            // against `monitors` as they are read *inside* it, and a DisplayLink dock reconfigures
            // in several stages, so the two reads need not agree. The screen is left without a
            // visible workspace; `Monitor.activeWorkspace` now answers with a stub rather than
            // recursing, so this degrades to "that monitor shows a stub" instead of a crash.
            debugLog("rearrangeWorkspacesOnMonitors: stub \(stubWorkspace.name) rejected for monitor \(newScreen)")
        }
    }
}

@MainActor
func autoMoveWorkspacesToAssignedMonitors() {
    for workspace in Workspace.all {
        // Resolved once. `forceAssignedMonitor` rebuilds and sorts the entire monitor list on every
        // read; this loop used to read it twice per workspace, plus a third time inside
        // `workspaceMonitor`.
        guard let assignedMonitor = workspace.forceAssignedMonitor else { continue }
        let assignedPoint = assignedMonitor.rect.topLeftCorner

        // Where the workspace actually IS. Deliberately not `workspaceMonitor`, which answers
        // `forceAssignedMonitor` FIRST -- so the old "already on its assigned monitor?" test
        // compared the assignment against itself. It was therefore true for every workspace whose
        // assignment resolves, and false-then-`continue` for every one whose assignment does not:
        // every path bailed, and `auto-move-workspaces-on-monitor-connect` moved nothing, ever.
        // Pinned by MonitorIdentityTest.testAutoMoveActuallyMovesAWorkspaceToItsAssignedMonitor.
        let currentPoint = visibleWorkspaceToScreenPoint[workspace] ?? workspace.assignedMonitorPoint
        if currentPoint == assignedPoint { continue }

        guard workspace.isVisible else {
            workspace.assignedMonitorPoint = assignedPoint
            continue
        }
        // On screen: hand the assigned monitor to this workspace, and give whatever was there to the
        // monitor this workspace is vacating -- otherwise that monitor is left showing nothing.
        // `displaced` is read BEFORE the first swap, which is what clears that entry.
        let displaced = screenPointToVisibleWorkspace[assignedPoint]
        _ = assignedPoint.setActiveWorkspace(workspace)
        if let displaced, let currentPoint {
            _ = currentPoint.setActiveWorkspace(displaced)
        }
    }
}

@MainActor
private func isValidAssignment(workspace: Workspace, screen: CGPoint) -> Bool {
    if let forceAssigned = workspace.forceAssignedMonitor, forceAssigned.rect.topLeftCorner != screen {
        return false
    } else {
        return true
    }
}

/// Cold start, before focus has materialized any workspace.
@MainActor func resetWorkspaceToScreenStateForTests() {
    workspaceNameToWorkspace = [:]
    screenPointToVisibleWorkspace = [:]
    visibleWorkspaceToScreenPoint = [:]
    resetWorkspaceScreensForTests()
}
