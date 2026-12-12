@testable import AppBundle
import AppKit
import Common
import XCTest

/// `new-window-placement = 'longer-side'`: a new window takes half of the focused tile, cut across its longer side.
@MainActor
final class LongerSidePlacementTest: XCTestCase {
    override func setUp() async throws {
        setUpWorkspacesForTests()
        config.gaps = .zero
        config.newWindowPlacement = .longerSide
        backgroundTabs = [:]
    }

    override func tearDown() async throws {
        testMonitors = [defaultTestMonitor]
    }

    private var workspace: Workspace { focus.workspace }
    private var root: TilingContainer { workspace.rootTilingContainer }

    /// A fresh workspace on a `width` x `height` monitor, with the root orientation `auto` would give it.
    private func monitor(_ width: CGFloat, _ height: CGFloat) {
        let placement = config.newWindowPlacement
        setUpWorkspacesForTests() // resets the config too
        config.gaps = .zero
        config.newWindowPlacement = placement
        config.enableNormalizationFlattenContainers = true
        config.enableNormalizationOppositeOrientationForNestedContainers = true
        let rect = Rect(topLeftX: 0, topLeftY: 0, width: width, height: height)
        testMonitors = [MonitorImpl(monitorAppKitNsScreenScreensId: 1, name: "Test Monitor", rect: rect, visibleRect: rect)]
        root.changeOrientation(width >= height ? .h : .v)
    }

    /// What a refresh does for a new window: bind it beside the focused one, place it, normalize, lay out. The new
    /// window takes focus, as a new window does.
    @discardableResult
    private func open(_ id: UInt32) async throws -> LayoutTestWindow {
        let window = LayoutTestWindow.new(id: id, parent: workspace)
        try await window.relayoutWindow(on: workspace, forceTile: true)
        window.applyNewWindowPlacement(isRemembered: false, isNewTab: false)
        check(window.focusWindow())
        workspace.normalizeContainers()
        try await workspace.layoutWorkspace()
        return window
    }

    /// What a close does to the tree: `MacWindow.garbageCollect` hands the share back, then unbinds.
    private func close(_ window: Window) async throws {
        window.returnShareToDonor()
        window.unbindFromParent()
        workspace.normalizeContainers()
        try await workspace.layoutWorkspace()
    }

    private func width(_ window: Window) -> CGFloat { window.lastAppliedLayoutPhysicalRect.orDie().width }

    /// At 5120x1440, window 3 takes half of window 2 in the row, as a column, and window 4 splits that
    /// column into rows. `nest` gives window 3 a 2560x720 strip instead.
    func testAnUltrawideGetsColumns() async throws {
        monitor(5120, 1440)
        let windows = [try await open(1), try await open(2), try await open(3)]
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(2), .window(3)]))
        XCTAssertEqual(width(windows[0]), 2560, accuracy: 1)
        XCTAssertEqual(width(windows[1]), 1280, accuracy: 1)
        XCTAssertEqual(width(windows[2]), 1280, accuracy: 1)

        try await open(4)
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(2), .v_tiles([.window(3), .window(4)])]))

        monitor(3440, 1440) // 21:9: the same shape
        _ = [try await open(1), try await open(2), try await open(3), try await open(4)]
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(2), .v_tiles([.window(3), .window(4)])]))
    }

    /// Auto orientation, equal splits and no gaps or minimums. A custom layout can change the tile's shape.
    func testAlternatesLikeNestOnCommonScreenSizes() async throws {
        let sizes: [(CGFloat, CGFloat)] = [(1920, 1080), (1920, 1200), (1600, 1200), (2160, 1440), (1080, 1920), (1200, 1920), (2560, 2880), (1512, 982)]
        for (width, height) in sizes {
            for count in 2 ... 8 {
                var trees: [NewWindowPlacement: LayoutDescription] = [:]
                for placement in [NewWindowPlacement.nest, .longerSide] {
                    monitor(width, height)
                    config.newWindowPlacement = placement
                    for id in 1 ... count { try await open(UInt32(id)) }
                    trees[placement] = root.layoutDescription
                }
                assertEquals(trees[.longerSide], trees[.nest], additionalMsg: "\(width)x\(height), \(count) windows")
            }
        }
    }

    /// Closing the window gives the tile it split its share back, however often: no ratchet toward one tiny tile.
    func testClosingTheNewWindowGivesItsShareBackEveryTime() async throws {
        monitor(5120, 1440)
        let first = try await open(1)
        let second = try await open(2)
        for _ in 1 ... 5 {
            check(second.focusWindow())
            let third = try await open(3)
            XCTAssertEqual(width(second), 1280, accuracy: 1)
            try await close(third)
            XCTAssertEqual(width(first), 2560, accuracy: 1)
            XCTAssertEqual(width(second), 2560, accuracy: 1)
        }
    }

    func testClosingANestedSplitRestoresTheResizedRow() async throws {
        monitor(1920, 1080)
        let first = try await open(1)
        let second = try await open(2)
        first.setWeight(.h, 1120)
        second.setWeight(.h, 800)
        try await workspace.layoutWorkspace()
        let third = try await open(3)
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .v_tiles([.window(2), .window(3)])]))
        try await close(third)
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(2)]))
        XCTAssertEqual(width(first), 1120, accuracy: 1)
        XCTAssertEqual(width(second), 800, accuracy: 1)
    }

    /// A tile that left the row gets nothing back: the row shares the space, as for any close.
    func testADonorThatLeftTheRowGetsNothing() async throws {
        monitor(5120, 1440)
        let first = try await open(1)
        let second = try await open(2)
        let third = try await open(3)
        second.bind(to: Workspace.get(byName: "other").rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        try await close(third)
        assertEquals(root.layoutDescription, .h_tiles([.window(1)]))
        XCTAssertEqual(width(first), 5120, accuracy: 1)
    }

    /// Only a window `longer-side` placed beside its tile has a donor: every other close works as before.
    func testOtherWindowsHaveNoDonor() async throws {
        monitor(5120, 1440)
        config.newWindowPlacement = .sibling
        let windows = [try await open(1), try await open(2), try await open(3)]
        XCTAssertTrue(windows.allSatisfy { $0.shareDonor == nil })
        try await close(windows[2])
        XCTAssertEqual(width(windows[0]), 2560, accuracy: 1)
        XCTAssertEqual(width(windows[1]), 2560, accuracy: 1)
    }

    /// The rule reads the tile's real shape: a 16:9 tile resized wider than tall splits into columns.
    func testAResizedTileFollowsItsShape() async throws {
        monitor(1920, 1080)
        let first = try await open(1)
        let second = try await open(2)
        first.setWeight(.h, 520)
        second.setWeight(.h, 1400)
        try await workspace.layoutWorkspace()
        check(second.focusWindow())
        try await open(3)
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(2), .window(3)]))
        XCTAssertEqual(width(second), 700, accuracy: 1)
    }

    /// A tile not laid out yet (several windows in one burst, or a hidden workspace) turns the split, as `nest` does.
    func testATileNeverLaidOutTurnsTheSplit() async throws {
        let windows = [LayoutTestWindow.new(id: 1, parent: root), LayoutTestWindow.new(id: 2, parent: root)]
        check(windows[1].focusWindow())
        let window = LayoutTestWindow.new(id: 3, parent: workspace)
        try await window.relayoutWindow(on: workspace, forceTile: true)
        window.applyNewWindowPlacement(isRemembered: false, isNewTab: false)
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .v_tiles([.window(2), .window(3)])]))
    }

    /// The guards `nest` has hold for `longer-side`: no split for a remembered window, a new tab or in an accordion.
    func testTheWindowsThatNeverNestDoNotSplitEither() async throws {
        monitor(5120, 1440)
        _ = [try await open(1), try await open(2)]
        for (isRemembered, isNewTab) in [(true, false), (false, true)] {
            let window = LayoutTestWindow.new(id: isRemembered ? 3 : 4, parent: workspace)
            try await window.relayoutWindow(on: workspace, forceTile: true)
            window.applyNewWindowPlacement(isRemembered: isRemembered, isNewTab: isNewTab)
            XCTAssertNil(window.shareDonor)
        }
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(2), .window(3), .window(4)]))

        monitor(5120, 1440)
        root.layout = .accordion
        _ = [try await open(1), try await open(2), try await open(3)]
        assertEquals(root.layoutDescription, .h_accordion([.window(1), .window(2), .window(3)]))
    }

    func testLongerSideStillSplitsTheTileWithNormalizationOff() async throws {
        monitor(5120, 1440)
        config.enableNormalizationFlattenContainers = false
        config.enableNormalizationOppositeOrientationForNestedContainers = false
        let first = try await open(1)
        let second = try await open(2)
        let third = try await open(3)
        XCTAssertEqual(width(first), 2560, accuracy: 1)
        XCTAssertEqual(width(second), 1280, accuracy: 1)
        try await close(third)
        XCTAssertEqual(width(second), 2560, accuracy: 1)
    }

    func testASquareTileTurnsTheSplit() async throws {
        monitor(2160, 1080)
        for id in 1 ... 3 { try await open(UInt32(id)) }
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .v_tiles([.window(2), .window(3)])]))
    }

    /// A changed row forgets previously observed minimums. Simulate fresh measurements after each
    /// insertion, then check the settled frames, including the gaps in the bundled config.
    func testDeepSplitsStaySeparateAndOnScreen() async throws {
        monitor(1920, 1080)
        config.gaps = defaultConfig.gaps
        let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let minimum = CGSize(width: 200, height: 120)
        var windows: [LayoutTestWindow] = []
        for id in 1 ... 8 {
            windows.append(try await open(UInt32(id)))
            for window in windows {
                window.observedMinSize = minimum
                window.resetRecording()
            }
            try await workspace.layoutWorkspace()
            var frames: [CGRect] = []
            for window in windows {
                let frame = window.singleAppliedFrame()
                let size = try XCTUnwrap(window.appliedSizes.last)
                XCTAssertGreaterThanOrEqual(size.width, minimum.width)
                XCTAssertGreaterThanOrEqual(size.height, minimum.height)
                XCTAssertTrue(screen.contains(frame), "window \(window.windowId): \(frame)")
                XCTAssertFalse(frames.contains(where: frame.intersects), "overlap after opening window \(id): \(frame)")
                frames.append(frame)
            }
        }
    }

    /// Closing goes through the hand-back before the window leaves its row.
    func testTheCloseHandsTheShareBackBeforeTheWindowLeavesItsRow() throws {
        let body = try sourceBody("func garbageCollect(skipClosedWindowsCache: Bool)", in: "Sources/AppBundle/tree/MacWindow.swift")
        let cache = try XCTUnwrap(body.range(of: "cacheClosedWindowIfNeeded(window: self)"))
        let handBack = try XCTUnwrap(body.range(of: "returnShareToDonor()"))
        let unbind = try XCTUnwrap(body.range(of: "unbindForGood()"))
        XCTAssertLessThan(cache.lowerBound, handBack.lowerBound) // a reopened window restores the split from before
        XCTAssertLessThan(handBack.lowerBound, unbind.lowerBound)
    }
}
