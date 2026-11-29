import AppKit
@testable import AppBundle
import XCTest

/// A locked Settings pane is `.disabled`, and a disabled Form, table or text editor drops the scroll
/// wheel. `settingsLocked` moves the scroll view under the pointer itself; this pins that it picks
/// the right one, moves it the right way and stops at the ends.
@MainActor
final class LockedPaneScrollTest: XCTestCase {
    private final class Flipped: NSView { override var isFlipped: Bool { true } }

    private func scrollView(frame: NSRect, documentHeight: CGFloat) -> NSScrollView {
        let scrollView = NSScrollView(frame: frame)
        scrollView.documentView = Flipped(frame: NSRect(x: 0, y: 0, width: frame.width, height: documentHeight))
        return scrollView
    }

    private func offset(_ scrollView: NSScrollView) -> CGFloat { scrollView.contentView.bounds.origin.y }

    func testAWheelDownMovesTheViewUnderThePointerAndStopsAtTheEnd() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        let pane = scrollView(frame: root.bounds, documentHeight: 1000)
        root.addSubview(pane)

        XCTAssertTrue(scrollOutermostView(in: root, at: NSPoint(x: 200, y: 200), deltaY: -120))
        XCTAssertEqual(offset(pane), 120)
        _ = scrollOutermostView(in: root, at: NSPoint(x: 200, y: 200), deltaY: -5000)
        XCTAssertEqual(offset(pane), 600, "stops at the bottom")
        _ = scrollOutermostView(in: root, at: NSPoint(x: 200, y: 200), deltaY: 5000)
        XCTAssertEqual(offset(pane), 0, "stops at the top")
    }

    func testTheOutermostViewWithMoreToShowWinsOverOneInsideIt() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        let pane = scrollView(frame: root.bounds, documentHeight: 1000)
        let editor = scrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 100), documentHeight: 500)
        pane.documentView?.addSubview(editor)
        root.addSubview(pane)

        _ = scrollOutermostView(in: root, at: NSPoint(x: 200, y: 350), deltaY: -50)
        XCTAssertEqual(offset(pane), 50)
        XCTAssertEqual(offset(editor), 0)
    }

    func testAViewWithNothingMoreToShowIsSkippedForTheOneInsideIt() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        let pane = scrollView(frame: root.bounds, documentHeight: 400)
        let table = scrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 200), documentHeight: 900)
        pane.documentView?.addSubview(table)
        root.addSubview(pane)

        XCTAssertTrue(scrollOutermostView(in: root, at: NSPoint(x: 100, y: 300), deltaY: -40))
        XCTAssertEqual(offset(table), 40)
        XCTAssertEqual(offset(pane), 0)
    }

    func testNothingToScrollLetsTheEventGoOn() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        root.addSubview(scrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 200), documentHeight: 900))
        XCTAssertFalse(scrollOutermostView(in: root, at: NSPoint(x: 300, y: 300), deltaY: -40), "the pointer is outside it")
        let short = NSView(frame: root.bounds)
        short.addSubview(scrollView(frame: short.bounds, documentHeight: 300))
        XCTAssertFalse(scrollOutermostView(in: short, at: NSPoint(x: 100, y: 100), deltaY: -40), "it has no more to show")
    }

    /// The window's minimum size is its content's, measured at zero width, and a banner's text wraps
    /// without limit: without this frame a banner made the window taller than the screen.
    func testTheWindowContentKeepsAMinimumWidthForItsBanners() throws {
        let source = try String(
            contentsOf: projectRoot.appending(path: "Sources/AppBundle/ui/ConfigurationWindow.swift"),
            encoding: .utf8,
        )
        let body = try XCTUnwrap(source.range(of: "public var body: some View {").map { source[$0.upperBound...] })
        let end = try XCTUnwrap(body.range(of: "private var tabs: some View"))
        XCTAssertTrue(body[..<end.lowerBound].contains(".frame(minWidth: 780)"), "the banner stack lost its minimum width")
    }
}
