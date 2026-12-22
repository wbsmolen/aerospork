@testable import AppBundle
import Common

final class TestApp: AbstractApp {
    let pid: Int32
    let bundleId: String?
    let name: String?
    let execPath: String? = nil
    let bundlePath: String? = nil
    @MainActor
    static let shared = TestApp(pid: 0, bundleId: "com.bsmolen.aerospork.test-app")
    /// A second app, for focus that moves between apps.
    @MainActor
    static let other = TestApp(pid: 1, bundleId: "com.bsmolen.aerospork.other-test-app")

    private init(pid: Int32, bundleId: String) {
        self.pid = pid
        self.bundleId = bundleId
        self.name = bundleId
    }

    var _windows: [Window] = []
    var windows: [Window] {
        get { _windows }
        set {
            if let focusedWindow {
                check(newValue.contains(focusedWindow))
            }
            _windows = newValue
        }
    }
    private var _focusedWindow: Window? = nil
    var focusedWindow: Window? {
        get { _focusedWindow }
        set {
            if let window = newValue {
                check(windows.contains(window))
            }
            _focusedWindow = newValue
        }
    }
    /// Fail the focused-window read the way an app that misses `axMessagingTimeout` does.
    @MainActor var focusedWindowReadTimesOut = false
    /// Name a window AeroSpork does not have, the way `MacApp` does when registration fails.
    @MainActor var focusedWindowIsUnregistered = false
    /// On a real app, each read is an AX round trip.
    @MainActor var focusedWindowReads = 0
    @MainActor func getFocusedWindow() throws -> Window? {
        focusedWindowReads += 1
        if focusedWindowReadTimesOut { throw NativeFocusUnknown() }
        if focusedWindowIsUnregistered { throw NativeFocusUnregistered() }
        return _focusedWindow
    }
}
