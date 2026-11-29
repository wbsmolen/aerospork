@testable import AppBundle
import Common
import XCTest

/// Verbose tracing took `launchctl setenv` and a restart that had to wait for the old copy to exit.
/// `debug-log` switches the same gate in the running app, and the gate still costs nothing while off.
@MainActor
final class DebugLogCommandTest: XCTestCase {
    func testDebugLogSwitchesTheTraceWithNoRestart() async throws {
        let before = isDebugLoggingEnabled
        defer { isDebugLoggingEnabled = before }
        var evaluated = 0

        assertEquals(try await parseCommand("debug-log on").cmdOrDie.run(.defaultEnv, .emptyStdin).exitCode, 0)
        XCTAssertTrue(isDebugLoggingEnabled)
        debugLog({ evaluated += 1; return "traced" }())
        assertEquals(evaluated, 1)

        assertEquals(try await parseCommand("debug-log toggle").cmdOrDie.run(.defaultEnv, .emptyStdin).exitCode, 0)
        XCTAssertFalse(isDebugLoggingEnabled)
        debugLog({ evaluated += 1; return "not traced" }())
        assertEquals(evaluated, 1, additionalMsg: "the message is built while the trace is off")

        _ = try await parseCommand("debug-log on").cmdOrDie.run(.defaultEnv, .emptyStdin)
        _ = try await parseCommand("debug-log off").cmdOrDie.run(.defaultEnv, .emptyStdin)
        XCTAssertFalse(isDebugLoggingEnabled)
    }

    func testDebugLogNeedsAState() {
        XCTAssertNotNil(parseCommand("debug-log").errorOrNil)
        XCTAssertNotNil(parseCommand("debug-log loud").errorOrNil)
    }
}
