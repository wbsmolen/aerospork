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
            // AeroSpork's own Settings window, which `MacApp.getOrRegister` never takes.
            if NSApp.isActive, NSApp.keyWindow != nil { throw NativeFocusUnregistered() }
            guard let front = NSWorkspace.shared.frontmostApplication else { return nil }
            let app = try await MacApp.getOrRegister(front)
            if app == nil, MacApp.failedPids[front.processIdentifier] != nil { throw NativeFocusUnregistered() }
            return app
        }
    }
}

/// The frontmost app did not answer the focused-window read inside `axMessagingTimeout`.
///
/// Not the same answer as `nil`, "no focused window". See `syncFocusFromMacOs`.
struct NativeFocusUnknown: Error {}

/// macOS named a focused window that AeroSpork does not have: its own Settings window, one that waits for the
/// mouse button to come up, or one whose registration, or whose app's, failed.
struct NativeFocusUnregistered: Error {}

/// Whether the last answered read said so. The keyboard is then in a window the user chose, so AeroSpork must not
/// pick another one to give it to (#97).
@MainActor private(set) var nativeFocusIsUnregistered = false

/// The user types in a window that `focus` cannot name: one we don't have, a popup, or one of an app that came to
/// the front and does not answer.
@MainActor private var keyboardIsElsewhere = false

/// Whether `focus` would name another window than the one the user types in. Not while macOS carries out a focus
/// request of ours.
@MainActor var focusedWindowIsBehindAnother: Bool { keyboardIsElsewhere && !nativeFocusIsPending }

@MainActor func resetNativeFocusReadForTests() {
    nativeFocusIsUnregistered = false
    keyboardIsElsewhere = false
}

/// Nil also for a window AeroSpork does not have.
@MainActor
func getNativeFocusedWindow() async throws -> Window? {
    do {
        return try await focusedApp?.getFocusedWindow()
    } catch is NativeFocusUnregistered {
        return nil
    }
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
    var app: (any AbstractApp)? = nil
    do {
        app = try await focusedApp
        nativeFocused = try await app?.getFocusedWindow() ?? app.flatMap(windowBehindFullscreen)
        nativeFocusIsUnregistered = false
    } catch is NativeFocusUnknown {
        debugLog("focused-window read went unanswered; keeping the model's focus as it is")
        if app?.pid != focus.windowOrNil?.app.pid { keyboardIsElsewhere = true }
        return
    } catch is NativeFocusUnregistered {
        nativeFocused = nil
        nativeFocusIsUnregistered = true
    }
    if let nativeFocused { try await debugWindowsIfRecording(nativeFocused) }
    switch scratchpadFocus(for: nativeFocused) {
        case .nothing: break
        case .show: try await nativeFocused?.showFromScratchpad(on: focus.workspace) // then the adopt below can focus it
        case .focusBack(let window): window.nativeFocus()
    }
    updateFocusCache(nativeFocused, reportingApp: nativeFocusIsUnregistered ? nil : app)
    keyboardIsElsewhere = nativeFocusIsUnregistered || nativeFocused?.parent is MacosPopupWindowsContainer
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
