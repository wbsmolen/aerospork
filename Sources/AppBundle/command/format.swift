import Common

enum AeroObj {
    /// `frame` is read only for a format that asks for it: see `Window.frameForFormat`.
    case window(window: Window, title: String, frame: Rect? = nil)
    case workspace(Workspace)
    case app(any AbstractApp)
    case monitor(Monitor)

    var kind: AeroObjKind {
        switch self {
            case .window: .window
            case .workspace: .workspace
            case .app: .app
            case .monitor: .monitor
        }
    }
}

enum AeroObjKind: CaseIterable {
    case window, workspace, app, monitor
}

enum PlainInterVar: String, CaseIterable {
    case rightPadding = "right-padding"
    case newline = "newline"
    case tab = "tab"
}

extension [AeroObj] {
    @MainActor
    func format(_ format: [StringInterToken]) -> Result<[String], String> {
        var cellTable: [[Cell<String>]] = []
        for obj in self {
            var line: [Cell<String>] = []
            var curCellParts: [String] = [] // Use array instead of string concatenation
            var errors: [String] = []
            for token in format {
                switch token {
                    case .interVar(PlainInterVar.rightPadding.rawValue):
                        line.append(Cell(value: curCellParts.joined(), rightPadding: true))
                        curCellParts = []
                    case .literal(let literal):
                        curCellParts.append(literal)
                    case .interVar(let value):
                        switch value.expandFormatVar(obj: obj) {
                            case .success(let expanded):
                                let text = expanded.scalarDescription ?? ""
                                // %{newline} and %{tab} are the user's own layout; every other value may come from an app.
                                curCellParts.append(PlainInterVar(rawValue: value) == nil ? text.replacingControlCharacters : text)
                            case .failure(let error): errors.append(error)
                        }
                }
            }
            if !errors.isEmpty { return .failure(errors.joinErrors()) }
            line.append(Cell(value: curCellParts.joined(), rightPadding: false))
            cellTable.append(line)
        }
        let result = cellTable
            .transposed()
            .map { column in
                let columndWidth = column.map { $0.value.count }.max().orDie()
                return column.map {
                    $0.rightPadding
                        ? $0.value + String(repeating: " ", count: columndWidth - $0.value.count)
                        : $0.value
                }
            }
            .transposed()
            .map { line in line.joined(separator: "") }
        return .success(result)
    }
}

enum FormatVar: Equatable {
    case window(WindowFormatVar)
    case workspace(WorkspaceFormatVar)
    case app(AppFormatVar)
    case monitor(MonitorFormatVar)

    enum WindowFormatVar: String, Equatable, CaseIterable {
        case windowId = "window-id"
        case windowIsFullscreen = "window-is-fullscreen"
        case windowIsSticky = "window-is-sticky"
        case windowTitle = "window-title"
        case windowIsFloating = "window-is-floating"
        case windowLayout = "window-layout"
        case windowOrientation = "window-orientation"
        case windowIsScratchpad = "window-is-scratchpad"
        case windowX = "window-x"
        case windowY = "window-y"
        case windowWidth = "window-width"
        case windowHeight = "window-height"

        /// Needs the window's frame, which `list-windows` reads only for a format that asks.
        var needsFrame: Bool { [.windowX, .windowY, .windowWidth, .windowHeight].contains(self) }
    }

    enum WorkspaceFormatVar: String, Equatable, CaseIterable {
        case workspaceName = "workspace"
        case workspaceFocused = "workspace-is-focused"
        case workspaceVisible = "workspace-is-visible"
    }

    enum AppFormatVar: String, Equatable, CaseIterable {
        case appBundleId = "app-bundle-id"
        case appName = "app-name"
        case appPid = "app-pid"
        case appExecPath = "app-exec-path"
        case appBundlePath = "app-bundle-path"
    }

    enum MonitorFormatVar: String, Equatable, CaseIterable {
        case monitorId = "monitor-id"
        case monitorAppKitNsScreenScreensId = "monitor-appkit-nsscreen-screens-id"
        case monitorName = "monitor-name"
        case monitorFingerprint = "monitor-fingerprint"
        case monitorVendorId = "monitor-vendor-id"
        case monitorModelId = "monitor-model-id"
        case monitorSerialNumber = "monitor-serial-number"
        case monitorUuid = "monitor-uuid"
        case monitorWidth = "monitor-width"
        case monitorHeight = "monitor-height"
    }
}

/// The error that formatting any object of `kind` with `format` reports, or nil, without an object to
/// format: which variables are known depends only on the kind. So a command can check before it reads
/// the values. The same message as `format` (every unknown variable of the line) and `formatToJson` (the
/// first one) give.
func validateFormat(_ format: [StringInterToken], for kind: AeroObjKind, json: Bool) -> String? {
    let known = getAvailableInterVars(for: kind)
    let errors = format.compactMap { token -> String? in
        guard case .interVar(let name) = token, !known.contains(name) else { return nil }
        return unknownInterVarError(name, for: kind)
    }
    guard let first = errors.first else { return nil }
    return json ? first : errors.joinErrors()
}

private func unknownInterVarError(_ name: String, for kind: AeroObjKind) -> String {
    "Unknown interpolation variable '\(name)'. Possible values: \(getAvailableInterVars(for: kind).joined(separator: "|"))"
}

private func getAvailableInterVars(for kind: AeroObjKind) -> [String] {
    _getAvailableInterVars(for: kind) + PlainInterVar.allCases.map(\.rawValue)
}

private func _getAvailableInterVars(for kind: AeroObjKind) -> [String] {
    switch kind {
        case .app: FormatVar.AppFormatVar.allCases.map(\.rawValue)
        case .monitor: FormatVar.MonitorFormatVar.allCases.map(\.rawValue)
        case .workspace:
            FormatVar.WorkspaceFormatVar.allCases.map(\.rawValue) +
                _getAvailableInterVars(for: .monitor)
        case .window:
            FormatVar.WindowFormatVar.allCases.map(\.rawValue) +
                _getAvailableInterVars(for: .workspace) +
                _getAvailableInterVars(for: .app)
    }
}

extension String {
    /// Each control character (C0, DEL and C1, tab and newline included) as U+FFFD. A window title
    /// is text any app sets, so an escape sequence in one would reach the terminal of whoever runs
    /// `list-windows`, and a newline would forge a line of output for a script. JSON output escapes
    /// these already and does not use this.
    var replacingControlCharacters: String {
        String(String.UnicodeScalarView(unicodeScalars.map { $0.properties.generalCategory == .control ? "\u{FFFD}" : $0 }))
    }
}

private struct Cell<T> {
    let value: T
    let rightPadding: Bool
}

extension String {
    @MainActor
    func expandFormatVar(obj: AeroObj) -> Result<Json, String> {
        let formatVar = self.toFormatVar()
        switch (obj, formatVar) {
            case (_, .none): break

            case (.window(let w, _, _), .workspace):
                return w.nodeWorkspace.flatMap(AeroObj.workspace).map(expandFormatVar) ?? .success(.string("NULL-WORKSPACE"))
            case (.window(let w, _, _), .monitor):
                return w.nodeMonitor.flatMap(AeroObj.monitor).map(expandFormatVar) ?? .success(.string("NULL-MONITOR"))
            case (.window(let w, _, _), .app):
                return expandFormatVar(obj: .app(w.app))
            case (.window, .window): break

            case (.workspace(let ws), .monitor):
                return expandFormatVar(obj: AeroObj.monitor(ws.workspaceMonitor))
            case (.workspace, _): break

            case (.app(_), _): break
            case (.monitor(_), _): break
        }
        switch (obj, formatVar) {
            case (.window(let w, let title, let frame), .window(let f)):
                return switch f {
                    case .windowId: .success(.uint32(w.windowId))
                    case .windowIsFullscreen: .success(.bool(w.isFullscreen))
                    case .windowIsSticky: .success(.bool(w.isSticky))
                    case .windowTitle: .success(.string(title))
                    case .windowIsFloating: .success(.bool(w.isFloating))
                    // Spelled the way the `layout` command takes them. Empty for a window that macOS took
                    // out of the tiles (minimized, hidden or native fullscreen).
                    case .windowLayout:
                        .success(.string((w.parent as? TilingContainer)?.layout.rawValue ?? (w.isFloating ? "floating" : "")))
                    case .windowOrientation:
                        .success(.string((w.parent as? TilingContainer).map { $0.orientation == .h ? "horizontal" : "vertical" } ?? ""))
                    case .windowIsScratchpad: .success(.bool(w.isScratchpad))
                    // Empty, and null in JSON, for a window that is not on screen.
                    case .windowX: .success(frame.map { .int(Int($0.topLeftX.rounded())) } ?? .null)
                    case .windowY: .success(frame.map { .int(Int($0.topLeftY.rounded())) } ?? .null)
                    case .windowWidth: .success(frame.map { .int(Int($0.width.rounded())) } ?? .null)
                    case .windowHeight: .success(frame.map { .int(Int($0.height.rounded())) } ?? .null)
                }
            case (.workspace(let w), .workspace(let f)):
                return switch f {
                    case .workspaceName: .success(.string(w.name))
                    case .workspaceVisible: .success(.bool(w.isVisible))
                    case .workspaceFocused: .success(.bool(focus.workspace == w))
                }
            case (.monitor(let m), .monitor(let f)):
                return switch f {
                    case .monitorId: .success(m.monitorId.map { .int($0 + 1) } ?? .string("NULL-MONITOR-ID"))
                    case .monitorAppKitNsScreenScreensId: .success(.int(m.monitorAppKitNsScreenScreensId))
                    case .monitorName: .success(.string(m.name))
                    case .monitorFingerprint:
                        if let fingerprint = m.fingerprint {
                            .success(.string(fingerprint.description))
                        } else {
                            .success(.string(""))
                        }
                    case .monitorVendorId:
                        if let fingerprint = m.fingerprint, let vendorId = fingerprint.vendorID {
                            .success(.string(String(format: "0x%04X", vendorId)))
                        } else {
                            .success(.string(""))
                        }
                    case .monitorModelId:
                        if let fingerprint = m.fingerprint, let modelId = fingerprint.modelID {
                            .success(.string(String(format: "0x%04X", modelId)))
                        } else {
                            .success(.string(""))
                        }
                    case .monitorSerialNumber:
                        if let fingerprint = m.fingerprint, let serial = fingerprint.serialNumber {
                            .success(.string(serial))
                        } else {
                            .success(.string(""))
                        }
                    case .monitorUuid: .success(.string(m.fingerprint?.displayUUID ?? ""))
                    case .monitorWidth: .success(.int(Int(m.width)))
                    case .monitorHeight: .success(.int(Int(m.height)))
                }
            case (.app(let a), .app(let f)):
                return switch f {
                    case .appBundleId: .success(.string(a.bundleId ?? "NULL-APP-BUNDLE-ID"))
                    case .appName: .success(.string(a.name ?? "NULL-APP-NAME"))
                    case .appPid: .success(.int(Int(a.pid)))
                    case .appExecPath: .success(.string(a.execPath ?? "NULL-APP-EXEC-PATH"))
                    case .appBundlePath: .success(.string(a.bundlePath ?? "NULL-APP-BUNDLE-PATH"))
                }
            default: break
        }
        if self == PlainInterVar.newline.rawValue { return .success(.string("\n")) }
        if self == PlainInterVar.tab.rawValue { return .success(.string("\t")) }
        return .failure(unknownInterVarError(self, for: obj.kind))
    }

    private func toFormatVar() -> FormatVar? {
        FormatVar.WindowFormatVar(rawValue: self).flatMap(FormatVar.window)
            ?? FormatVar.WorkspaceFormatVar(rawValue: self).flatMap(FormatVar.workspace)
            ?? FormatVar.AppFormatVar(rawValue: self).flatMap(FormatVar.app)
            ?? FormatVar.MonitorFormatVar(rawValue: self).flatMap(FormatVar.monitor)
    }
}
