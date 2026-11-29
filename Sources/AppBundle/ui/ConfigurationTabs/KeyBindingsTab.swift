import Common
import SwiftUI

struct KeyBindingsTab: View {
    private struct BindingCategory: Identifiable {
        let id: String
        let title: String
        let icon: String
        let commandPrefixes: Set<String>
    }

    private struct OtherModeMatch: Identifiable {
        let mode: String
        let binding: ConfigurationViewModel.DisplayBinding

        var id: String { "\(mode)\u{0}\(binding.key)\u{0}\(binding.command)" }
    }

    private static let categories = [
        BindingCategory(
            id: "focus", title: "Focus", icon: "scope",
            commandPrefixes: ["focus", "focus-monitor", "focus-back-and-forth"],
        ),
        BindingCategory(
            id: "move", title: "Move & workspace", icon: "rectangle.3.group",
            commandPrefixes: [
                "move", "move-mouse", "move-node-to-monitor", "move-node-to-scratchpad", "move-node-to-workspace",
                "move-workspace-to-monitor", "scratchpad", "summon-workspace", "swap", "workspace", "workspace-back-and-forth",
            ],
        ),
        BindingCategory(
            id: "layout", title: "Layout & resize", icon: "rectangle.split.2x1",
            commandPrefixes: [
                "balance-sizes", "flatten-workspace-tree", "fullscreen", "join-with", "layout",
                "macos-native-fullscreen", "macos-native-minimize", "resize", "split", "sticky",
            ],
        ),
        BindingCategory(
            id: "system", title: "Mode & system", icon: "gearshape",
            commandPrefixes: [
                "close", "close-all-windows-but-current", "config", "enable", "exec-and-forget", "mode",
                "open-settings", "reload-config", "trigger-binding", "volume",
            ],
        ),
        BindingCategory(id: "other", title: "Other", icon: "ellipsis", commandPrefixes: []),
    ]

    @ObservedObject var viewModel: ConfigurationViewModel
    @State private var selectedMode = mainModeId
    @State private var newKey = ""
    @State private var newCommand = ""
    @State private var newMode = ""
    @State private var addingMode = false
    @State private var query = ""

    /// A segmented control's width is the sum of its segments' intrinsic widths and cannot shrink
    /// below that. The stock config (2 modes) fits comfortably at the 880pt ideal width; the old
    /// `.fixedSize()`-only version overflowed the 780pt minimum at 9. 5 is the point past which a
    /// realistic mode name (5-10 chars) plus segment padding starts crowding the filter box before
    /// that ceiling, so it is where this switches to a bounded-width menu instead of trying to keep
    /// shrinking a control that has a hard floor.
    static func modePickerIsSegmented(count: Int) -> Bool { count <= 5 }

    /// A real keymap is 40-80 bindings -- and under config v2 most of them are *generated*, so the
    /// list is longer than anything written in the file. Scrolling it looking for "the one that
    /// moves a window to monitor 2" is the single slowest thing in this window.
    private func filtered(_ allRows: [ConfigurationViewModel.DisplayBinding]) -> [ConfigurationViewModel.DisplayBinding] {
        let needle = normalizedQuery
        guard !needle.isEmpty else { return allRows }
        return allRows.filter { $0.key.lowercased().contains(needle) || $0.command.lowercased().contains(needle) }
    }

    private var normalizedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Search is global even though editing remains scoped to the selected mode. A shortcut can
    /// otherwise look missing simply because the user forgot which mode owns it.
    private func otherModeMatches(modes: [String]) -> [OtherModeMatch] {
        guard !normalizedQuery.isEmpty else { return [] }
        return modes
            .filter { $0 != selectedMode }
            .flatMap { mode in
                viewModel.displayBindings(mode: mode).compactMap { binding in
                    guard binding.key.lowercased().contains(normalizedQuery)
                        || binding.command.lowercased().contains(normalizedQuery)
                    else { return nil }
                    return OtherModeMatch(mode: mode, binding: binding)
                }
            }
    }

    var body: some View {
        // Each of these walks the whole keymap. As computed properties they ran about 15 times per
        // pass, and this body runs again on every edit in any pane, Raw TOML keystrokes included.
        let modes = viewModel.allModeNames
        let allRows = viewModel.displayBindings(mode: selectedMode)
        VStack(spacing: 0) {
            modeBar(modes: modes)
            Divider()
            // `mod` generates into `main` only, so the controls that drive it sit with that mode.
            if selectedMode == mainModeId {
                GeneratorBar(viewModel: viewModel)
                Divider()
            }
            content(modes: modes, rows: filtered(allRows))
            composer(modes: modes, allRows: allRows)
        }
        .onAppear {
            let names = viewModel.allModeNames
            if !names.contains(selectedMode), let first = names.first { selectedMode = first }
        }
    }

    private func modeBar(modes: [String]) -> some View {
        HStack(spacing: 10) {
            if modes.isEmpty {
                Text("No modes").foregroundStyle(.secondary)
            } else if Self.modePickerIsSegmented(count: modes.count) {
                Picker("Mode", selection: $selectedMode) {
                    ForEach(modes, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            } else {
                // A segmented control has a hard per-segment width floor and cannot shrink past
                // it -- past this many modes it overflows the window no matter what its neighbours
                // give up. `.menu` is bounded to one control's width regardless of option count.
                Picker("Mode", selection: $selectedMode) {
                    ForEach(modes, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(maxWidth: 150)
            }

            // One menu instead of two naked +/- buttons whose meaning ("add a *mode*, not a
            // binding") was only discoverable through a tooltip.
            Menu {
                Button("New mode…") { addingMode = true }
                Button("Delete “\(selectedMode)”", role: .destructive) { removeMode() }
                    .disabled(!viewModel.canRemoveMode(selectedMode))
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .popover(isPresented: $addingMode) {
                HStack {
                    TextField("mode name, e.g. resize", text: $newMode)
                        .frame(width: 190)
                        .onSubmit(commitMode)
                    Button("Add", action: commitMode)
                        .keyboardShortcut(.defaultAction)
                        .disabled(newMode.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding()
            }

            Spacer(minLength: 16)

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Filter", text: $query)
                    .textFieldStyle(.plain)
                    // Compressible, and capped. The mode picker beside it is `.fixedSize()`, so a
                    // hard 150pt pushed the filter off the edge once a config had enough modes.
                    //
                    // `maxWidth` is not optional here: `minWidth:idealWidth:` alone leaves the upper
                    // bound to the child, and a `.plain` TextField is greedy -- it ties with the
                    // Spacer and swallows the slack, so at 880pt with the stock two modes the search
                    // pill rendered 649pt wide instead of 150.
                    //
                    // This buys one more mode, not a fix: the segmented picker is still
                    // `.fixedSize()`, so a config with nine modes still overflows 780pt.
                    .frame(minWidth: 70, idealWidth: 150, maxWidth: 150)
                    .accessibilityLabel("Filter bindings")
                if !query.isEmpty {
                    IconButton(systemImage: "xmark.circle.fill", label: "Clear search") { query = "" }
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.06)))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.bar)
    }

    @ViewBuilder
    private func content(modes: [String], rows: [ConfigurationViewModel.DisplayBinding]) -> some View {
        let others = otherModeMatches(modes: modes)
        if modes.isEmpty {
            ContentUnavailableViewCompat(
                icon: "keyboard",
                title: "No key bindings",
                // No backticks: SwiftUI's markdown parser reads the `[` of a code span containing
                // brackets as the start of a link, fails, and falls back to the literal text --
                // backticks and all. Anything with brackets in it is written as plain prose.
                message: "Your config binds nothing and generates nothing. Record a shortcut below to add the first binding.",
            )
        } else if rows.isEmpty {
            let matchingModeSet = Set(others.map(\.mode))
            let matchingModes = modes.filter { matchingModeSet.contains($0) }
            ContentUnavailableViewCompat(
                icon: query.isEmpty ? "keyboard" : "magnifyingglass",
                title: query.isEmpty ? "“\(selectedMode)” has no bindings" : "No matches",
                message: noMatchesMessage(matchingModes: matchingModes),
                // The query is whatever the user typed; markdown would render `*foo*` as italic foo
                // rather than the text they are actually searching for.
                messageIsMarkdown: query.isEmpty,
                actionTitle: noMatchesActionTitle(matchingModes: matchingModes),
                action: {
                    if matchingModes.count == 1, let mode = matchingModes.first {
                        selectedMode = mode
                    } else {
                        query = ""
                    }
                },
            )
        } else {
            List {
                if normalizedQuery.isEmpty {
                    let grouped = Dictionary(grouping: rows) { category(for: $0.command) }
                    let populated = Self.categories.filter { grouped[$0.id] != nil }
                    if populated.count < 2 {
                        ForEach(rows) { row($0) }
                    } else {
                        ForEach(populated) { category in
                            let categoryRows = grouped[category.id] ?? []
                            Section {
                                ForEach(categoryRows) { row($0) }
                            } header: {
                                Label("\(category.title) (\(categoryRows.count))", systemImage: category.icon)
                            }
                        }
                    }
                } else {
                    if !rows.isEmpty {
                        Section("In \(selectedMode)") {
                            ForEach(rows) { row($0) }
                        }
                    }
                    if !others.isEmpty {
                        Section("In other modes (\(others.count))") {
                            ForEach(others) { otherModeRow($0) }
                        }
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    private func noMatchesMessage(matchingModes: [String]) -> String {
        guard !query.isEmpty else { return "Record a shortcut below to add the first one." }
        let base = "Nothing in “\(selectedMode)” matches “\(query)”."
        if matchingModes.count == 1, let mode = matchingModes.first { return "\(base) It’s bound in “\(mode)” instead." }
        if matchingModes.count > 1 { return "\(base) It’s bound in other modes." }
        return base
    }

    private func noMatchesActionTitle(matchingModes: [String]) -> String? {
        guard !query.isEmpty else { return nil }
        if matchingModes.count == 1, let mode = matchingModes.first { return "Go to “\(mode)”" }
        return "Clear filter"
    }

    private func category(for command: String) -> String {
        let prefix = command
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split { $0.isWhitespace }
            .first
            .map(String.init) ?? ""
        return Self.categories.first { !$0.commandPrefixes.isEmpty && $0.commandPrefixes.contains(prefix) }?.id
            ?? "other"
    }

    private func otherModeRow(_ match: OtherModeMatch) -> some View {
        HStack(spacing: 8) {
            Text(match.mode)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 90, alignment: .leading)
            Text(KeyNotation.pretty(match.binding.key))
                .font(.system(.body, design: .monospaced))
                .lineLimit(1)
                .frame(width: 140, alignment: .leading)
            Text(match.binding.command)
                .font(.system(.body, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            if match.binding.origin == .generated {
                Badge.generated
            }
            Button("Go") { selectedMode = match.mode }
                .buttonStyle(.borderless)
                .accessibilityLabel("Show this binding in \(match.mode)")
        }
        .help("\(match.mode): \(match.binding.command)")
    }

    /// An editable row is one the writer owns. A generated or `[keys]` row is shown read-only with
    /// its origin, and Override copies it into the writable set -- where it layers on top, exactly
    /// as the parser layers `[mode.*]` over both.
    private static let takenHelp = "Another app has this shortcut, so it does nothing. Quit or set up that app to free it, or choose another shortcut."

    private func isTaken(_ key: String) -> Bool {
        viewModel.unregisteredHotkeys[selectedMode]?.contains(key) == true
    }

    @ViewBuilder
    private func row(_ b: ConfigurationViewModel.DisplayBinding) -> some View {
        HStack(spacing: 8) {
            if isTaken(b.key) {
                Image(systemName: StatusLabel.Kind.warning.icon)
                    .foregroundStyle(StatusLabel.Kind.warning.tint)
                    .help(Self.takenHelp)
                    .accessibilityLabel(Self.takenHelp)
            }
            if let rowId = b.rowId {
                KeyRecorderField(
                    notation: key(rowId, b.key), keys: recorderKeys, showsClear: false,
                )
                .frame(width: 170, height: 22)
                SettingsField("Command", prompt: "focus left", text: command(rowId, b.command))
                    .accessibilityLabel("Command for \(b.key)")
                IconButton(systemImage: "plus.square.on.square", label: "Duplicate “\(b.command)”") { duplicate(b) }
                IconButton(systemImage: "minus.circle", label: "Remove “\(b.key)”", role: .destructive) {
                    remove(rowId)
                }
            } else {
                Text(KeyNotation.pretty(b.key))
                    .font(.system(.body, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(KeyNotation.pretty(b.key))
                    .frame(width: 170, alignment: .leading)
                Text(b.command)
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    // Read-only rows have no field to scroll, so a chained command truncated with
                    // no way to see the rest short of clicking Override, which edits the config.
                    .help(b.command)
                Spacer(minLength: 8)
                // Generated bindings appear nowhere in the config file, so without this the tab
                // shows dozens of rows the user cannot find when they go looking.
                Badge.generated
                IconButton(systemImage: "plus.square.on.square", label: "Duplicate “\(b.command)”") { duplicate(b) }
                Button("Override") { override(b) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Override \(b.key)")
            }
        }
        .padding(.vertical, 1)
    }

    private func key(_ id: ConfigurationViewModel.BindingRow.ID, _ current: String) -> Binding<String> {
        Binding(
            get: { current },
            set: { new in
                // A cleared recorder would write an empty TOML key, which does not parse.
                guard !new.isEmpty, new != current else { return }
                // Re-keying onto a key another row already owns used to produce two rows with the
                // same TOML key -- one invisible in this table, and a file that no longer parses.
                guard viewModel.updateBinding(mode: selectedMode, id: id, key: new) else {
                    viewModel.errorMessage = "\(KeyNotation.pretty(new)) is already bound in “\(selectedMode)”. "
                        + "Edit or remove that binding first."
                    return
                }
                viewModel.errorMessage = nil
                viewModel.scheduleAutoSave()
            },
        )
    }

    private func command(_ id: ConfigurationViewModel.BindingRow.ID, _ current: String) -> Binding<String> {
        Binding(
            get: { current },
            set: { new in
                guard new != current else { return }
                viewModel.updateBinding(mode: selectedMode, id: id, command: new)
                viewModel.scheduleAutoSave()
            },
        )
    }

    /// The layout the General pane shows now, not the one last loaded, plus the custom notations
    /// the parser honours: the recorder names a key the way the parser will read it back.
    private var recorderKeys: KeyMapping {
        KeyMapping(
            preset: KeyMapping.Preset(rawValue: viewModel.settings.keyMappingPreset) ?? .qwerty,
            rawKeyNotationToKeyCode: config.keyMapping.customKeyNotations,
        )
    }

    private func composer(modes: [String], allRows: [ConfigurationViewModel.DisplayBinding]) -> some View {
        // What the shortcut in the composer is bound to *right now*, if anything.
        let conflict = viewModel.existingBinding(mode: selectedMode, key: newKey)
        let hint = summary(allRows)
        return VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                KeyRecorderField(notation: $newKey, keys: recorderKeys)
                    .frame(width: 170, height: 22)
                SettingsField("New command", prompt: "command, e.g. focus left", text: $newCommand)
                    .onSubmit(add)
                // "Add" on a taken shortcut is a lie: it replaces. Saying which of the two it is
                // *before* the click is the whole point of the conflict check.
                Button(conflict == nil ? "Add" : "Replace", action: add)
                    .disabled(newKey.isEmpty || newCommand.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)

            if let conflict {
                conflictBanner(conflict)
                    .padding(.horizontal, 14)
                    .padding(.top, 7)
            }

            let taken = allRows.count { isTaken($0.key) }
            if taken > 0 {
                StatusLabel(
                    taken == 1
                        ? "1 shortcut here belongs to another app, so it does nothing. It is marked in the list."
                        : "\(taken) shortcuts here belong to another app, so they do nothing. Each is marked in the list.",
                    kind: .warning,
                )
                .help(Self.takenHelp)
                .padding(.horizontal, 14)
                .padding(.top, 7)
            }

            if let otherModeSummary = otherModeSummary(modes: modes) {
                StatusLabel(otherModeSummary, kind: .neutral)
                    .padding(.horizontal, 14)
                    .padding(.top, 7)
            }

            // One bottom strip, not a composer bar plus a separate footer bar under it.
            // `summary` grows with the keymap (mod-generated count, written count, both trailing
            // sentences) and the tab has no ScrollView wrapping modeBar+composer, so an unbounded
            // hint could push the composer past the window edge. Capped at two lines with the full
            // text on hover/VoiceOver instead.
            SettingsHint(hint)
                .lineLimit(2)
                .help(hint)
                .padding(.horizontal, 14)
                .padding(.top, 7)
                .padding(.bottom, 10)
        }
        .background(.bar)
    }

    /// Names the shortcut, what owns it, and offers to go look at it. Without the last part
    /// "already bound" is a dead end in a list of eighty rows.
    private func conflictBanner(_ conflict: ConfigurationViewModel.DisplayBinding) -> some View {
        HStack(spacing: 6) {
            // Not a `StatusLabel`: the text is composite (a mono command spliced into prose, then a
            // button), which its plain-String API cannot express. The symbol and tint still come
            // from there, so a warning looks the same here as it does anywhere else.
            Image(systemName: StatusLabel.Kind.warning.icon)
                .foregroundStyle(StatusLabel.Kind.warning.tint)
            (Text("\(KeyNotation.pretty(conflict.key)) is already bound to ")
                + Text(conflict.command).font(.system(.callout, design: .monospaced)))
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.middle)
            if conflict.origin == .generated {
                Badge.generated
            }
            Button("Show") { query = conflict.key }
                .buttonStyle(.borderless)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    /// Says out loud how many of the listed bindings are written in the file and how many are not.
    /// Without it the tab looks like a config with 91 binding lines, which is the misconception
    /// config v2 exists to kill.
    private func summary(_ allRows: [ConfigurationViewModel.DisplayBinding]) -> String {
        let generated = allRows.count { $0.origin == .generated }
        var parts: [String] = []
        if generated > 0 { parts.append("\(generated) generated by mod") }
        parts.append("\(allRows.count { $0.origin == .explicit }) written in your config")
        let separator = ConfigurationViewModel.commandSeparator.trimmingCharacters(in: .whitespaces)
        return parts.joined(separator: ", ") +
            (generated > 0 ? ". Generated bindings have no line to edit: Override copies one here first." : "") +
            " Chain commands with `\(separator)`. A workspace named by a binding stays available even with no windows."
    }

    /// Only clear the fields when the binding was actually taken. Clearing unconditionally is how
    /// a typed binding used to disappear without a trace.
    private func add() {
        guard viewModel.addBinding(mode: selectedMode, key: newKey, command: newCommand) else { return }
        viewModel.scheduleAutoSave()
        newKey = ""
        newCommand = ""
    }

    /// Copies a generated binding into the writable set, seeded with what it does now. Removing the
    /// copy later restores the generated one -- nothing was ever taken away, only shadowed.
    private func override(_ b: ConfigurationViewModel.DisplayBinding) {
        guard viewModel.addBinding(mode: selectedMode, key: b.key, command: b.command) else { return }
        viewModel.scheduleAutoSave()
    }

    private func duplicate(_ binding: ConfigurationViewModel.DisplayBinding) {
        newKey = ""
        newCommand = binding.command
    }

    private func otherModeOwners(modes: [String]) -> [String] {
        guard !newKey.isEmpty else { return [] }
        return modes.filter { mode in
            mode != selectedMode && viewModel.existingBinding(mode: mode, key: newKey) != nil
        }
    }

    private func otherModeSummary(modes: [String]) -> String? {
        let owners = otherModeOwners(modes: modes)
        guard !owners.isEmpty else { return nil }
        if owners.count == 1 { return "Also bound in “\(owners[0])” mode." }
        let named = owners.prefix(2).map { "“\($0)”" }.joined(separator: ", ")
        let remainder = owners.count > 2 ? ", and \(owners.count - 2) more" : ""
        return "Also bound in \(named)\(remainder) modes."
    }

    private func commitMode() {
        let name = newMode.trimmingCharacters(in: .whitespaces)
        guard viewModel.addMode(name) else { return }
        selectedMode = name
        newMode = ""
        addingMode = false
        // An empty mode writes no TOML, so there is nothing to save until it has a binding.
    }

    private func removeMode() {
        viewModel.removeMode(selectedMode)
        selectedMode = viewModel.allModeNames.first ?? mainModeId
        viewModel.scheduleAutoSave()
    }

    private func remove(_ id: ConfigurationViewModel.BindingRow.ID) {
        viewModel.removeBinding(mode: selectedMode, id: id)
        viewModel.scheduleAutoSave()
    }
}

/// `mod` and `workspaces`, "the two lines most people ever need", above the bindings they generate.
/// The list below follows every change at once: it reads the same view model state the save writes.
private struct GeneratorBar: View {
    @ObservedObject var viewModel: ConfigurationViewModel
    @State private var editingWorkspaces = false

    /// The modifiers a person picks for a whole keymap. A loaded value that is not one of them stays
    /// selectable as it is, so the picker never shows a value the file does not have.
    private static let modifiers = ["alt", "cmd", "ctrl", "ctrl-alt", "ctrl-cmd", "alt-cmd"]

    private typealias Row = ConfigurationViewModel.WorkspaceRow

    var body: some View {
        let generator = viewModel.settings.generator
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Picker("Generate with", selection: viewModel.binding(\.settings.generator.mod)) {
                    Text("Nothing").tag("")
                    Divider()
                    ForEach(Self.modifiers + (Self.modifiers.contains(generator.mod) || generator.mod.isEmpty ? [] : [generator.mod]), id: \.self) { mod in
                        Text("\(glyphs(mod))  \(mod)").tag(mod)
                    }
                }
                .fixedSize()
                .help("The modifier of the generated bindings: mod-h focuses left, mod-1 switches to workspace 1.")

                Text("Workspaces")
                    .foregroundStyle(.secondary)
                Text(summary(generator.workspaces))
                    .font(.system(.body, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(summary(generator.workspaces))
                Button("Edit…") { editingWorkspaces = true }
                    .popover(isPresented: $editingWorkspaces, arrowEdge: .bottom) { workspaceEditor }
                Spacer(minLength: 0)
            }
            if !viewModel.generatorProblems.isEmpty {
                ForEach(viewModel.generatorProblems, id: \.self) { StatusLabel($0, kind: .error) }
            } else if generator.mod.isEmpty {
                SettingsHint("Nothing is generated: every binding is one you write below. Pick a modifier to get the i3 defaults and a key for each workspace.")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private func glyphs(_ mod: String) -> String {
        String(KeyNotation.pretty("\(mod)-x").dropLast())
    }

    private func summary(_ rows: [Row]) -> String {
        let names = rows.map { $0.name.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return names.isEmpty ? "none" : names.joined(separator: ", ")
    }

    private var workspaceEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Workspaces", "rectangle.3.group")
            ForEach(viewModel.settings.generator.workspaces) { row in
                HStack(spacing: 8) {
                    SettingsField("Workspace", prompt: "1-9", text: field(row.id, \.name))
                        .frame(width: 150)
                    // The placeholder is the key the name gets without one. A range is many
                    // workspaces, each reached by its own character, so it takes none.
                    let isRange = expandWorkspaceRange(row.name.trimmingCharacters(in: .whitespaces)) != nil
                    SettingsField("Key for \(row.name)", prompt: isRange ? "none" : (workspaceKeyNotation(row.name) ?? "key"), text: field(row.id, \.key))
                        .frame(width: 70)
                    IconButton(systemImage: "minus.circle", label: row.name.isEmpty ? "Remove workspace" : "Remove “\(row.name)”", role: .destructive) {
                        viewModel.settings.generator.workspaces.removeAll { $0.id == row.id }
                        viewModel.scheduleAutoSave()
                    }
                }
            }
            Button(action: { viewModel.settings.generator.workspaces.append(Row(name: "")) }) {
                Label("Add workspace", systemImage: "plus.circle")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Color.accentColor)
            // As wide as the hint and free to wrap: the popover is sized by its widest fixed child, so an
            // unsized label got one line and lost the fix at its end.
            ForEach(viewModel.generatorProblems, id: \.self) {
                StatusLabel($0, kind: .error)
                    .frame(width: 300, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            SettingsHint("A name or a range such as `1-9`. Each one always exists, and with a modifier picked it gets mod-key to switch to it and mod-shift-key to move a window there. The key is the first character of the name unless you type another.")
                .frame(width: 300)
        }
        .padding()
    }

    private func field(_ id: Row.ID, _ keyPath: WritableKeyPath<Row, String>) -> Binding<String> {
        Binding(
            get: { viewModel.settings.generator.workspaces.first { $0.id == id }?[keyPath: keyPath] ?? "" },
            set: { newValue in
                guard let i = viewModel.settings.generator.workspaces.firstIndex(where: { $0.id == id }) else { return }
                viewModel.settings.generator.workspaces[i][keyPath: keyPath] = newValue
                viewModel.scheduleAutoSave()
            },
        )
    }
}

/// Click, then press a shortcut. Beats typing `alt-shift-h` by hand and guessing the notation.
private struct KeyRecorderField: View {
    @Binding var notation: String
    var keys: KeyMapping
    /// Off for an existing row: clearing it would leave a binding with no key, which is not a
    /// thing that can be written, so the button would be visibly dead.
    var showsClear = true

    var body: some View {
        Recorder(notation: $notation, keys: keys)
            .overlay(alignment: .trailing) {
                if showsClear, !notation.isEmpty {
                    IconButton(systemImage: "xmark.circle.fill", label: "Clear this shortcut") { notation = "" }
                        .foregroundStyle(.tertiary)
                        .padding(.trailing, 4)
                }
            }
    }

    private struct Recorder: NSViewRepresentable {
        @Binding var notation: String
        let keys: KeyMapping

        func makeNSView(context: Context) -> RecorderView {
            let v = RecorderView(frame: .zero)
            v.onCapture = { notation = $0 }
            v.keys = keys
            return v
        }

        func updateNSView(_ nsView: RecorderView, context: Context) {
            nsView.onCapture = { notation = $0 }
            nsView.keys = keys
            nsView.displayed = notation
            nsView.needsDisplay = true
        }
    }
}

/// The drawn control inside `KeyRecorderField`. Internal so a test can drive it without a window.
final class RecorderView: NSView {
    var onCapture: ((String) -> Void)?
    var keys = KeyMapping()
    var displayed = "" {
        didSet { setAccessibilityValue(displayed.isEmpty ? "" : KeyNotation.pretty(displayed)) }
    }

    /// Focus alone never arms. A keyboard user who tabbed onto a row and pressed Tab again
    /// re-keyed that binding to plain `tab` and saved it, and in `main` mode that took the Tab
    /// key away from every app.
    private(set) var isArmed = false

    /// A hand-drawn `NSView` is invisible to accessibility unless it says otherwise, and this
    /// one is the primary control of the tab. A button, not a text field: VoiceOver's press
    /// arms a button, and nothing can be typed into this.
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Shortcut recorder")
        setAccessibilityHelp(
            "Press to record, then press the key combination you want to bind. "
                + "Esc and Tab are recorded like any other key. Click elsewhere to cancel.",
        )
    }

    required init?(coder: NSCoder) { die("RecorderView is never loaded from a nib") }

    private func arm() {
        guard !isArmed else { return }
        isArmed = true
        needsDisplay = true
        settingsAnnounce("Recording. Press a shortcut.")
        clickAwayMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            self?.disarmIfOutside(event)
            return event
        }
    }

    /// A click on blank background takes no focus, so losing first responder alone left the recorder armed,
    /// and the ⌘W that followed was recorded and saved as a global binding instead of closing the window.
    private var clickAwayMonitor: Any?

    func disarmIfOutside(_ event: NSEvent) {
        guard isArmed else { return }
        if event.window === window, bounds.contains(convert(event.locationInWindow, from: nil)) { return }
        disarm()
        if window?.firstResponder === self { window?.makeFirstResponder(nil) }
    }

    private func disarm() {
        isArmed = false
        needsDisplay = true
        if let clickAwayMonitor { NSEvent.removeMonitor(clickAwayMonitor) }
        clickAwayMonitor = nil
    }

    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; return true }
    override func resignFirstResponder() -> Bool { disarm(); return true }
    override func mouseDown(with event: NSEvent) { arm(); window?.makeFirstResponder(self) }
    override func accessibilityPerformPress() -> Bool { arm(); window?.makeFirstResponder(self); return true }

    /// Unarmed, the accent fill is off, so the system focus ring shows where keyboard focus is.
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5).fill()
    }

    /// Without this, a shortcut that is also a menu equivalent never reaches `keyDown` -- so
    /// trying to record ⌘Q quit the app and ⌘W closed the settings window instead of being
    /// captured. While recording, we are the only thing that gets to see the key.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isArmed, window?.firstResponder === self else { return false }
        keyDown(with: event)
        return true
    }

    /// Unarmed, Space or Return arms, as they press a focused button, and every other key goes
    /// on up the responder chain, so Tab still moves focus. Armed, Esc and Tab are recorded like
    /// any other key: the stock config binds plain `esc`. Clicking elsewhere cancels.
    override func keyDown(with event: NSEvent) {
        guard isArmed else {
            if event.keyCode == 36 || event.keyCode == 49 { arm() } else { super.keyDown(with: event) }
            return
        }
        guard let notation = KeyNotation.from(event: event, keys: keys) else { return }
        displayed = notation
        onCapture?(notation)
        window?.makeFirstResponder(nil)
    }

    /// Made once and kept, never asked for while drawing. In a debug build on macOS 27 a fresh system font
    /// was now and then a broken object. CoreText raised an exception copying the attributes, which nothing
    /// here can catch, so it took the app down within a few pane switches. With a row per binding, every
    /// redraw of this pane asked.
    private static let promptFont = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    private static let notationFont = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5)
        (isArmed ? NSColor.controlAccentColor.withAlphaComponent(0.14) : NSColor.textBackgroundColor).setFill()
        path.fill()
        (isArmed ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        path.lineWidth = isArmed ? 2 : 1
        path.stroke()

        let text = !displayed.isEmpty ? KeyNotation.pretty(displayed) : (isArmed ? "Press a shortcut…" : "Click to record")
        // Monospace is for the captured notation -- something the user could type into their
        // config. The instructional placeholder is prose and takes the system face, the same
        // split the colour below already makes.
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [
            .font: displayed.isEmpty ? Self.promptFont : Self.notationFont,
            .foregroundColor: displayed.isEmpty ? NSColor.placeholderTextColor : NSColor.labelColor,
            .paragraphStyle: paragraph,
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let inset: CGFloat = 8
        let rect = NSRect(x: inset, y: (bounds.height - size.height) / 2,
                          width: max(0, bounds.width - inset * 2), height: size.height)
        // `draw(with:options:attributes:context:)`, not `draw(in:withAttributes:)`: the latter
        // ignores `paragraph.lineBreakMode` entirely and hard-clips at the rect edge mid-glyph
        // with no ellipsis, so a binding like `alt-shift-leftSquareBracket` sheared off instead
        // of truncating. This overload honours the paragraph style. The 3-arg sibling without
        // `context:` does too, but is in `NSStringDrawingDeprecated`.
        (text as NSString).draw(
            with: rect,
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: attrs,
            context: nil,
        )
    }
}

enum KeyNotation {
    /// Build aerospork key notation (`alt-shift-h`) from a real key event, naming the key the way
    /// `keys` (the effective `key-mapping`) reads it back.
    static func from(event: NSEvent, keys: KeyMapping = KeyMapping()) -> String? {
        var parts: [String] = []
        let flags = event.modifierFlags
        if flags.contains(.control) { parts.append("ctrl") }
        if flags.contains(.option) { parts.append("alt") }
        if flags.contains(.shift) { parts.append("shift") }
        if flags.contains(.command) { parts.append("cmd") }
        guard let key = keyName(keyCode: event.keyCode, keys: keys) else { return nil }
        parts.append(key)
        return parts.joined(separator: "-")
    }

    /// The physical key code through the inverse of `KeyMapping.resolve()`, which is also what the
    /// Carbon hotkey fires on. Characters were wrong here: `charactersIgnoringModifiers` still
    /// applies Shift (⌥⇧1 gave `!`, so nothing was recorded), ignores the preset, and gave letters
    /// such as `ö` that the parser rejects. Several names can share a key: the preset's own name
    /// wins over a custom alias, then the alphabetically first, so the choice is stable.
    private static func keyName(keyCode: UInt16, keys: KeyMapping) -> String? {
        let preset = getKeysPreset(KeyMapping.Preset(rawValue: keys.presetName) ?? .qwerty)
        return keys.resolve()
            .filter { $0.value.carbonKeyCode == UInt32(keyCode) }
            .min { a, b in
                let (aOwn, bOwn) = (preset[a.key] == a.value, preset[b.key] == b.value)
                return aOwn != bOwn ? aOwn : a.key < b.key
            }?.key
    }

    /// Render notation with real modifier glyphs. Only the leading modifier tokens are replaced, so
    /// a key literally named e.g. "command" in the tail is left alone.
    static func pretty(_ notation: String) -> String {
        let glyphs = ["ctrl": "⌃", "alt": "⌥", "shift": "⇧", "cmd": "⌘"]
        var parts = notation.split(separator: "-").map(String.init)
        guard parts.count > 1 else { return notation }
        let key = parts.removeLast()
        return parts.map { glyphs[$0] ?? "\($0)-" }.joined() + key
    }
}
