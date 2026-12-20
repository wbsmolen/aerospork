import AppKit
import Common

@MainActor
var appForTests: (any AbstractApp)? = nil

@MainActor
private var focusedApp: (any AbstractApp)? {
    get async throws {
        if isUnitTest {
            return appForTests
        } else {
            check(appForTests == nil)
            return try await NSWorkspace.shared.frontmostApplication.flatMapAsyncMainActor(MacApp.getOrRegister)
        }
    }
}

/// The frontmost app did not answer the focused-window read inside `axMessagingTimeout`.
///
/// Not the same answer as `nil`, "no focused window". See `syncFocusFromMacOs`.
struct NativeFocusUnknown: Error {}

@MainActor
func getNativeFocusedWindow() async throws -> Window? {
    try await focusedApp?.getFocusedWindow()
}

/// Takes macOS's focused window into the model -- unless the app did not answer.
///
/// An unanswered read tells us nothing, so it must leave `updateFocusCache` untouched: passing it on
/// as `nil` recorded "macOS has no focused window" and expired any in-flight focus request, and the
/// app's next answer -- still naming the window it had before a workspace switch -- then counted as
/// macOS changing its mind and bounced the user back. Busy Chromium and Electron apps are the ones
/// that miss the timeout, which is issue #39's population exactly.
@MainActor
func syncFocusFromMacOs() async throws {
    let nativeFocused: Window?
    do {
        let app = try await focusedApp
        nativeFocused = try await app?.getFocusedWindow() ?? app.flatMap(windowBehindFullscreen)
    } catch is NativeFocusUnknown {
        debugLog("focused-window read went unanswered; keeping the model's focus as it is")
        return
    }
    if let nativeFocused { try await debugWindowsIfRecording(nativeFocused) }
    switch scratchpadFocus(for: nativeFocused) {
        case .nothing: break
        case .show: try await nativeFocused?.showFromScratchpad(on: focus.workspace) // then the adopt below can focus it
        case .focusBack(let window): window.nativeFocus()
    }
    updateFocusCache(nativeFocused)
    debugLog("FOCUS: native \(nativeFocused?.windowId ?? 0), model \(focusedWindowId ?? 0)")
}

/// macOS can report no focused window for an app behind another app's native fullscreen window (#82).
@MainActor
private func windowBehindFullscreen(of app: any AbstractApp) -> Window? {
    let current = focus
    guard current.windowOrNil?.app !== app else { return nil }
    let candidates = Workspace.visible.compactMap { workspace -> Window? in
        guard let fullscreen = workspace.children.first(where: { $0 is MacosFullscreenWindowsContainer }),
              fullscreen.mostRecentWindowRecursive(where: { $0.app !== app }) != nil else { return nil }
        return workspace.mostRecentWindowRecursive { $0.app === app && ($0.parent is TilingContainer || $0.isFloating) }
    }
    // MRU is local to a workspace. Never let dictionary order choose between displays.
    guard let window = candidates.first(where: { $0.nodeWorkspace === current.workspace }) ?? candidates.singleOrNil() else { return nil }
    debugLog("FOCUS: \(app.bundleId ?? "?") has no focused window; window \(window.windowId) is behind a fullscreen window")
    return window
}
