import Common
import SwiftUI

public struct ConfigurationWindow: View {
    @StateObject private var viewModel = ConfigurationViewModel()
    /// Apple recommends restoring the last pane in a multi-pane Settings window. A stable string
    /// rather than an enum-backed integer keeps the preference readable and survives reordering.
    @AppStorage(Self.selectedPaneKey) private var selectedPaneID = SettingsPane.general.rawValue
    /// The menu's "Show config error…" writes this default to land on Raw TOML; `@AppStorage` observes it.
    static let selectedPaneKey = "settings.selectedPane"

    public init() {}

    enum SettingsPane: String, CaseIterable, Identifiable {
        case general, gaps, keys, monitors, events, windowRules, rawToml

        var id: String { rawValue }

        var title: String {
            switch self {
                case .general: "General"
                case .gaps: "Gaps"
                case .keys: "Keys"
                case .monitors: "Monitors"
                case .events: "Events"
                case .windowRules: "Window Rules"
                case .rawToml: "Raw TOML"
            }
        }

        var symbol: String {
            switch self {
                case .general: "gearshape"
                // "square.resize" is SF Symbols 5 (macOS 14); this app targets 13, where it renders blank.
                case .gaps: "rectangle.split.3x3"
                case .keys: "keyboard"
                case .monitors: "display.2"
                case .events: "bolt"
                case .windowRules: "macwindow.badge.plus"
                case .rawToml: "doc.plaintext"
            }
        }
    }

    private var selectedPane: SettingsPane { SettingsPane(rawValue: selectedPaneID) ?? .general }

    /// Upstream's config, offered for import while AeroSpork has none of its own.
    @State private var upstreamConfig: URL?

    private func importConfig(from source: URL) {
        let imported = userConfigTargetUrl().flatMap { importUpstreamConfig(from: source, to: $0) }
        if case .failure(let reason) = imported {
            viewModel.errorMessage = "The config was not imported. \(reason)"
            return
        }
        upstreamConfig = nil
        _ = reloadConfig()
        Task { await viewModel.loadConfiguration() }
    }

    public var body: some View {
        VStack(spacing: 0) {
            // The startup error dialog is modal-and-gone. Without a persistent banner, an app
            // running the bundled default keymap looks exactly like one running the user's config.
            if isRunningFallbackDefaults {
                Banner(Self.fallbackBanner(configLoadFailure ?? ""), kind: .error, action: configFailureIsInTheText ? showInRawToml : nil)
            } else if !configWarnings.isEmpty {
                Banner(configWarnings.joined(separator: "\n"), kind: .warning)
            }
            // A migrating user's first launch runs the default keymap with their config right there.
            // Here and not in the menu: the menu is a remote control, and this is a one-time edit of
            // the config, which is what Settings is for.
            if let upstreamConfig {
                Banner(upstreamImportBanner(upstreamConfig), kind: .warning, action: ("Import config", { importConfig(from: upstreamConfig) }))
            }
            if viewModel.hasPendingRawEdits, selectedPane != .rawToml {
                Banner(Self.pendingRawEditsBanner, kind: .warning, action: ("Go to Raw TOML", { selectedPaneID = SettingsPane.rawToml.rawValue }))
            }
            tabs
        }
        // The window's minimum size is the content's, which SwiftUI measures at zero width. A banner's
        // text wraps without limit, so at zero width it stood one letter per line, and the window
        // grew past the bottom of the screen whenever one showed. Measure it at the narrowest the
        // window can be instead.
        .frame(minWidth: 780)
    }

    private var tabs: some View {
        TabView(selection: $selectedPaneID) {
            GeneralSettingsTab(viewModel: viewModel)
                .settingsLocked(viewModel.hasPendingRawEdits)
                .tabItem { paneLabel(.general) }
                .tag(SettingsPane.general.rawValue)

            GapsSettingsTab(viewModel: viewModel)
                .settingsLocked(viewModel.hasPendingRawEdits)
                .tabItem { paneLabel(.gaps) }
                .tag(SettingsPane.gaps.rawValue)

            KeyBindingsTab(viewModel: viewModel)
                .settingsLocked(viewModel.hasPendingRawEdits)
                .tabItem { paneLabel(.keys) }
                .tag(SettingsPane.keys.rawValue)

            WorkspacesMonitorsTab(viewModel: viewModel)
                .settingsLocked(viewModel.hasPendingRawEdits)
                .tabItem { paneLabel(.monitors) }
                .tag(SettingsPane.monitors.rawValue)

            CallbacksTab(viewModel: viewModel)
                .settingsLocked(viewModel.hasPendingRawEdits)
                .tabItem { paneLabel(.events) }
                .tag(SettingsPane.events.rawValue)

            WindowRulesTab(viewModel: viewModel)
                .settingsLocked(viewModel.hasPendingRawEdits)
                .tabItem { paneLabel(.windowRules) }
                .tag(SettingsPane.windowRules.rawValue)

            RawTomlTab(viewModel: viewModel)
                .tabItem { paneLabel(.rawToml) }
                .tag(SettingsPane.rawToml.rawValue)
        }
        .navigationTitle(selectedPane.title)
        // Wide enough that the Window Rules split view has room for a table AND a form; tall enough
        // that a grouped Form shows more than two sections before it starts scrolling.
        .frame(minWidth: 780, idealWidth: 880, minHeight: 520, idealHeight: 620)
        // `.windowResizability(.contentMinSize)` on the scene is not enough: a `Settings` scene
        // window ships without `.resizable` in its styleMask (verified: AXSize not settable), so
        // the minimums above were theoretical. The styleMask is the ground truth; set it there.
        .background(ResizableWindowEnforcer(minSize: NSSize(width: 780, height: 520)))
        // Structured panes apply live (debounced), so there is no Save button -- that is the macOS
        // convention, and it is only safe because an untouched section is never rewritten. The Raw
        // TOML tab has its own explicit Apply, since half-typed TOML is invalid most of the time.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // On every pane, Raw TOML included. Its inline status shows only the parse diagnostic of
            // the buffer; a failed Apply or Restore, or the changed-on-disk conflict, shows only here.
            if let error = viewModel.errorMessage {
                Banner(error, kind: .error, action: recovery(for: error), dividerEdge: .top)
            }
        }
        .task {
            upstreamConfig = upstreamConfigToImport(found: searchUserConfig())
            await viewModel.loadConfiguration()
        }
        .onAppear {
            // A removed or corrupt stored value must never leave TabView with no selected pane.
            if SettingsPane(rawValue: selectedPaneID) == nil { selectedPaneID = SettingsPane.general.rawValue }
        }
        // Flushed, not cancelled: closing the window inside the 600ms debounce used to drop the last edit.
        .onDisappear { Task { await viewModel.flushPendingAutoSave() } }
    }

    /// A structured save refuses while Raw TOML has unapplied edits, and the next Apply reloads every
    /// pane from the raw text, so an edit made here meanwhile would be lost. The panes lock instead.
    /// On each pane, not the `TabView`, which would lock the toolbar and the way back to Raw TOML.
    static let pendingRawEditsBanner = "Raw TOML has edits you have not applied, so the other panes are locked. Apply or revert them in Raw TOML."

    /// Only a parse error is in text Raw TOML can show. Two configs, or one that can't be read, are
    /// fixed outside Settings, and the failure below names the files.
    static func fallbackBanner(_ failure: String) -> String {
        let reload = "then run aerospork reload-config if it does not reload by itself."
        let recovery = if failure.hasPrefix(configParseFailurePrefix) {
            "Fix the error in Raw TOML or your editor; the config reloads by itself."
        } else if failure.hasPrefix(ambiguousConfigFailurePrefix) {
            "AeroSpork reads one config and found several: remove or rename all but one in Finder, \(reload)"
        } else {
            "Settings can't open the file below: fix it in Finder or your editor, \(reload)"
        }
        return "Your config was not loaded, so AeroSpork is running built-in defaults. \(recovery)\n\(failure)"
    }

    /// Raw TOML holds the file that failed to load, with the parser's error on it. None on that pane.
    private var showInRawToml: (title: String, run: () -> Void)? {
        guard selectedPane != .rawToml else { return nil }
        return ("Show in Raw TOML", { selectedPaneID = SettingsPane.rawToml.rawValue })
    }

    /// The conflict's recovery works on every pane. It discards the edits, so its title says so.
    private func recovery(for error: String) -> (title: String, run: () -> Void)? {
        guard error == ConfigurationViewModel.diskConflictMessage else { return nil }
        return ("Discard edits and load from disk", { viewModel.revertChanges() })
    }

    private func paneLabel(_ pane: SettingsPane) -> some View {
        Label(pane.title, systemImage: pane.symbol)
    }
}

/// Makes the hosting window user-resizable. Invisible; sits in the window's view hierarchy only to
/// reach the `NSWindow`, because a SwiftUI `Settings` scene ignores `windowResizability` at the
/// styleMask level and an overflowing pane in a fixed window is unrecoverable. Re-applied on every
/// update in case SwiftUI re-asserts the mask on a pane switch.
private struct ResizableWindowEnforcer: NSViewRepresentable {
    let minSize: NSSize

    final class EnforcerView: NSView {
        var minSize = NSSize.zero
        private var observer: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            enforce()
            // A first open lands here after `openSettingsWindow` has already returned, so this is where
            // a new settings window is put in front.
            if settingsWindow !== window {
                settingsWindow = window
                bringSettingsWindowForward()
            }
            // The scene re-asserts its own styleMask after this view lands in the window, so a
            // one-shot insert is silently undone. Watching window updates and re-inserting only
            // when the bit is missing wins that fight without churning the mask every pass.
            if observer == nil {
                observer = NotificationCenter.default.addObserver(
                    forName: NSWindow.didUpdateNotification,
                    object: window,
                    queue: .main,
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.enforceIfNeeded() }
                }
            }
        }

        private func enforceIfNeeded() {
            if let window, !window.styleMask.contains(.resizable) { enforce() }
        }

        func enforce() {
            guard let window else { return }
            window.styleMask.insert(.resizable)
            window.contentMinSize = minSize
        }
    }

    func makeNSView(context: Context) -> EnforcerView {
        let view = EnforcerView()
        view.minSize = minSize
        return view
    }

    func updateNSView(_ view: EnforcerView, context: Context) {
        view.minSize = minSize
        view.enforce()
    }
}
