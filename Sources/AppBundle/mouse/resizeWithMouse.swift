import AppKit
import Common

@MainActor
private var resizeWithMouseTask: Task<(), any Error>? = nil
private let resizeThreshold: CGFloat = 5

func resizedObs(_ obs: AXObserver, ax: AXUIElement, notif: CFString, data: UnsafeMutableRawPointer?) {
    let notif = notif as String
    // Almost all of these are our own frame writes. Only a drag needs to know which window resized.
    let windowId = isLeftMouseButtonDown ? axRefconWindowId(data) : nil
    runDetached("resizeWithMouse") {
        guard let token: RunSessionGuard = .isServerEnabled else { return }
        guard let windowId, let window = Window.get(byId: windowId), try await isManipulatedWithMouse(window) else {
            runRefreshSession(.ax(notif), screenIsDefinitelyUnlocked: false)
            return
        }
        resizeWithMouseTask?.cancel()
        resizeWithMouseTask = Task {
            try checkCancellation()
            try await runSession(.ax(notif), token) {
                try await resizeWithMouse(window)
            }
        }
    }
}

/// A short drag can finish before the app sends its first AX resize notification.
@MainActor
func noteReleasedEdge(_ id: CGWindowID, from start: CGPoint, to end: CGPoint) {
    guard currentlyManipulatedWithMouseWindowId == nil, let window = focus.windowOrNil, window.windowId == id,
          let rect = window.lastAppliedLayoutPhysicalRect else { return }
    let horizontal = abs(end.x - start.x) > resizeThreshold && min(abs(start.x - rect.minX), abs(start.x - rect.maxX)) <= resizeThreshold
    let vertical = abs(end.y - start.y) > resizeThreshold && min(abs(start.y - rect.minY), abs(start.y - rect.maxY)) <= resizeThreshold
    if horizontal || vertical { currentlyManipulatedWithMouseWindowId = id }
}

func shouldResetMouseManipulation(flag: Bool, buttonDown: Bool) -> Bool { flag && !buttonDown }

/// Settle during the first refresh after release. The last drag session has finished by then,
/// and the app can report a newer frame than the last notification delivered with the button down.
@MainActor
func resetManipulatedWithMouseIfPossible() async throws {
    if let id = currentlyManipulatedWithMouseWindowId, let window = Window.get(byId: id),
       window.lastAppliedLayoutPhysicalRect != nil, window.nodeWorkspace?.isVisible == true
    {
        try await resizeWithMouse(window)
    }
    _ = finishMouseManipulation()
}

@MainActor
func finishMouseManipulation() -> Bool {
    guard let id = currentlyManipulatedWithMouseWindowId else { return false }
    if let window = Window.get(byId: id), window.lastAppliedLayoutPhysicalRect != nil, let workspace = window.nodeWorkspace {
        for node in window.parentsWithSelf where node.weightBeforeResizeWithMouse != nil {
            guard let split = node.parent as? TilingContainer, split.layout == .tiles else { continue }
            let (sizes, minimums) = split.splitForResize(in: workspace)
            let axis = split.orientation
            if let (blocked, _) = zip(split.children, minimums).first(where: { $0.weightBeforeResizeWithMouse != nil && $1 - $0.getWeight(axis) > resizeThreshold }) {
                if split.children.count == 2, let column = blocked as? TilingContainer,
                   column.stackIfItFits(across: axis, in: workspace) { continue }
                if split.children.count > 2, let index = node.ownIndex, let before = node.weightBeforeResizeWithMouse,
                   node.getWeight(axis) - before > resizeThreshold
                {
                    let siblings = split.children[..<index].contains(blocked) ? split.children[..<index] : split.children[(index + 1)...]
                    let requested = siblings.reduce(0) { $0 + $1.getWeight(axis) }
                    let gaps = ResolvedGaps(gaps: config.gaps, monitor: workspace.workspaceMonitor).inner
                    if requested + resizeThreshold < minimums[siblings.indices].reduce(0, +),
                       split.stackSiblings(siblings, within: requested - gaps.get(axis).toDouble() / 2, gaps: gaps, in: workspace) { continue }
                }
            }

            // An impossible size must not reappear when a neighbour closes.
            for (child, size) in zip(split.children, sizes) {
                child.setWeight(axis, size)
            }
        }
    }
    currentlyManipulatedWithMouseWindowId = nil
    for workspace in Workspace.all {
        workspace.resetResizeWeightBeforeResizeRecursive()
    }
    return true
}

extension TilingContainer {
    /// Replace just the obstructing row. A tile this app already fits in is evidence for its
    /// siblings, whose minimums are unknown until they refuse a resize.
    @MainActor
    fileprivate func stackIfItFits(across axis: Orientation, in workspace: Workspace) -> Bool {
        let requested = getWeight(axis)
        guard let before = weightBeforeResizeWithMouse, before - requested > resizeThreshold,
              layout == .tiles, orientation != axis, awayWindows.isEmpty,
              let rect = lastAppliedLayoutPhysicalRect,
              let row = children.filterIsInstance(of: TilingContainer.self).singleOrNil(),
              row.layout == .tiles, row.orientation == axis, row.awayWindows.isEmpty,
              row.children.count > 1, row.children.allSatisfy({ $0 is Window }) else { return false }
        let windows = allLeafWindowsRecursive
        guard let first = windows.first else { return false }
        let gaps = ResolvedGaps(gaps: config.gaps, monitor: workspace.workspaceMonitor).inner
        let across = requested - gaps.get(axis).toDouble() / 2
        let along = rect.getDimension(orientation) / CGFloat(windows.count) - gaps.get(orientation).toDouble()
        let tile = axis == .h ? CGSize(width: across, height: along) : CGSize(width: along, height: across)
        func fits(_ size: CGSize) -> Bool { size.width <= tile.width && size.height <= tile.height }
        guard windows.allSatisfy({ $0.app === first.app && !$0.isFullscreen && fits($0.observedMinSize ?? .zero) }),
              windows.contains(where: { $0.lastAppliedLayoutPhysicalRect.map { fits($0.size) } == true }) else { return false }

        let recent = workspace.mostRecentWindowRecursive
        let recentInColumn = mostRecentWindowRecursive
        let index = row.unbindFromParent().index
        for (offset, child) in row.children.enumerated() {
            child.bind(to: self, adaptiveWeight: 1, index: index + offset)
        }
        for window in windows { window.setWeight(orientation, 1) }
        recentInColumn?.markAsMostRecentChild()
        recent?.markAsMostRecentChild()
        return true
    }
}

@MainActor
func resizeWithMouse(_ window: Window) async throws {
    resetClosedWindowsCache()
    guard let parent = window.parent else { return }
    switch parent.cases {
        case .workspace, .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer,
             .macosPopupWindowsContainer, .macosHiddenAppsWindowsContainer, .scratchpadContainer:
            return // Nothing to do for floating, or unconventional windows
        case .tilingContainer:
            guard let rect = try await window.getAxRect(), let lastAppliedLayoutRect = window.lastAppliedLayoutPhysicalRect else { return }
            try checkCancellation()
            // A title-bar drag can start near a corner. A translation alone moves no divider.
            guard rect.size != lastAppliedLayoutRect.size || rect.topLeftCorner == lastAppliedLayoutRect.topLeftCorner else { return }
            window.noteCurrentSize(rect.size)
            let (lParent, lOwnIndex) = window.closestParent(hasChildrenInDirection: .left, withLayout: .tiles) ?? (nil, nil)
            let (dParent, dOwnIndex) = window.closestParent(hasChildrenInDirection: .down, withLayout: .tiles) ?? (nil, nil)
            let (uParent, uOwnIndex) = window.closestParent(hasChildrenInDirection: .up, withLayout: .tiles) ?? (nil, nil)
            let (rParent, rOwnIndex) = window.closestParent(hasChildrenInDirection: .right, withLayout: .tiles) ?? (nil, nil)
            let table: [(CGFloat, TilingContainer?, Int?, Int?)] = [
                (lastAppliedLayoutRect.minX - rect.minX, lParent, 0,                        lOwnIndex),               // Horizontal, to the left of the window
                (rect.maxY - lastAppliedLayoutRect.maxY, dParent, dOwnIndex.map { $0 + 1 }, dParent?.children.count), // Vertical, to the down of the window
                (lastAppliedLayoutRect.minY - rect.minY, uParent, 0,                        uOwnIndex),               // Vertical, to the up of the window
                (rect.maxX - lastAppliedLayoutRect.maxX, rParent, rOwnIndex.map { $0 + 1 }, rParent?.children.count), // Horizontal, to the right of the window
            ]
            for (diff, parent, startIndex, pastTheEndIndex) in table {
                if let parent, let startIndex, let pastTheEndIndex, pastTheEndIndex > startIndex {
                    let siblings = parent.children[startIndex ..< pastTheEndIndex]
                    // Once an edge moved, follow it all the way back to its starting position.
                    guard abs(diff) > resizeThreshold || siblings.contains(where: { $0.weightBeforeResizeWithMouse != nil }) else { continue }
                    let siblingDiff = diff.div(pastTheEndIndex - startIndex).orDie()
                    let orientation = parent.orientation

                    window.parentsWithSelf.lazy
                        .prefix(while: { $0 != parent })
                        .filter {
                            let parent = $0.parent as? TilingContainer
                            return parent?.orientation == orientation && parent?.layout == .tiles
                        }
                        .forEach { $0.setWeight(orientation, $0.getWeightBeforeResize(orientation) + diff) }
                    for sibling in siblings {
                        sibling.setWeight(orientation, sibling.getWeightBeforeResize(orientation) - siblingDiff)
                    }
                }
            }
            currentlyManipulatedWithMouseWindowId = window.windowId
    }
}

extension TreeNode {
    @MainActor
    fileprivate func getWeightBeforeResize(_ orientation: Orientation) -> CGFloat {
        let currentWeight = getWeight(orientation) // Check assertions
        return weightBeforeResizeWithMouse
            ?? (lastAppliedLayoutVirtualRect?.getDimension(orientation) ?? currentWeight)
            .apply { weightBeforeResizeWithMouse = $0 }
    }

    fileprivate func resetResizeWeightBeforeResizeRecursive() {
        weightBeforeResizeWithMouse = nil
        for child in children {
            child.resetResizeWeightBeforeResizeRecursive()
        }
    }
}
