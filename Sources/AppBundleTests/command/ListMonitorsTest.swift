@testable import AppBundle
import Common
import XCTest

final class ListMonitorsTest: XCTestCase {
    func testParseListMonitorsCommand() {
        testParseCommandSucc("list-monitors", ListMonitorsCmdArgs(rawArgs: []))
        testParseCommandSucc("list-monitors --focused", ListMonitorsCmdArgs(rawArgs: []).copy(\.focused, true))
        testParseCommandSucc("list-monitors --count", ListMonitorsCmdArgs(rawArgs: []).copy(\.outputOnlyCount, true))
        assertEquals(parseCommand("list-monitors --format %{monitor-id} --count").errorOrNil, "ERROR: Conflicting options: --count, --format")
    }

    /// The only key that pins a DisplayLink panel, on its own: no need to cut it out of `%{monitor-fingerprint}`.
    @MainActor
    func testMonitorUuid() throws {
        let rect = Rect(topLeftX: 0, topLeftY: 0, width: 100, height: 100)
        let pinned = MonitorImpl(monitorAppKitNsScreenScreensId: 1, name: "a", rect: rect, visibleRect: rect,
                                 fingerprint: MonitorFingerprint(displayUUID: "37D8832A-2D66-02CA-B9F7-8F30A301B230"))
        let bare = MonitorImpl(monitorAppKitNsScreenScreensId: 2, name: "b", rect: rect, visibleRect: rect)
        let objs = [AeroObj.monitor(pinned), AeroObj.monitor(bare)]
        assertEquals(objs.format([.interVar("monitor-uuid")]), .success(["37D8832A-2D66-02CA-B9F7-8F30A301B230", ""]))
        let json = try XCTUnwrap(objs.formatToJson([.interVar("monitor-uuid")], ignoreRightPaddingVar: false).getOrNil())
        assertEquals(json.filter { !$0.isWhitespace }, #"[{"monitor-uuid":"37D8832A-2D66-02CA-B9F7-8F30A301B230"},{"monitor-uuid":""}]"#)
    }
}
