import AppKit
import Common

extension Workspace {
    @MainActor
    func layoutWorkspace() async throws {
        if isEffectivelyEmpty { return }
        let context = LayoutContext(self)
        let rect = context.monitor.visibleRectPaddedByOuterGaps
        // Use the whole rect. This was `rect.height - 1` from the initial import -- a 1px dead row at
        // the bottom of every workspace, meant to stop a frame exactly filling the monitor, which
        // upstream believed macOS sometimes refused ("monitors aligned vertically and the monitor
        // below has smaller width ... ¯\_(ツ)_/¯"). There is nothing to defend against. Measured on
        // macOS 26 across exactly that geometry (1512x982 built-in stacked below a 3840x2160, plus a
        // 5120x1440 main and a second 3840x2160): NSWindow.constrainFrameRect(_:to:) -- the clamp
        // AppKit applies inside setFrame:display: -- grants a frame that exactly fills visibleFrame
        // on every monitor, and full width survives with and without the row. Reading the live
        // windows back showed each one landing byte-exactly where layout asked, Electron (Discord)
        // and Chromium (Edge) included, so it is not app-specific either. The belief that the
        // 3840x2160 panels "refuse the top 30pt" was a measurement artifact: NSScreen.visibleFrame
        // only reports the menu-bar inset once NSApp exists, so a probe that skipped that read
        // visibleFrame == frame and mistook the menu bar for a clamp.
        try await layoutRecursive(rect.topLeftCorner, width: rect.width, height: rect.height, virtual: rect, context)
    }
}

// Round half points toward increasing coordinates, even on left/upper displays and after tiny weight rescaling errors.
private func tileEdge(_ value: CGFloat) -> CGFloat {
    (value + 1e-9).rounded()
}

extension TreeNode {
    @MainActor
    fileprivate func layoutRecursive(_ point: CGPoint, width: CGFloat, height: CGFloat, virtual: Rect, _ context: LayoutContext) async throws {
        let physicalRect = Rect(topLeftX: point.x, topLeftY: point.y, width: width, height: height)
        switch nodeCases {
            case .workspace(let workspace):
                lastAppliedLayoutPhysicalRect = physicalRect
                lastAppliedLayoutVirtualRect = virtual
                try await workspace.rootTilingContainer.layoutRecursive(point, width: width, height: height, virtual: virtual, context)
                for window in workspace.children.filterIsInstance(of: Window.self) {
                    window.lastAppliedLayoutPhysicalRect = nil
                    window.lastAppliedLayoutVirtualRect = nil
                    try await window.layoutFloatingWindow(context)
                }
            case .window(let window):
                if window.windowId != currentlyManipulatedWithMouseWindowId {
                    lastAppliedLayoutVirtualRect = virtual
                    // Fullscreen is window state, not focus state. It used to be applied only while
                    // the window was the workspace's mostRecentWindowRecursive, and cleared
                    // otherwise -- so focusing any other window silently un-fullscreened it. Only
                    // FullscreenCommand may flip the flag now.
                    if window.isFullscreen {
                        lastAppliedLayoutPhysicalRect = nil
                        window.layoutFullscreen(context)
                    } else {
                        // AX rounds origins and sizes separately. Round the shared edges first so three
                        // equal shares of 1286 points occupy 429 + 428 + 429, while weights stay precise.
                        let origin = CGPoint(x: tileEdge(point.x), y: tileEdge(point.y))
                        let tile = CGSize(width: max(1, tileEdge(physicalRect.maxX) - origin.x),
                                          height: max(1, tileEdge(physicalRect.maxY) - origin.y))
                        lastAppliedLayoutPhysicalRect = Rect(topLeftX: origin.x, topLeftY: origin.y, width: tile.width, height: tile.height)
                        let size = window.observedMinSize.map { CGSize(width: max(tile.width, $0.width), height: max(tile.height, $0.height)) } ?? tile
                        window.setAxFrame(size == tile ? origin : keptInside(context.monitor.visibleRect, origin, size), size)
                    }
                }
            case .tilingContainer(let container):
                lastAppliedLayoutPhysicalRect = physicalRect
                lastAppliedLayoutVirtualRect = virtual
                switch container.layout {
                    case .tiles:
                        try await container.layoutTiles(point, width: width, height: height, virtual: virtual, context)
                    case .accordion:
                        try await container.layoutAccordion(point, width: width, height: height, virtual: virtual, context)
                }
            case .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer,
                 .macosPopupWindowsContainer, .macosHiddenAppsWindowsContainer, .scratchpadContainer:
                return // Nothing to do for weirdos, and `parkScratchpadWindows` parks the scratchpad
        }
    }
}

private struct LayoutContext {
    let workspace: Workspace
    /// Resolved once per pass: each `workspaceMonitor` walks `NSScreen.screens`, and a pass asked it per window.
    /// A local hoist, not the reverted global monitor cache (dev-docs/performance.md). A monitor change in the
    /// middle of a pass finishes on the old geometry; the monitor-change debounce lays out again anyway.
    let monitor: Monitor
    let resolvedGaps: ResolvedGaps

    @MainActor
    init(_ workspace: Workspace) {
        self.workspace = workspace
        self.monitor = workspace.workspaceMonitor
        self.resolvedGaps = ResolvedGaps(gaps: config.gaps, monitor: monitor)
    }
}

extension Window {
    @MainActor
    fileprivate func layoutFloatingWindow(_ context: LayoutContext) async throws {
        let workspace = context.workspace
        let rect = try await getAxRect()
        let currentMonitor = rect?.center.monitorApproximation // Probably not idempotent
        if let currentMonitor, let windowTopLeftCorner = rect?.topLeftCorner, workspace != currentMonitor.activeWorkspace {
            let xProportion = (windowTopLeftCorner.x - currentMonitor.visibleRect.topLeftX) / currentMonitor.visibleRect.width
            let yProportion = (windowTopLeftCorner.y - currentMonitor.visibleRect.topLeftY) / currentMonitor.visibleRect.height

            let moveTo = context.monitor
            setAxTopLeftCorner(CGPoint(
                x: moveTo.visibleRect.topLeftX + xProportion * moveTo.visibleRect.width,
                y: moveTo.visibleRect.topLeftY + yProportion * moveTo.visibleRect.height,
            ))
        }
        if isFullscreen {
            // Don't clear the flag here. It used to be cleared right after applying the frame, which
            // made a floating fullscreen window un-fullscreen itself on the very next refresh.
            layoutFullscreen(context)
        }
    }

    @MainActor
    fileprivate func layoutFullscreen(_ context: LayoutContext) {
        let monitorRect = noOuterGapsInFullscreen
            ? context.monitor.visibleRect
            : context.monitor.visibleRectPaddedByOuterGaps
        setAxFrame(monitorRect.topLeftCorner, CGSize(width: monitorRect.width, height: monitorRect.height))
    }
}

/// `point`, moved just enough that a window of `size` there stays on the monitor. Only for a window
/// bigger than its tile: grown from its top-left it would hang off the edge -- onto the next monitor,
/// which is another workspace's screen.
func keptInside(_ monitor: Rect, _ point: CGPoint, _ size: CGSize) -> CGPoint {
    CGPoint(
        x: max(monitor.minX, min(point.x, monitor.maxX - size.width)),
        y: max(monitor.minY, min(point.y, monitor.maxY - size.height)),
    )
}

/// Each child's share of `total`: its weight, except that a child whose share is under its minimum gets
/// the minimum, and the rest give it up in proportion to their weights. When the minimums don't fit at
/// all, the plain proportional split stands, and layout keeps each oversize window on its monitor.
/// `weights` must already sum to `total`.
func distribute(_ weights: [CGFloat], minimums: [CGFloat], total: CGFloat) -> [CGFloat] {
    if zip(weights, minimums).allSatisfy({ $0 >= $1 }) || minimums.reduce(0, +) > total { return weights }
    var pinned = Set<Int>()
    while true {
        let free = total - pinned.reduce(0) { $0 + minimums[$1] }
        let unpinned = weights.indices.filter { !pinned.contains($0) }
        let unpinnedWeight = unpinned.reduce(0) { $0 + weights[$1] }
        let sizes = weights.indices.map { i in
            pinned.contains(i) ? minimums[i]
                : unpinnedWeight > 0 ? weights[i] * free / unpinnedWeight : free / CGFloat(unpinned.count)
        }
        let under = unpinned.filter { sizes[$0] < minimums[$0] }
        if under.isEmpty { return sizes }
        pinned.formUnion(under)
    }
}

extension TreeNode {
    /// The least this node can be drawn along `orientation`: the minimums its windows were seen to
    /// enforce (`Window.observedMinSize`) plus the gaps between them. 0 when nothing is known.
    @MainActor
    fileprivate func minimumSize(_ orientation: Orientation, innerGap: CGFloat) -> CGFloat {
        switch nodeCases {
            case .window(let window):
                return window.observedMinSize.map { orientation == .h ? $0.width : $0.height } ?? 0
            case .tilingContainer(let container):
                let mins = container.children.map { $0.minimumSize(orientation, innerGap: innerGap) }
                if mins.allSatisfy({ $0 == 0 }) { return 0 }
                if container.orientation != orientation { return mins.max() ?? 0 }
                return switch container.layout {
                    case .tiles: mins.reduce(0, +) + innerGap * CGFloat(mins.count - 1)
                    // A child gives up to twice the padding to the ones peeking out past it.
                    case .accordion: (mins.max() ?? 0) + (mins.count > 1 ? 2 * CGFloat(config.accordionPadding) : 0)
                }
            default:
                return 0
        }
    }
}

extension TilingContainer {
    @MainActor
    private func scaleChildren(to size: CGFloat) {
        let sum = CGFloat(children.sumOfDouble { $0.getWeight(orientation) })
        for child in children {
            // `sum <= 0` needs `resize` to have driven every weight to zero or below. There is no
            // ratio left to preserve then, so split evenly -- which is what the additive spread also
            // did when it started from a sum of zero.
            child.setWeight(orientation, sum > 0 ? child.getWeight(orientation) * size / sum : size / CGFloat(children.count))
        }
    }

    /// Resolve the split again because several commands can run before the next layout.
    @MainActor
    func splitForResize(in workspace: Workspace) -> (sizes: [CGFloat], minimums: [CGFloat]) {
        let context = LayoutContext(workspace)
        let gap = context.resolvedGaps.inner.get(orientation).toDouble()
        var size = context.monitor.visibleRectPaddedByOuterGaps.getDimension(orientation)
        for child in parentsWithSelf.reversed() {
            guard let parent = child.parent as? TilingContainer, parent.orientation == orientation,
                  let index = child.ownIndex else { continue }
            switch parent.layout {
                case .tiles:
                    let split = parent.tileSizes(size, gap: gap)
                    size = split.sizes[index] - split.gaps[index]
                case .accordion:
                    guard let mruIndex = parent.mostRecentChild?.ownIndex else { continue }
                    let (leading, trailing) = parent.accordionInsets(at: index, mruIndex: mruIndex)
                    size -= leading + trailing
            }
        }
        let split = tileSizes(size, gap: gap)
        let minimums = split.minimums.map { max(1, $0) }
        // If the windows cannot fit at all, preserve the proportional fallback used by layout.
        return (split.sizes, minimums.reduce(0, +) <= size ? minimums : Array(repeating: 1, count: children.count))
    }

    @MainActor
    private func tileSizes(_ size: CGFloat, gap rawGap: CGFloat) -> (sizes: [CGFloat], gaps: [CGFloat], minimums: [CGFloat]) {
        // Weights are denominated in points, so whenever the container's real size stops matching the
        // sum of its children's weights -- a different monitor, a new sibling, a workspace moved --
        // the children have to be re-denominated before they can be rendered. Do it *proportionally*:
        // every child keeps its share of the parent, so nothing can cross zero however much the
        // container shrinks. This spread used to be additive -- the same `(size - sum) / count` came
        // off every child -- which on a much narrower monitor drove small children to a negative
        // weight and handed the AX API a negative size, i.e. a window that silently vanished. See
        // LayoutRecursiveTest.testNarrowerMonitorScalesInsteadOfCollapsingSmallWindows.
        scaleChildren(to: size)
        // TRADEOFF: still a write-back from what is a render pass, but a harmless one -- it lands on
        // the same weights it just computed, so it converges in one pass and repeated layouts of an
        // unchanged tree agree to ~1 ULP (`Σ w * size / sum` doesn't re-sum to `size` exactly in
        // binary floating point, so tileEdge handles the noise at half points). Storing weights as
        // fractions of the parent would drop the write entirely, but it buys nothing a user can see:
        // `resize`, mouse-resize and balance-sizes are all denominated in points and would each need
        // the parent's point size to convert. Do it only if the write-back itself starts costing.

        let lastIndex = children.indices.last
        // Interior gaps are split in half between the two neighbours that share them, and the
        // container's outer edges get no gap at all (outer gaps are the monitor's job). So the
        // first and last child each give back half a gap, and every boundary between two
        // children ends up exactly `rawGap` wide. See LayoutRecursiveTest.testTilesHalfGapEdges.
        let gaps = children.indices.map { i in rawGap - (i == 0 ? rawGap / 2 : 0) - (i == lastIndex ? rawGap / 2 : 0) }
        // What is drawn, not the weights: a child the app won't shrink to its share gets its minimum
        // and its siblings give the difference up. The weights stay the user's proportions.
        let minimums = children.indices.map { i in
            let min = children[i].minimumSize(orientation, innerGap: rawGap)
            return min > 0 ? min + gaps[i] : 0
        }
        let sizes = distribute(children.map { $0.getWeight(orientation) }, minimums: minimums, total: size)
        return (sizes, gaps, minimums)
    }

    @MainActor
    fileprivate func layoutTiles(_ point: CGPoint, width: CGFloat, height: CGFloat, virtual: Rect, _ context: LayoutContext) async throws {
        var point = point
        var virtualPoint = virtual.topLeftCorner

        if children.isEmpty { return }
        // The row changed, so its windows are being re-split anyway. That makes it the moment to ask again
        // for less than a minimum on record, which may have come down since.
        let members = Set(children.map { ObjectIdentifier($0) })
        if let lastLaidOutChildren, lastLaidOutChildren != members {
            for case let window as Window in children { window.observedMinSize = nil }
        }
        lastLaidOutChildren = members
        let size = orientation == .h ? width : height
        let rawGap = context.resolvedGaps.inner.get(orientation).toDouble()
        var split = tileSizes(size, gap: rawGap)
        let excess = split.minimums.reduce(0, +) - size
        if excess > 0, children.count > 2, currentlyManipulatedWithMouseWindowId == nil,
           stackCrowdedPairs(toFree: excess, in: context)
        {
            split = tileSizes(size, gap: rawGap)
        }
        let (sizes, gaps, _) = split
        for (i, child) in children.enumerated() {
            try await child.layoutRecursive(
                i == 0 ? point : point.addingOffset(orientation, rawGap / 2),
                width: orientation == .h ? sizes[i] - gaps[i] : width,
                height: orientation == .v ? sizes[i] - gaps[i] : height,
                virtual: Rect(
                    topLeftX: virtualPoint.x,
                    topLeftY: virtualPoint.y,
                    width: orientation == .h ? sizes[i] : width,
                    height: orientation == .v ? sizes[i] : height,
                ),
                context,
            )
            virtualPoint = virtualPoint.addingOffset(orientation, sizes[i])
            point = point.addingOffset(orientation, sizes[i])
        }
    }

    /// Plan disjoint pairs before changing the tree. A partial rearrangement would still leave overlapping windows.
    @MainActor
    private func stackCrowdedPairs(toFree excess: CGFloat, in context: LayoutContext) -> Bool {
        let gaps = context.resolvedGaps.inner
        let gap = gaps.get(orientation).toDouble()
        // Each prefix can keep its last tile or pair it with the preceding one.
        var plan = Array(repeating: (saved: CGFloat.zero, gain: CGFloat.zero), count: children.count + 1)
        var single: Int?
        for i in 1 ..< children.count {
            plan[i + 1].saved = plan[i].saved
            guard let first = children[i - 1] as? Window, let second = children[i] as? Window else { continue }
            let smaller = min(first.minimumSize(orientation, innerGap: 0), second.minimumSize(orientation, innerGap: 0))
            guard smaller > 0, canStack(children[i - 1 ... i], within: .infinity, gaps: gaps) else { continue }
            let gain = smaller + gap
            if gain >= excess { single = i }
            let saved = plan[i - 1].saved + gain
            if saved >= plan[i].saved { plan[i + 1] = (saved, gain) }
        }
        if let single {
            stack(children[single - 1 ... single], in: context.workspace)
            return true
        }
        var count = children.count
        guard plan[count].saved >= excess else { return false }
        var remaining = excess
        // Apply right to left so the remaining indices still refer to the original windows.
        while count >= 2, remaining > 0 {
            if plan[count].gain > 0 {
                remaining -= plan[count].gain
                stack(children[count - 2 ..< count], in: context.workspace)
                count -= 2
            } else {
                count -= 1
            }
        }
        return true
    }

    /// Keep the order and combined share of adjacent tiles. A previous stack can join a
    /// blocked drag, but never flatten an accordion, a deeper split or a reserved slot.
    @MainActor
    func stackSiblings(_ siblings: ArraySlice<TreeNode>, within available: CGFloat, gaps: ResolvedGaps.Inner, in workspace: Workspace) -> Bool {
        guard canStack(siblings, within: available, gaps: gaps) else { return false }
        stack(siblings, in: workspace)
        return true
    }

    @MainActor
    private func canStack(_ siblings: ArraySlice<TreeNode>, within available: CGFloat, gaps: ResolvedGaps.Inner) -> Bool {
        guard siblings.count >= 2, let rect = lastAppliedLayoutPhysicalRect else { return false }
        let across = orientation.opposite
        for case let column as TilingContainer in siblings {
            guard column.layout == .tiles, column.orientation == across, column.awayWindows.isEmpty,
                  column.children.allSatisfy({ $0 is Window }) else { return false }
        }
        let windows = siblings.flatMap(\.allLeafWindowsRecursive)
        let space = rect.getDimension(across) - CGFloat(windows.count - 1) * gaps.get(across).toDouble()
        guard let first = windows.first,
              windows.allSatisfy({ $0.app === first.app && !$0.isFullscreen && $0.minimumSize(orientation, innerGap: 0) <= available }),
              windows.reduce(0, { $0 + max(1, $1.minimumSize(across, innerGap: 0)) }) <= space else { return false }
        if !awayWindows.isEmpty {
            let sequence = sequenceIncludingAway()
            guard let start = sequence.firstIndex(where: { $0.node === siblings.first }),
                  sequence[start ..< start + siblings.count].allSatisfy({ $0.node != nil }) else { return false }
        }
        return true
    }

    @MainActor
    private func stack(_ siblings: ArraySlice<TreeNode>, in workspace: Workspace) {
        let windows = siblings.flatMap(\.allLeafWindowsRecursive)
        let recent = workspace.mostRecentWindowRecursive
        let recentInStack = mostRecentWindowRecursive(where: windows.contains)
        let weight = siblings.reduce(0) { $0 + $1.getWeight(orientation) }
        let stack = TilingContainer(parent: self, adaptiveWeight: weight, orientation.opposite, .tiles, index: siblings.startIndex)
        for window in windows { window.bind(to: stack, adaptiveWeight: 1, index: INDEX_BIND_LAST) }
        for case let column as TilingContainer in siblings { column.unbindFromParent() }
        lastLaidOutChildren = nil // The same windows still enforce the minimums we just used.
        recentInStack?.markAsMostRecentChild()
        recent?.markAsMostRecentChild()
    }

    @MainActor
    private func accordionInsets(at index: Int, mruIndex: Int) -> (CGFloat, CGFloat) {
        let padding = CGFloat(config.accordionPadding)
        // The MRU child's neighbours take precedence even when they are first or last.
        return switch index {
            case 0 where children.count == 1: (0, 0)
            case mruIndex - 1:                (0, 2 * padding)
            case mruIndex + 1:                (2 * padding, 0)
            case 0:                           (0, padding)
            case children.indices.last:       (padding, 0)
            default:                          (padding, padding)
        }
    }

    @MainActor
    fileprivate func layoutAccordion(_ point: CGPoint, width: CGFloat, height: CGFloat, virtual: Rect, _ context: LayoutContext) async throws {
        guard let mruIndex: Int = mostRecentChild?.ownIndex else { return }
        // Inner gaps are deliberately ignored in accordion. Accordion children all occupy (nearly)
        // the whole container and overlap by construction, so there is no space *between* siblings
        // for a gap to live in -- the only meaningful separation is `accordion-padding`. The gap a
        // user perceives *around* an accordion group is applied by its parent tiles container.
        // Pinned by LayoutRecursiveTest.testAccordionIgnoresInnerGaps.
        for (index, child) in children.enumerated() {
            let (lPadding, rPadding) = accordionInsets(at: index, mruIndex: mruIndex)
            switch orientation {
                case .h:
                    try await child.layoutRecursive(
                        point + CGPoint(x: lPadding, y: 0),
                        width: width - rPadding - lPadding,
                        height: height,
                        virtual: virtual,
                        context,
                    )
                case .v:
                    try await child.layoutRecursive(
                        point + CGPoint(x: 0, y: lPadding),
                        width: width,
                        height: height - lPadding - rPadding,
                        virtual: virtual,
                        context,
                    )
            }
        }
    }
}
