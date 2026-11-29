@testable import AppBundle
import Common
import XCTest

/// The format variables and the subscribe events are public contracts, and their pages are the only place a user
/// learns them. `CliSurfaceTest` ties each command to a page. These tie each variable and event to its row, both
/// ways: a new case with no row is invisible, and a row with no case documents what does not exist.
final class DocParityTest: XCTestCase {
    private func doc(_ path: String) throws -> String {
        try String(contentsOf: projectRoot.appending(path: "docs/\(path)"), encoding: .utf8)
    }

    func testEveryFormatVariableHasARowOnItsPage() throws {
        let pages: [(String, [String])] = [
            ("util/format-vars-window.adoc", FormatVar.WindowFormatVar.allCases.map(\.rawValue)),
            ("util/format-vars-workspace.adoc", FormatVar.WorkspaceFormatVar.allCases.map(\.rawValue)),
            ("util/format-vars-app.adoc", FormatVar.AppFormatVar.allCases.map(\.rawValue)),
            ("util/format-vars-monitor.adoc", FormatVar.MonitorFormatVar.allCases.map(\.rawValue)),
            ("util/format-vars-special.adoc", PlainInterVar.allCases.map(\.rawValue)),
        ]
        for (page, cases) in pages {
            let rows = try doc(page).matches(of: /(?m)^%\{([a-z-]+)\}::/).map { String($0.1) }
            XCTAssertEqual(rows.sorted(), cases.sorted(), page)
        }
    }

    func testEverySubscribeEventHasARowOnItsPage() throws {
        let page = try doc("aerospork-subscribe.adoc")
        let rows = page.matches(of: /(?m)^`([a-z-]+)`::/).map { String($0.1) }
        XCTAssertEqual(rows.sorted(), (SubscribeEvent.allCases.map(\.rawValue) + ["snapshot"]).sorted())
        // And in the list of what `<event>...` takes.
        let arguments = try XCTUnwrap(page.firstMatch(of: /(?m)^The events to print: (.*)$/)).1
        let listed = arguments.matches(of: /`([a-z-]+)`/).map { String($0.1) }
        XCTAssertEqual(listed.sorted(), SubscribeEvent.allCases.map(\.rawValue).sorted())
    }
}
