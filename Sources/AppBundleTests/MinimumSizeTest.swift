@testable import AppBundle
import AppKit
import Common
import XCTest

/// Tiles narrower than an app allows. The app clamps the size and grows the window from its top-left,
/// so before this the window covered its neighbours and ran off the monitor -- onto the next one.
@MainActor
final class MinimumSizeTest: XCTestCase {
    override func setUp() async throws {
        setUpWorkspacesForTests()
        config.gaps = .zero
    }

    func testMinimumIsGivenAndTheOthersShrinkInProportion() {
        let thirds = distribute([1000 / 3, 1000 / 3, 1000 / 3], minimums: [0, 600, 0], total: 1000)
        assertEquals(thirds.map { ($0 * 1000).rounded() / 1000 }, [200, 600, 200]) // thirds don't divide exactly
        assertEquals(distribute([500, 250, 250], minimums: [0, 400, 0], total: 1000), [400, 400, 200])
        // A child pushed under its own minimum by the first pass is pinned too.
        assertEquals(distribute([400, 300, 300], minimums: [0, 600, 250], total: 1000), [150, 600, 250])
    }

    func testMinimumsThatDoNotFitKeepTheProportionalSplit() {
        assertEquals(distribute([500, 500], minimums: [700, 700], total: 1000), [500, 500])
    }

    func testLayoutPlansAroundALearnedMinimum() async throws {
        let workspace = focus.workspace
        let windows = (0 ..< 3).map { LayoutTestWindow.new(id: UInt32($0), parent: workspace.rootTilingContainer) }
        XCTAssertTrue(windows[1].noteRefusedSize(asked: CGSize(width: 640, height: 1080), got: CGSize(width: 1000, height: 1080)))

        try await workspace.layoutWorkspace()

        assertEquals(windows.map { $0.singleAppliedFrame() }, [
            CGRect(x: 0, y: 0, width: 460, height: 1080),
            CGRect(x: 460, y: 0, width: 1000, height: 1080),
            CGRect(x: 1460, y: 0, width: 460, height: 1080),
        ])
        assertEquals(windows[1].hWeight, 640) // the user's proportions survive
    }

    func testWindowsTooWideForTheMonitorStayOnIt() async throws {
        let workspace = focus.workspace
        let windows = (0 ..< 2).map { LayoutTestWindow.new(id: UInt32($0), parent: workspace.rootTilingContainer) }
        for w in windows { _ = w.noteRefusedSize(asked: CGSize(width: 960, height: 1080), got: CGSize(width: 1200, height: 1080)) }

        try await workspace.layoutWorkspace()

        assertEquals(windows[0].singleAppliedFrame(), CGRect(x: 0, y: 0, width: 1200, height: 1080))
        assertEquals(windows[1].singleAppliedFrame(), CGRect(x: 720, y: 0, width: 1200, height: 1080)) // not x: 960, ending at 2160
    }

    func testRefusalsOnlyRaiseTheMinimum() {
        let workspace = focus.workspace
        let window = LayoutTestWindow.new(id: 0, parent: workspace.rootTilingContainer)
        let tall = CGSize(width: 500, height: 900)
        XCTAssertTrue(window.noteRefusedSize(asked: CGSize(width: 300, height: 900), got: tall))
        XCTAssertFalse(window.noteRefusedSize(asked: CGSize(width: 300, height: 900), got: tall)) // nothing new: no re-split
        XCTAssertFalse(window.noteRefusedSize(asked: CGSize(width: 200, height: 900), got: CGSize(width: 450, height: 900)))
        assertEquals(window.observedMinSize, CGSize(width: 500, height: 0))
    }

    func testADragBelowTheMinimumLowersIt() {
        let window = LayoutTestWindow.new(id: 0, parent: focus.workspace.rootTilingContainer)
        _ = window.noteRefusedSize(asked: CGSize(width: 300, height: 900), got: CGSize(width: 2000, height: 900))

        window.noteCurrentSize(CGSize(width: 800, height: 900))
        assertEquals(window.observedMinSize, CGSize(width: 800, height: 0))

        window.noteCurrentSize(CGSize(width: 1500, height: 900)) // larger says nothing
        assertEquals(window.observedMinSize, CGSize(width: 800, height: 0))
    }

    func testAWindowWithNoMinimumLearnsNothingFromItsSize() {
        let window = LayoutTestWindow.new(id: 0, parent: focus.workspace.rootTilingContainer)
        window.noteCurrentSize(CGSize(width: 800, height: 900))
        assertNil(window.observedMinSize)
    }

    func testTheCommandsThatResetALayoutForgetMinimums() async throws {
        let workspace = focus.workspace
        let window = LayoutTestWindow.new(id: 0, parent: workspace.rootTilingContainer)
        let refused = (asked: CGSize(width: 300, height: 900), got: CGSize(width: 2000, height: 900))

        _ = window.noteRefusedSize(asked: refused.asked, got: refused.got)
        _ = try await BalanceSizesCommand(args: BalanceSizesCmdArgs(rawArgs: [])).run(.defaultEnv, .emptyStdin)
        assertNil(window.observedMinSize)

        _ = window.noteRefusedSize(asked: refused.asked, got: refused.got)
        _ = try await FlattenWorkspaceTreeCommand(args: FlattenWorkspaceTreeCmdArgs(rawArgs: [])).run(.defaultEnv, .emptyStdin)
        assertNil(window.observedMinSize)
    }

    /// A child gives up twice the padding to the ones peeking past it, so its tile has to allow for that.
    func testAnAccordionsMinimumIncludesItsPadding() async throws {
        config.accordionPadding = 30
        let root = focus.workspace.rootTilingContainer
        let other = LayoutTestWindow.new(id: 0, parent: root)
        let accordion = TilingContainer(parent: root, adaptiveWeight: 1, .h, .accordion, index: INDEX_BIND_LAST)
        let wide = LayoutTestWindow.new(id: 1, parent: accordion)
        LayoutTestWindow.new(id: 2, parent: accordion)
        _ = wide.noteRefusedSize(asked: CGSize(width: 300, height: 1080), got: CGSize(width: 1000, height: 1080))

        try await focus.workspace.layoutWorkspace()

        assertEquals(other.singleAppliedFrame().width, 1920 - 1060)
    }

    func testAChangedRowAsksAgain() async throws {
        let workspace = focus.workspace
        let root = workspace.rootTilingContainer
        let window = LayoutTestWindow.new(id: 0, parent: root)
        LayoutTestWindow.new(id: 1, parent: root)
        _ = window.noteRefusedSize(asked: CGSize(width: 300, height: 1080), got: CGSize(width: 1000, height: 1080))

        try await workspace.layoutWorkspace()
        try await workspace.layoutWorkspace()
        XCTAssertNotNil(window.observedMinSize, "the same row laid out again has no reason to ask")

        LayoutTestWindow.new(id: 2, parent: root)
        try await workspace.layoutWorkspace()
        assertNil(window.observedMinSize)
    }

    func testAReorderedRowDoesNotAskAgain() async throws {
        let workspace = focus.workspace
        let root = workspace.rootTilingContainer
        let window = LayoutTestWindow.new(id: 0, parent: root)
        let other = LayoutTestWindow.new(id: 1, parent: root)
        _ = window.noteRefusedSize(asked: CGSize(width: 300, height: 1080), got: CGSize(width: 1000, height: 1080))
        try await workspace.layoutWorkspace()

        swapWindows(window, other)
        try await workspace.layoutWorkspace()

        XCTAssertNotNil(window.observedMinSize)
    }

    func testDraggingAnEdgeTakesFromTheWindowsOnThatSide() async throws {
        let workspace = focus.workspace
        let root = workspace.rootTilingContainer
        let windows = (0 ..< 3).map { LayoutTestWindow.new(id: UInt32($0), parent: root) }
        try await workspace.layoutWorkspace()
        defer { currentlyManipulatedWithMouseWindowId = nil }

        windows[2].axRect = Rect(topLeftX: 1280 - 300, topLeftY: 0, width: 940, height: 1080)
        try await resizeWithMouse(windows[2])

        assertEquals(windows.map { $0.getWeight(.h) }, [640 - 150, 640 - 150, 940])
        assertEquals(currentlyManipulatedWithMouseWindowId, 2)
    }

    private func useLaptopScreen() {
        let screen = Rect(topLeftX: 0, topLeftY: 0, width: 2048, height: 1330)
        let visible = Rect(topLeftX: 0, topLeftY: 44, width: 2048, height: 1286)
        testMonitors = [MonitorImpl(monitorAppKitNsScreenScreensId: 1, name: "Test", rect: screen, visibleRect: visible)]
    }

    func testMouseUpUsesTheFinalFrameEvenWhenTheLastResizeArrivesLate() async throws {
        useLaptopScreen()
        let workspace = focus.workspace
        let root = workspace.rootTilingContainer
        let left = LayoutTestWindow.new(id: 1, parent: root, adaptiveWeight: 1132, app: .other)
        let right = LayoutTestWindow.new(id: 2, parent: root, adaptiveWeight: 916)
        try await workspace.layoutWorkspace()
        left.axRect = Rect(topLeftX: 0, topLeftY: 44, width: 1204, height: 1286)
        try await resizeWithMouse(left)
        try await workspace.layoutWorkspace()

        // T3 is at 1216 when released. Its last notification while pressed said 1204.
        left.axRect.width = 1216
        try await resetManipulatedWithMouseIfPossible()
        try await workspace.layoutWorkspace()
        assertEquals(left.appliedFrames.last?.width, 1216)
        assertEquals(right.appliedFrames.last, CGRect(x: 1216, y: 44, width: 832, height: 1286))
        XCTAssertNil(currentlyManipulatedWithMouseWindowId)
    }

    func testQuickDragCanFinishBeforeAnyResizeNotification() async throws {
        useLaptopScreen()
        let workspace = focus.workspace
        let root = workspace.rootTilingContainer
        let left = LayoutTestWindow.new(id: 1, parent: root, adaptiveWeight: 1132, app: .other)
        let right = LayoutTestWindow.new(id: 2, parent: root, adaptiveWeight: 916)
        check(left.focusWindow())
        try await workspace.layoutWorkspace()

        let edge = CGPoint(x: 1131, y: 610)
        let end = CGPoint(x: 1227, y: 610)
        noteReleasedEdge(2, from: edge, to: end)
        noteReleasedEdge(1, from: CGPoint(x: 800, y: 610), to: end)
        noteReleasedEdge(1, from: edge, to: edge)
        XCTAssertNil(currentlyManipulatedWithMouseWindowId)
        left.axRect = Rect(topLeftX: 0, topLeftY: 44, width: 1180, height: 1286)
        noteReleasedEdge(1, from: edge, to: end)
        try await resetManipulatedWithMouseIfPossible()
        try await workspace.layoutWorkspace()
        assertEquals(left.appliedFrames.last?.width, 1180)
        assertEquals(right.appliedFrames.last, CGRect(x: 1180, y: 44, width: 868, height: 1286))
        XCTAssertNil(currentlyManipulatedWithMouseWindowId)
    }

    func testQuickMoveNearTheEdgeDoesNotResizeTheSplit() async throws {
        let workspace = focus.workspace
        let root = workspace.rootTilingContainer
        let left = LayoutTestWindow.new(id: 1, parent: root)
        let right = LayoutTestWindow.new(id: 2, parent: root)
        check(left.focusWindow())
        try await workspace.layoutWorkspace()
        left.axRect = Rect(topLeftX: 60, topLeftY: 0, width: 960, height: 1080)
        noteReleasedEdge(1, from: CGPoint(x: 958, y: 10), to: CGPoint(x: 1018, y: 10))
        try await resetManipulatedWithMouseIfPossible()
        assertEquals(left.hWeight, 960)
        assertEquals(right.hWeight, 960)
    }

    func testOpeningFourWindowsThatCannotFitSideBySide() async throws {
        useLaptopScreen()
        let workspace = focus.workspace
        let root = workspace.rootTilingContainer
        let windows = (1 ... 4).map { LayoutTestWindow.new(id: UInt32($0), parent: root, app: $0 == 1 ? .other : .shared) }
        let away = AwayWindow(id: 5, share: 0.2, after: [1])
        root.awayWindows = [away]
        check(windows[0].focusWindow())
        try await workspace.layoutWorkspace()
        for window in windows {
            _ = window.noteRefusedSize(asked: CGSize(width: 512, height: 1286), got: CGSize(width: 541, height: 1286))
        }
        try await workspace.layoutWorkspace()
        try await workspace.layoutWorkspace()
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(2), .v_tiles([.window(3), .window(4)])]))
        assertEquals(root.awayWindows, [away])
        assertEquals(workspace.mostRecentWindowRecursive, windows[0])
        let frames = try windows.map { try XCTUnwrap($0.appliedFrames.last) }
        for (i, frame) in frames.enumerated() {
            XCTAssertGreaterThanOrEqual(frame.width, 541)
            XCTAssertGreaterThanOrEqual(frame.height, 405)
            XCTAssertTrue(CGRect(x: 0, y: 44, width: 2048, height: 1286).contains(frame))
            XCTAssertFalse(frames.prefix(i).contains(where: frame.intersects))
        }

        // The next drag should also work when two of the neighbors now share a column.
        windows[0].axRect = Rect(topLeftX: 0, topLeftY: 44, width: 1235, height: 1286)
        try await resizeWithMouse(windows[0])
        XCTAssertTrue(finishMouseManipulation())
        try await workspace.layoutWorkspace()
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .v_tiles([.window(2), .window(3), .window(4)])]))
        assertEquals(windows[0].appliedFrames.last?.width, 1235)
        let stack = try windows.dropFirst().map { try XCTUnwrap($0.appliedFrames.last) }
        assertEquals(stack.map(\.height), [429, 428, 429])
        assertEquals(stack[0].maxY, stack[1].minY)
        assertEquals(stack[1].maxY, stack[2].minY)
        assertEquals(stack[2].maxY, 1330)
        assertEquals(root.takeAwaySlot(of: away.id)?.index, 1)
    }

    func testFiveWindowsOpeningTogetherNeedTwoStacks() async throws {
        useLaptopScreen()
        let workspace = focus.workspace
        let root = workspace.rootTilingContainer
        let windows = (1 ... 5).map { LayoutTestWindow.new(id: UInt32($0), parent: root, app: $0 == 1 ? .other : .shared) }
        check(windows[2].focusWindow())
        let away = AwayWindow(id: 6, share: 0.2, after: [1, 2])
        root.awayWindows = [away]
        for window in windows { window.observedMinSize = CGSize(width: 541, height: 405) }
        try await workspace.layoutWorkspace()
        // A reserved position blocks one pair. Leave the whole row alone if the other pair cannot solve it.
        assertEquals(root.children.count, 5)
        assertEquals(root.takeAwaySlot(of: away.id)?.index, 2)
        try await workspace.layoutWorkspace()
        try await workspace.layoutWorkspace()
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .v_tiles([.window(2), .window(3)]), .v_tiles([.window(4), .window(5)])]))
        assertEquals(workspace.mostRecentWindowRecursive, windows[2])
        let frames = try windows.map { try XCTUnwrap($0.appliedFrames.last) }
        for (i, frame) in frames.enumerated() {
            XCTAssertFalse(frames.prefix(i).contains(where: frame.intersects))
        }
        assertEquals(frames.reduce(0) { $0 + $1.width * $1.height }, 2048 * 1286)
    }

    func testCrowdedColumnStopsPairingOnceTheRemainingRowsFit() async throws {
        let workspace = focus.workspace
        let root = workspace.rootTilingContainer
        root.changeOrientation(.v)
        config.gaps.inner = .init(vertical: 8, horizontal: 10)
        for id in 1 ... 6 {
            LayoutTestWindow.new(id: UInt32(id), parent: root).observedMinSize = CGSize(width: 955, height: 264)
        }
        // Four rows and three gaps fill 1080 points exactly. The first two windows keep their own rows.
        try await workspace.layoutWorkspace()
        assertEquals(root.layoutDescription, .v_tiles([.window(1), .window(2), .h_tiles([.window(3), .window(4)]), .h_tiles([.window(5), .window(6)])]))
    }

    func testSiblingStackPreservesReservedSlotsAndKnownHeightLimits() async throws {
        let workspace = focus.workspace
        let root = workspace.rootTilingContainer
        let left = LayoutTestWindow.new(id: 1, parent: root, app: .other)
        let middle = LayoutTestWindow.new(id: 2, parent: root)
        let right = LayoutTestWindow.new(id: 3, parent: root)
        for window in [left, middle, right] { window.observedMinSize = CGSize(width: 700, height: 0) }
        let row = root.layoutDescription
        root.awayWindows = [AwayWindow(id: 4, share: 0.25, after: [1, 2])]
        try await workspace.layoutWorkspace()
        assertEquals(root.layoutDescription, row) // the other pair belongs to different apps
        assertEquals(root.takeAwaySlot(of: 4)?.index, 2)

        config.gaps = Gaps(inner: .init(vertical: 12, horizontal: 10), outer: .zero)
        for window in [middle, right] { window.observedMinSize = CGSize(width: 700, height: 540) }
        try await workspace.layoutWorkspace()
        assertEquals(root.layoutDescription, row)
        middle.observedMinSize?.height = 528
        try await workspace.layoutWorkspace()
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .v_tiles([.window(2), .window(3)])]))
        let a = try XCTUnwrap(left.appliedFrames.last)
        let b = try XCTUnwrap(middle.appliedFrames.last)
        let c = try XCTUnwrap(right.appliedFrames.last)
        assertEquals(b.minX - a.maxX, 10)
        assertEquals(c.minY - b.maxY, 12)
        assertEquals(c.maxY, 1080)
    }

    func testDraggingPastTwoSiblingMinimumsStacksOnlyOnRelease() async throws {
        useLaptopScreen()
        let workspace = focus.workspace
        let root = workspace.rootTilingContainer
        let left = LayoutTestWindow.new(id: 1, parent: root, adaptiveWeight: 966, app: .other)
        let others = [2, 3].map { LayoutTestWindow.new(id: UInt32($0), parent: root, adaptiveWeight: 541) }
        for window in others { window.observedMinSize = CGSize(width: 541, height: 0) }
        let away = AwayWindow(id: 4, share: 0.25, after: [1])
        root.awayWindows = [away]
        check(left.focusWindow())
        try await workspace.layoutWorkspace()
        left.axRect = Rect(topLeftX: 0, topLeftY: 44, width: 1235, height: 1286)
        try await resizeWithMouse(left)
        try await workspace.layoutWorkspace()
        assertEquals(root.children.count, 3)
        XCTAssertTrue(finishMouseManipulation())
        try await workspace.layoutWorkspace()
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .v_tiles([.window(2), .window(3)])]))
        assertEquals(root.awayWindows, [away])
        assertEquals(workspace.mostRecentWindowRecursive, left)
        assertEquals(left.appliedFrames.last?.width, 1235)
        let frames = try others.map { try XCTUnwrap($0.appliedFrames.last) }
        assertEquals(frames, [
            CGRect(x: 1235, y: 44, width: 813, height: 643),
            CGRect(x: 1235, y: 687, width: 813, height: 643),
        ])
    }

    private func constrainedColumn() async throws -> (LayoutTestWindow, LayoutTestWindow, [LayoutTestWindow]) {
        useLaptopScreen()
        let workspace = focus.workspace
        let root = workspace.rootTilingContainer
        let left = LayoutTestWindow.new(id: 1, parent: root, adaptiveWeight: 1388)
        let right = TilingContainer.newVTiles(parent: root, adaptiveWeight: 660, index: INDEX_BIND_LAST)
        let top = LayoutTestWindow.new(id: 2, parent: right, adaptiveWeight: 918)
        let row = TilingContainer.newHTiles(parent: right, adaptiveWeight: 368, index: INDEX_BIND_LAST)
        let bottom = [LayoutTestWindow.new(id: 3, parent: row, adaptiveWeight: 1081), LayoutTestWindow.new(id: 4, parent: row)]
        for window in bottom {
            _ = window.noteRefusedSize(asked: CGSize(width: 330, height: 368), got: CGSize(width: 541, height: 405))
        }
        try await workspace.layoutWorkspace()
        assertEquals(left.singleAppliedFrame().width, 966)
        assertEquals(bottom.map { $0.singleAppliedFrame().width }, [541, 541])
        return (left, top, bottom)
    }

    func testResizeStartsAtTheVisibleSplitWhenTwoNestedWindowsAreAtTheirMinimum() async throws {
        let workspace = focus.workspace
        let (left, top, bottom) = try await constrainedColumn()
        assertEquals(try await parseCommand("resize --window-id 4 width +50").cmdOrDie.run(.defaultEnv, .emptyStdin).exitCode, 0)
        assertEquals(bottom.map { $0.hWeight }, [541, 541])
        check(left.focusWindow())

        // A blocked step must not have to be undone before the first step back works.
        for _ in 0 ..< 2 {
            assertEquals(try await parseCommand("resize smart +50").cmdOrDie.run(.defaultEnv, .emptyStdin).exitCode, 0)
        }
        assertEquals(left.hWeight, 966)
        assertEquals(try await parseCommand("resize smart -50").cmdOrDie.run(.defaultEnv, .emptyStdin).exitCode, 0)
        try await workspace.layoutWorkspace()
        assertEquals(left.appliedFrames.last?.width, 916)
        assertEquals(top.appliedFrames.last?.width, 1132)
        assertEquals(bottom.map { $0.appliedFrames.last?.width }, [566, 566])
    }

    func testDraggingPastANestedMinimumStacksTheRowOnRelease() async throws {
        let (left, top, bottom) = try await constrainedColumn()
        let workspace = focus.workspace
        let root = workspace.rootTilingContainer
        let away = AwayWindow(id: 5, share: 0.25, after: [1, 2, 3, 4])
        root.awayWindows = [away]
        check(top.focusWindow())
        check(left.focusWindow())
        left.axRect = Rect(topLeftX: 0, topLeftY: 44, width: 1235, height: 1286)
        try await resizeWithMouse(left)
        try await workspace.layoutWorkspace()
        XCTAssertFalse(top.parent === bottom[0].parent)
        XCTAssertTrue(finishMouseManipulation())
        XCTAssertFalse(finishMouseManipulation())
        try await workspace.layoutWorkspace()
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .v_tiles([.window(2), .window(3), .window(4)])]))
        assertEquals(root.awayWindows, [away])
        assertEquals(workspace.mostRecentWindowRecursive, left)
        assertEquals(top.parent?.mostRecentWindowRecursive, top)
        assertEquals(left.appliedFrames.last?.width, 1235)
        for (i, window) in ([top] + bottom).enumerated() {
            let frame = try XCTUnwrap(window.appliedFrames.last)
            assertEquals(frame.minX, 1235)
            assertEquals(frame.width, 813)
            let virtual = try XCTUnwrap(window.lastAppliedLayoutVirtualRect)
            XCTAssertEqual(virtual.minY, 44 + CGFloat(i) * 1286 / 3, accuracy: 0.001)
            XCTAssertEqual(virtual.height, 1286 / 3, accuracy: 0.001)
            assertEquals(frame.minY, virtual.minY.rounded())
            assertEquals(frame.maxY, virtual.maxY.rounded())
        }
    }

    func testDraggingFromTheColumnAlsoFreesTheDivider() async throws {
        let (left, top, bottom) = try await constrainedColumn()
        check(top.focusWindow())
        top.axRect = Rect(topLeftX: 1235, topLeftY: 44, width: 813, height: 881)
        try await resizeWithMouse(top)
        XCTAssertTrue(finishMouseManipulation())
        try await focus.workspace.layoutWorkspace()
        assertEquals(left.appliedFrames.last?.width, 1235)
        assertEquals(bottom.map { $0.appliedFrames.last?.minX }, [1235, 1235])
        assertEquals(focus.workspace.mostRecentWindowRecursive, top)
    }

    func testBlockedDragPreservesTheSplitIfTheStackWouldNotFit() async throws {
        let (left, top, bottom) = try await constrainedColumn()
        top.observedMinSize = CGSize(width: 541, height: 500)
        left.axRect = Rect(topLeftX: 0, topLeftY: 44, width: 1235, height: 1286)
        try await resizeWithMouse(left)
        XCTAssertTrue(finishMouseManipulation())
        XCTAssertFalse(top.parent === bottom[0].parent)
        assertEquals(left.hWeight, 966)
        left.axRect.width = 916
        try await resizeWithMouse(left)
        XCTAssertTrue(finishMouseManipulation())
        try await focus.workspace.layoutWorkspace()
        assertEquals(left.appliedFrames.last?.width, 916)
        XCTAssertFalse(top.parent === bottom[0].parent)
    }

    func testReturningToTheOriginalEdgeCancelsTheBlockedDrag() async throws {
        let (left, top, bottom) = try await constrainedColumn()
        left.axRect = Rect(topLeftX: 0, topLeftY: 44, width: 1235, height: 1286)
        try await resizeWithMouse(left)
        left.axRect.width = 966
        try await resizeWithMouse(left)
        XCTAssertTrue(finishMouseManipulation())
        XCTAssertFalse(top.parent === bottom[0].parent)
        assertEquals(left.hWeight, 966)
    }

    func testAReservedTileKeepsItsRowWhenDragging() async throws {
        let (left, _, bottom) = try await constrainedColumn()
        let row = try XCTUnwrap(bottom[0].parent as? TilingContainer)
        let away = AwayWindow(id: 5, share: 0.25, after: [3])
        row.awayWindows = [away]
        left.axRect = Rect(topLeftX: 0, topLeftY: 44, width: 1235, height: 1286)
        try await resizeWithMouse(left)
        XCTAssertTrue(finishMouseManipulation())
        XCTAssertTrue(row.isBound)
        assertEquals(row.awayWindows, [away])
        assertEquals(left.hWeight, 966)
    }

    func testAStackMustFitWithItsGaps() async throws {
        config.gaps = Gaps(inner: .init(vertical: 40, horizontal: 0), outer: .zero)
        let (left, top, bottom) = try await constrainedColumn()
        left.axRect = Rect(topLeftX: 0, topLeftY: 44, width: 1235, height: 1286)
        try await resizeWithMouse(left)
        XCTAssertTrue(finishMouseManipulation())
        XCTAssertFalse(top.parent === bottom[0].parent)
        assertEquals(left.hWeight, 966)
    }

    func testDraggingDoesNotDismantleADeeperFiveWindowLayout() async throws {
        let (left, _, bottom) = try await constrainedColumn()
        let row = try XCTUnwrap(bottom[0].parent as? TilingContainer)
        let pair = TilingContainer.newVTiles(parent: row, adaptiveWeight: 541, index: INDEX_BIND_LAST)
        bottom[1].bind(to: pair, adaptiveWeight: 1, index: 0)
        LayoutTestWindow.new(id: 5, parent: pair).observedMinSize = CGSize(width: 541, height: 405)
        let root = focus.workspace.rootTilingContainer
        let original = root.layoutDescription
        left.axRect = Rect(topLeftX: 0, topLeftY: 44, width: 1235, height: 1286)
        try await resizeWithMouse(left)
        XCTAssertTrue(finishMouseManipulation())
        assertEquals(root.layoutDescription, original)
        assertEquals(left.hWeight, 966)
    }

    func testDraggingPastAHeightLimitCanMakeOneRow() async throws {
        let root = focus.workspace.rootTilingContainer
        root.changeOrientation(.v)
        let top = LayoutTestWindow.new(id: 1, parent: root)
        let row = TilingContainer.newHTiles(parent: root, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        LayoutTestWindow.new(id: 2, parent: row, adaptiveWeight: 1400)
        let column = TilingContainer.newVTiles(parent: row, adaptiveWeight: 520, index: INDEX_BIND_LAST)
        for id in [UInt32(3), 4] {
            LayoutTestWindow.new(id: id, parent: column).observedMinSize = CGSize(width: 520, height: 320)
        }
        try await focus.workspace.layoutWorkspace()
        assertEquals(top.singleAppliedFrame().height, 440)
        top.axRect = Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 700)
        try await resizeWithMouse(top)
        XCTAssertTrue(finishMouseManipulation())
        try await focus.workspace.layoutWorkspace()
        assertEquals(root.layoutDescription, .v_tiles([.window(1), .h_tiles([.window(2), .window(3), .window(4)])]))
        assertEquals(top.appliedFrames.last?.height, 700)
    }

    func testResizeInsideAnAccordionUsesOnlyTheSpaceInsideItsPadding() async throws {
        config.accordionPadding = 30
        let root = focus.workspace.rootTilingContainer
        root.layout = .accordion
        LayoutTestWindow.new(id: 1, parent: root)
        let row = TilingContainer.newHTiles(parent: root, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        let left = LayoutTestWindow.new(id: 2, parent: row)
        let right = LayoutTestWindow.new(id: 3, parent: row)
        right.observedMinSize = CGSize(width: 1000, height: 0)
        try await focus.workspace.layoutWorkspace()
        assertEquals(left.singleAppliedFrame().width, 890)

        assertEquals(try await parseCommand("resize --window-id 2 width -50").cmdOrDie.run(.defaultEnv, .emptyStdin).exitCode, 0)
        try await focus.workspace.layoutWorkspace()
        assertEquals(left.appliedFrames.last?.width, 840)
    }

    func testResizingInsideAConstrainedColumnUsesItsActualWidthAndGaps() async throws {
        config.gaps = Gaps(inner: .init(vertical: 0, horizontal: 10), outer: .zero)
        let root = focus.workspace.rootTilingContainer
        let left = LayoutTestWindow.new(id: 1, parent: root)
        let column = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        let top = LayoutTestWindow.new(id: 2, parent: column)
        _ = top.noteRefusedSize(asked: CGSize(width: 955, height: 540), got: CGSize(width: 1100, height: 540))
        let row = TilingContainer.newHTiles(parent: column, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        let a = LayoutTestWindow.new(id: 3, parent: row)
        let b = LayoutTestWindow.new(id: 4, parent: row)
        try await focus.workspace.layoutWorkspace()
        assertEquals(a.singleAppliedFrame().width, 545)

        // Two commands can run in one binding without an intervening layout.
        for _ in 0 ..< 2 {
            assertEquals(try await parseCommand("resize --window-id 3 width +25").cmdOrDie.run(.defaultEnv, .emptyStdin).exitCode, 0)
        }
        try await focus.workspace.layoutWorkspace()
        assertEquals(a.appliedFrames.last?.width, 595)
        assertEquals(b.appliedFrames.last?.width, 495)
        assertEquals(left.hWeight, 960) // an unedited ancestor retains its preferred proportions
    }

    func testOnlyTheRemainingSpaceIsTakenFromASiblingNearItsMinimum() async throws {
        let root = focus.workspace.rootTilingContainer
        root.changeOrientation(.v)
        let windows = (1 ... 3).map { LayoutTestWindow.new(id: UInt32($0), parent: root) }
        _ = windows[1].noteRefusedSize(asked: CGSize(width: 1920, height: 300), got: CGSize(width: 1920, height: 350))
        try await focus.workspace.layoutWorkspace()

        assertEquals(try await parseCommand("resize --window-id 1 height 420").cmdOrDie.run(.defaultEnv, .emptyStdin).exitCode, 0)
        assertEquals(windows.map { $0.vWeight }, [420, 350, 310])
    }

    func testDraggingBelowALearnedMinimumLowersIt() async throws {
        let workspace = focus.workspace
        let root = workspace.rootTilingContainer
        let windows = (0 ..< 2).map { LayoutTestWindow.new(id: UInt32($0), parent: root) }
        _ = windows[1].noteRefusedSize(asked: CGSize(width: 300, height: 1080), got: CGSize(width: 1200, height: 1080))
        try await workspace.layoutWorkspace()
        defer { currentlyManipulatedWithMouseWindowId = nil }

        windows[1].axRect = Rect(topLeftX: 1320, topLeftY: 0, width: 600, height: 1080)
        try await resizeWithMouse(windows[1])

        assertEquals(windows[1].observedMinSize, CGSize(width: 600, height: 0))
    }
}
