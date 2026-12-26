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

    func testResizeStartsAtTheVisibleSplitWhenTwoNestedWindowsAreAtTheirMinimum() async throws {
        let screen = Rect(topLeftX: 0, topLeftY: 0, width: 2048, height: 1330)
        let visible = Rect(topLeftX: 0, topLeftY: 44, width: 2048, height: 1286)
        testMonitors = [MonitorImpl(monitorAppKitNsScreenScreensId: 1, name: "Test", rect: screen, visibleRect: visible)]
        let workspace = focus.workspace
        let root = workspace.rootTilingContainer
        let left = LayoutTestWindow.new(id: 1, parent: root, adaptiveWeight: 1388)
        let right = TilingContainer.newVTiles(parent: root, adaptiveWeight: 660, index: INDEX_BIND_LAST)
        let top = LayoutTestWindow.new(id: 2, parent: right)
        let row = TilingContainer.newHTiles(parent: right, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        let bottom = [LayoutTestWindow.new(id: 3, parent: row, adaptiveWeight: 1081), LayoutTestWindow.new(id: 4, parent: row)]
        for window in bottom {
            _ = window.noteRefusedSize(asked: CGSize(width: 330, height: 643), got: CGSize(width: 541, height: 643))
        }
        try await workspace.layoutWorkspace()
        assertEquals(left.singleAppliedFrame().width, 966)
        assertEquals(bottom.map { $0.singleAppliedFrame().width }, [541, 541])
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
