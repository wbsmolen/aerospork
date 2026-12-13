@testable import AppBundle
import AppKit
import XCTest

/// Reduced from real AX captures. Keep only inputs the classifier reads. A missing attribute
/// can give a different answer from an explicit false, especially for buttons and focus.
final class AxWindowKindTest: XCTestCase {
    private struct Buttons {
        var close: Bool? = true
        var fullscreen: Bool? = true
        var zoom: Bool? = true
        var minimize: Bool? = true

        static let absent = Buttons(close: nil, fullscreen: nil, zoom: nil, minimize: nil)
    }

    private func check(
        _ bundleId: String?,
        _ kind: AxUiElementWindowType,
        dialog: Bool,
        subrole: String? = "AXStandardWindow",
        buttons: Buttons = Buttons(),
        title: String? = "Example",
        focused: Bool? = false,
        main: Bool? = true,
        appFocusesWindow: Bool = true,
        identifier: String? = nil,
        line: UInt = #line,
    ) {
        func button(_ enabled: Bool?) -> FakeAxElement? {
            enabled.map { FakeAxElement(attributes: [kAXEnabledAttribute: NSNumber(value: $0)]) }
        }
        let attributes: [String: AnyObject?] = [
            kAXSubroleAttribute: subrole as NSString?,
            kAXIdentifierAttribute: identifier as NSString?,
            kAXTitleAttribute: title as NSString?,
            kAXFocusedAttribute: focused.map(NSNumber.init(value:)),
            kAXMainAttribute: main.map(NSNumber.init(value:)),
            kAXCloseButtonAttribute: button(buttons.close),
            kAXFullScreenButtonAttribute: button(buttons.fullscreen),
            kAXZoomButtonAttribute: button(buttons.zoom),
            kAXMinimizeButtonAttribute: button(buttons.minimize),
        ]
        let window = FakeAxElement(attributes: attributes.compactMapValues { $0 })
        let app = FakeAxElement(attributes: [kAXFocusedWindowAttribute: appFocusesWindow ? window : FakeAxElement(windowId: 2)])
        let label = bundleId ?? "No bundle ID"
        XCTAssertEqual(window.getWindowType(axApp: app, appBundleId: bundleId), kind, label, line: line)
        // debug-windows also reports this independently, including for popups.
        XCTAssertEqual(window.isDialogHeuristic(appBundleId: bundleId), dialog, label, line: line)
    }

    func testStandardWindows() {
        for bundleId in [
            "com.apple.mail", "com.google.Chrome", "com.apple.finder",
            "com.jetbrains.intellij", "org.yanex.marta", "com.apple.Safari",
            "com.spotify.client", "com.tdesktop.Telegram", "com.apple.Terminal",
            "com.microsoft.VSCode", "com.apple.dt.Xcode",
        ] {
            check(bundleId, .window, dialog: false)
        }
        // Alacritty with decorations disabled.
        check("org.alacritty", .window, dialog: false, focused: true, appFocusesWindow: false)
        // mpv reported a placeholder bundle ID in both modes.
        check("NULL-APP-BUNDLE-ID", .window, dialog: false, focused: true)
        check("com.sublimetext.4", .window, dialog: false, focused: true)
    }

    func testDialogs() {
        // About This Mac.
        check("com.apple.SystemProfiler", .dialog, dialog: true, buttons: .init(fullscreen: nil, zoom: false, minimize: false), title: "")
        // New device confirmation.
        check("com.apple.FollowUpUI", .dialog, dialog: true, buttons: .absent, title: "", focused: true)
        check("com.apple.archiveutility", .dialog, dialog: true, buttons: .init(close: false, fullscreen: nil), focused: true)
        check("com.apple.calculator", .dialog, dialog: true, buttons: .init(fullscreen: nil, zoom: false))
        // Choose 1.5.0 reported no bundle ID.
        check(nil, .dialog, dialog: true, buttons: .absent, title: "")
        // Chrome picture in picture.
        check("com.google.Chrome", .dialog, dialog: true, buttons: .absent)
        check("com.apple.finder", .dialog, dialog: true, subrole: "Quick Look", buttons: .init(fullscreen: nil, minimize: nil), main: false)
        // IntelliJ file picker and rebase dialog.
        check("com.jetbrains.intellij", .dialog, dialog: true, subrole: "AXDialog", buttons: .absent)
        check("com.jetbrains.intellij", .dialog, dialog: true, buttons: .init(fullscreen: nil, minimize: false))
        check("com.jetbrains.toolbox", .dialog, dialog: true, buttons: .absent)
        check("com.apple.systempreferences", .dialog, dialog: true, buttons: .init(fullscreen: nil), title: "")
        // Telegram image viewer.
        check("com.tdesktop.Telegram", .dialog, dialog: true, subrole: "AXDialog", buttons: .absent, focused: true, main: false)
        // VLC with and without a video.
        check("org.videolan.vlc", .dialog, dialog: true, buttons: .init(fullscreen: nil))
        check("org.videolan.vlc", .dialog, dialog: true, buttons: .init(fullscreen: nil), focused: true)
        // Xcode installing system components.
        check("com.apple.dt.Xcode", .dialog, dialog: true, subrole: "AXDialog", buttons: .absent, focused: true)
    }

    func testPopups() {
        // Chrome share picker, Find, extensions and sharing indicator.
        check("com.google.Chrome", .popup, dialog: true, subrole: "AXUnknown", buttons: .absent, main: false)
        check("com.google.Chrome", .popup, dialog: true, subrole: "AXUnknown", buttons: .absent, title: "", main: false)
        check("com.google.Chrome", .popup, dialog: true, subrole: "AXUnknown", buttons: .absent, main: false, appFocusesWindow: false)
        // IntelliJ background tasks, quick documentation and context menu.
        check("com.jetbrains.intellij", .popup, dialog: true, subrole: "AXUnknown", buttons: .absent, title: "", main: false)
        check("com.jetbrains.intellij", .popup, dialog: true, subrole: "AXUnknown", buttons: .absent, title: "", main: false, appFocusesWindow: false)
        // Caps Lock indicator in Safari and TextEdit.
        check("com.apple.Safari", .popup, dialog: true, subrole: "AXDialog", buttons: .absent, title: "", main: false, appFocusesWindow: false)
        check("com.apple.TextEdit", .popup, dialog: true, subrole: "AXDialog", buttons: .absent, title: "", main: false, appFocusesWindow: false)
        // Screen sharing indicator.
        check("com.sublimetext.4", .popup, dialog: true, subrole: "AXDialog", buttons: .absent, title: "Window", main: false, appFocusesWindow: false)
        // mpv in fullscreen.
        check("NULL-APP-BUNDLE-ID", .popup, dialog: true, subrole: "AXUnknown", buttons: .absent, focused: true)
        check("com.raycast.macos", .popup, dialog: true, subrole: "AXSystemDialog", buttons: .absent, title: "")
        // Safari sign-in popup.
        check("com.apple.Safari", .popup, dialog: true, subrole: nil, buttons: .absent, title: nil, main: nil, appFocusesWindow: false)
        // Control Center during screen sharing.
        check("com.apple.controlcenter", .popup, dialog: true, subrole: nil, buttons: .absent, title: nil, focused: nil, main: nil, appFocusesWindow: false)
        check("org.videolan.vlc", .popup, dialog: true, subrole: "AXUnknown", buttons: .absent, title: "", focused: true)
        // Xcode build notification.
        check("com.apple.dt.Xcode", .popup, dialog: true, subrole: "AXSystemDialog", buttons: .absent, main: false, appFocusesWindow: false)
    }

    func testFirefox() {
        // Extensions, hover tooltips and the screen sharing picker.
        check("org.mozilla.firefox", .popup, dialog: true, subrole: "AXUnknown", buttons: .absent, title: "", main: false, appFocusesWindow: false)
        check("org.mozilla.firefox", .popup, dialog: true, subrole: "AXUnknown", buttons: .absent, main: false, appFocusesWindow: false)
        // Non-native fullscreen.
        check("org.mozilla.firefox", .dialog, dialog: true, subrole: "AXUnknown", buttons: .absent)
        // Known false positive. A sibling in fullscreen disables the minimize button.
        check("org.mozilla.firefox", .dialog, dialog: true, buttons: .init(minimize: false), focused: true)
        // Browser and sign-in windows.
        check("org.mozilla.firefox", .window, dialog: false)
        // Picture in picture.
        check("org.mozilla.firefox", .dialog, dialog: true, buttons: .init(minimize: false))
        // Transient windows and the sharing indicator when presenting a window in Meet.
        check("org.mozilla.firefox", .popup, dialog: true, subrole: nil, buttons: .absent, title: nil, focused: nil, main: nil, appFocusesWindow: false)
        check("org.mozilla.firefox", .popup, dialog: true, subrole: "AXDialog", buttons: .absent, main: false, appFocusesWindow: false)
        check("org.mozilla.firefox", .popup, dialog: true, subrole: "AXDialog", buttons: .absent, title: "Window", main: false, appFocusesWindow: false)
    }

    func testGhostty() {
        // About Ghostty.
        check("com.mitchellh.ghostty", .dialog, dialog: true, buttons: .init(fullscreen: nil, zoom: false, minimize: false), title: "")
        // Updater and windows with decorations disabled.
        check("com.mitchellh.ghostty", .window, dialog: false, buttons: .absent)
        // Configuration error.
        check("com.mitchellh.ghostty", .dialog, dialog: true, buttons: .init(fullscreen: nil))
        check("com.mitchellh.ghostty", .window, dialog: false)
    }

    func testQutebrowser() {
        // The context menu and an undecorated window both report AXDialog.
        check("org.qutebrowser.qutebrowser", .popup, dialog: false, subrole: "AXDialog", buttons: .absent, title: "", main: false, appFocusesWindow: false)
        check("org.qutebrowser.qutebrowser", .window, dialog: false, subrole: "AXDialog", buttons: .absent, main: false)
        check("org.qutebrowser.qutebrowser", .window, dialog: false)
    }

    func testQuickTerminalIsManagedByGhostty() {
        check("com.mitchellh.ghostty", .popup, dialog: false, identifier: "com.mitchellh.ghostty.quickTerminal")
    }

    func testAppFocusCanDistinguishAnUntitledDialogFromAPopup() {
        for id in ["org.mozilla.firefox", "com.example.app"] {
            check(id, .dialog, dialog: true, subrole: "AXDialog", buttons: .absent, title: "", main: false)
            check(id, .popup, dialog: true, subrole: "AXDialog", buttons: .absent, title: "", main: false, appFocusesWindow: false)
        }
    }
}
