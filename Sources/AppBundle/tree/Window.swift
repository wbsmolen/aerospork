import AppKit
import Common

class Window: TreeNode, Hashable {
    // `nonisolated` dropped: it was redundant. `UInt32` is Sendable and `Window` is not an
    // isolated type, so a `let` of it is already reachable from `hash(into:)` and friends.
    let windowId: UInt32
    let app: any AbstractApp
    var lastFloatingSize: CGSize?
    var isFullscreen: Bool = false
    var noOuterGapsInFullscreen: Bool = false
    var layoutReason: LayoutReason = .standard
    /// The smallest size the app was seen to accept (0 on an axis nothing was learned about). Layout
    /// gives the window at least this, so a tile narrower than the app allows is planned around rather
    /// than overflowed. See `noteRefusedSize`.
    var observedMinSize: CGSize?
    /// A window that looked like a popup when it appeared, and that `new-window-placement` would have placed then:
    /// not from workspace memory, not a new tab, not open at startup. Decided at registration, because `isStartup`
    /// and the tab check mean nothing by the time `validateStillPopups` promotes it. See `placeWhenPromoted`.
    var placesWhenPromoted = false
    /// The tile that was focused when this window appeared. By the time it is promoted, focus may be on another
    /// window, and the window belongs beside the one it was opened from.
    var tileAtRegistration: UInt32?
    /// The tile `'longer-side'` took this window's share from, when it joined that tile's row. See `returnShareToDonor`.
    weak var shareDonor: Window?

    @MainActor
    init(id: UInt32, _ app: any AbstractApp, lastFloatingSize: CGSize?, parent: NonLeafTreeNodeObject, adaptiveWeight: CGFloat, index: Int) {
        self.windowId = id
        self.app = app
        self.lastFloatingSize = lastFloatingSize
        super.init(parent: parent, adaptiveWeight: adaptiveWeight, index: index)
    }

    @MainActor static func get(byId windowId: UInt32) -> Window? {
        // The test branch also searches the global containers, which hang off no workspace, so a
        // minimized or popup test window can be found as `allWindowsMap` finds it in production.
        isUnitTest
            ? (Workspace.all.flatMap(\.allLeafWindowsRecursive)
                + macosMinimizedWindowsContainer.children.filterIsInstance(of: Window.self)
                + macosPopupWindowsContainer.children.filterIsInstance(of: Window.self)
                + scratchpadContainer.children.filterIsInstance(of: Window.self))
            .first(where: { $0.windowId == windowId })
            : MacWindow.allWindowsMap[windowId]
    }

    @MainActor
    func closeAxWindow() { die("Not implemented") }

    /// Set by `unbindForGood`. `bind(to:)` refuses such a window.
    private(set) var isCollected = false

    /// Takes the window out of the tree for good, as a refresh does to a window it collects. A session whose
    /// body outlives `abandonAfter` can still hold the window, and bind it again once its await returns.
    /// Nothing collects a window twice, so the tile it took would then stay, with no window behind it.
    @MainActor
    @discardableResult
    func unbindForGood() -> BindingData {
        isCollected = true
        return unbindFromParent()
    }

    /// The app answered a resize to `asked` with the larger `got`: it will not go that small. Returns
    /// whether anything was learned, i.e. whether the tiles need re-splitting. Comes back down through
    /// `noteCurrentSize`, or by being forgotten when `layoutTiles` sees the row change or `balance-sizes` or
    /// `flatten-workspace-tree` run: a minimum still true is learned again on the next layout. Not on a
    /// timer, because asking for less than a real minimum makes the window flinch, and at those moments
    /// the tiles are moving anyway.
    @MainActor
    func noteRefusedSize(asked: CGSize, got: CGSize) -> Bool {
        let old = observedMinSize ?? .zero
        let new = CGSize(
            width: got.width > asked.width + 1 ? max(old.width, got.width) : old.width,
            height: got.height > asked.height + 1 ? max(old.height, got.height) : old.height,
        )
        if new == old { return false }
        observedMinSize = new
        return true
    }

    /// The window is this size right now, so nothing larger can be its minimum. A drag can take it there.
    @MainActor
    func noteCurrentSize(_ size: CGSize) {
        guard let min = observedMinSize else { return }
        observedMinSize = CGSize(width: Swift.min(min.width, size.width), height: Swift.min(min.height, size.height))
    }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(windowId)
    }

    // Still required on Swift 6.2 -- checked by deleting these three and rebuilding: 4 errors.
    // Not a "drop it in a future version" note until someone re-runs that experiment.
    @MainActor
    func getAxTopLeftCorner() async throws -> CGPoint? { die("Not implemented") }
    @MainActor
    func getAxSize() async throws -> CGSize? { die("Not implemented") }
    @MainActor
    var title: String { get async throws { die("Not implemented") } }
    @MainActor
    var isMacosFullscreen: Bool { get async throws { false } }
    @MainActor
    var isMacosMinimized: Bool { get async throws { false } }
    /// Both native-state flags in one round trip. Overridden by `MacWindow`; the default composes
    /// the two properties so test doubles need not implement it.
    @MainActor
    func macosNativeState() async throws -> (fullscreen: Bool, minimized: Bool) {
        let full = try await isMacosFullscreen
        return (full, full ? false : (try await isMacosMinimized))
    }
    /// Is this window's app hidden (cmd-H)? A member rather than `macAppUnsafe.nsApp.isHidden` at the
    /// call site so `normalizeLayoutReason`'s hidden-app branch is reachable from a test double.
    @MainActor
    var isMacosAppHidden: Bool { macAppUnsafe.nsApp.isHidden }
    /// Drawn fully transparent by WindowServer; see `transparentWindowIds`. A member for the same reason.
    @MainActor
    var isTransparent: Bool { transparentWindowIds.contains(windowId) }
    @MainActor
    var isBackgroundTab: Bool { backgroundTabs[windowId] != nil }
    var isHiddenInCorner: Bool { die("Not implemented") }
    @MainActor
    func nativeFocus() { die("Not implemented") }
    @MainActor
    func getAxRect() async throws -> Rect? { die("Not implemented") }
    @MainActor
    func getCenter() async throws -> CGPoint? { try await getAxRect()?.center }

    /// No-ops here, because a test double has no native state to change.
    func setNativeMinimized(_ value: Bool) {}
    func setNativeFullscreen(_ value: Bool) {}
    /// A test double is an ordinary window. Overridden by `MacWindow`, which asks the app.
    @MainActor
    func getAxUiElementWindowType() async throws -> AxUiElementWindowType { .window }
    func unhideApp() {}

    func setAxTopLeftCorner(_ point: CGPoint) { die("Not implemented") }
    func setAxFrameBlocking(_ topLeft: CGPoint?, _ size: CGSize?) async throws { die("Not implemented") }
    func setAxFrame(_ topLeft: CGPoint?, _ size: CGSize?) { die("Not implemented") }
    func setSizeAsync(_ size: CGSize) { die("Not implemented") }
}

enum LayoutReason: Equatable {
    case standard
    /// Reason for the cur temp layout is macOS native fullscreen, minimize, or hide
    ///
    /// `prevWorkspaceName` is carried because `macosMinimizedWindowsContainer` is global -- it hangs
    /// off `NilTreeNode`, not off a workspace -- so once a window is minimized the tree no longer
    /// records where it came from. Restoring used `focus.workspace`, which teleported a window
    /// minimized on one workspace onto whichever one happened to be focused when it came back.
    /// Nil for a window whose parent had no workspace to begin with (a popup).
    case macos(prevParentKind: NonLeafTreeNodeKind, prevWorkspaceName: String?)
}

extension Window {
    /// "Floating" is not stored state -- it's just "bound directly to the workspace instead of to a
    /// tiling container". That holds for every parent kind we have today, sticky windows included: a
    /// sticky window is a floating window that `followVisibleWorkspaces` rebinds.
    var isFloating: Bool { parent is Workspace }

    /// Follows the workspace its monitor shows. See `followVisibleWorkspaces`.
    @MainActor var isSticky: Bool {
        get { stickyWindowIds.contains(windowId) }
        set { if newValue { stickyWindowIds.insert(windowId) } else { stickyWindowIds.remove(windowId) } }
    }

    /// What `%{window-x}`, `%{window-y}`, `%{window-width}` and `%{window-height}` report, in points and in the
    /// global coordinates of every AeroSpork rect. nil for a window that is not on screen: on a workspace that is not
    /// visible (parked in a corner, which no script wants), minimized, hidden with its app, or put away in the
    /// scratchpad. A tiled window reports its tile from the last layout, with no round trip to the app. Any other
    /// window costs one frame read.
    @MainActor
    func frameForFormat() async throws -> Rect? {
        guard nodeWorkspace?.isVisible == true, !(parent is MacosHiddenAppsWindowsContainer) else { return nil }
        if parent is TilingContainer, !isFullscreen, let rect = lastAppliedLayoutPhysicalRect { return rect }
        return try await getAxRect()
    }

    @discardableResult
    @MainActor
    func bindAsFloatingWindow(to workspace: Workspace) -> BindingData? {
        bind(to: workspace, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
    }

    /// Into a container macOS decides about. If it was tiled, it keeps its place to come back to, unless it's a
    /// background tab, whose place is wherever its group is by the time it's selected.
    @MainActor
    func leaveTilesForMacos(_ container: NonLeafTreeNodeObject, adaptiveWeight: CGFloat) {
        if !isBackgroundTab { (parent as? TilingContainer)?.noteAway(self) }
        bind(to: container, adaptiveWeight: adaptiveWeight, index: INDEX_BIND_LAST)
    }
}
