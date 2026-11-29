import Common
import Foundation
import TOMLKit

// Everything that has to spell the upstream product's name lives in this file, and only here.
//
// `BrandingTest` forbids that name in every other owned source and exempts this file alone:
// recognising a config brought over from upstream -- its file name, its environment variables, its
// CLI, its keys -- means naming them. One file is what keeps the exemption from spreading.

/// Upstream's own config, when a migrating user has one. It is never read, so without a hint the
/// first launch runs the default keymap and looks as if AeroSpork ignored the user's config.
func aerospaceConfigLeftBehind(
    home: URL = FileManager.default.homeDirectoryForCurrentUser,
    xdgConfigHome: URL? = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].map { URL(filePath: $0) },
) -> URL? {
    [
        home.appending(path: ".aerospace.toml"),
        (xdgConfigHome ?? home.appending(path: ".config/")).appending(path: "aerospace").appending(path: "aerospace.toml"),
    ].first { FileManager.default.fileExists(atPath: $0.path) }
}

/// What to tell a user whose only config is upstream's, or nil when there is nothing to say.
func upstreamConfigLeftBehindHint() -> String? {
    aerospaceConfigLeftBehind().map {
        "No AeroSpork config found, but \($0.path) exists. AeroSpork does not read AeroSpace's config; import it in Settings, or copy it to ~/\(configDotfileName)."
    }
}

/// The upstream config Settings offers to import, or nil. Only while AeroSpork has no config of its
/// own (`found` is the search `readConfig` runs), so an import never replaces one.
func upstreamConfigToImport(
    found: ConfigFile?,
    home: URL = FileManager.default.homeDirectoryForCurrentUser,
    xdgConfigHome: URL? = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].map { URL(filePath: $0) },
) -> URL? {
    guard found == .noCustomConfigExists else { return nil }
    return aerospaceConfigLeftBehind(home: home, xdgConfigHome: xdgConfigHome)
}

func upstreamImportBanner(_ source: URL) -> String {
    "No AeroSpork config exists, so the built-in defaults run. Your AeroSpace config, \(source.path), is not read. Import copies it, with AEROSPACE_* variables and aerospace commands renamed, and leaves the original as it is."
}

/// Copies upstream's config to `target`, created 0600 (`[exec.env-vars]` can hold secrets), with the
/// upstream names renamed, and leaves `source` as it is. A v1 file then goes through the same v2
/// rewrite as at startup, with its `.pre-v2` copy. Fails rather than replace a file at `target`.
/// The caller loads it, and the parse still warns about upstream-only keys.
@MainActor func importUpstreamConfig(from source: URL, to target: URL) -> Result<Void, String> {
    let text: String
    switch readConfigText(at: source) {
        case .success(let read): text = read
        case .failure(let reason): return .failure(reason)
    }
    func failure(_ what: String) -> String { "Can't create \(target.path): \(what)" }
    do {
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    } catch {
        return .failure(failure(error.localizedDescription))
    }
    let fd = open(target.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
    guard fd >= 0 else { return .failure(failure(String(cString: strerror(errno)).lowercased())) }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    do {
        try handle.write(contentsOf: Data(renamingUpstreamNames(text).utf8))
    } catch {
        try? FileManager.default.removeItem(at: target)
        return .failure(failure(error.localizedDescription))
    }
    migrateConfigToV2(at: target)
    return .success(())
}

/// The fixes `upstreamNameWarnings` asks for, on the same lines: `AEROSPACE_*` becomes `AEROSPORK_*`
/// and a call of the `aerospace` CLI becomes `aerospork`. Comment lines stay as they are.
@MainActor func renamingUpstreamNames(_ rawToml: String) -> String {
    rawToml.split(separator: "\n", omittingEmptySubsequences: false).map { (line: Substring) -> String in
        let line = String(line)
        if line.trimmingCharacters(in: .whitespaces).hasPrefix("#") { return line }
        return line.replacing("AEROSPACE_", with: "AEROSPORK_")
            .replacing(aerospaceCliCall) { $0.output.0.replacing("aerospace", with: "aerospork") }
    }.joined(separator: "\n")
}

/// Top-level keys only upstream has, merged into `configParser`. A migrated config usually carries
/// some, and an unknown top-level key is fatal -- so one of these used to cost the user the whole
/// config, which then fell back to the default keymap. Reported and ignored instead.
let upstreamOnlyKeyParsers: [String: any ParserProtocol<Config>] = [
    "config-version": Parser(\._handledElsewhere, ignored(
        "config-version is an AeroSpace setting. AeroSpork has one config schema and ignores it.")),
    "auto-reload-config": Parser(\._handledElsewhere, ignored(
        "auto-reload-config is an AeroSpace setting. AeroSpork always reloads a saved config, so it is ignored.")),
    "focus-follows-mouse": Parser(\._handledElsewhere, ignored(
        "focus-follows-mouse is an AeroSpace setting AeroSpork does not support. It is ignored.")),
]

/// The same severity as a deprecated key, without calling a key AeroSpork never had "deprecated".
private func ignored(_ message: String) -> @Sendable (TOMLValueConvertible, TomlBacktrace) -> ParsedToml<Void> {
    { _, backtrace in .failure(.deprecation(backtrace, message)) }
}

/// For upstream's newer `[[on-window-detected]] if = 'test %{...}'`. Still an error -- the rule cannot
/// be honoured -- but one that names the fix, where the generic "expected table" did not.
let upstreamStringIfMessage =
    "A string 'if' (AeroSpace's 'test %{...}' syntax) is not supported. Use a table instead: if.app-id = '...', or if.window-title-regex-substring = '...'"

/// Upstream-branded names on a line of config. Both fail without an error -- `$AEROSPACE_FOCUSED_WORKSPACE`
/// expands to nothing and `aerospace` is not on `PATH` -- so a migrated status-bar hook runs and does
/// nothing. A warning, not an error: the rest of the config is fine. Comment lines are skipped, so a note
/// about the rename does not warn about itself.
///
/// It runs on every parse, several times per autosave: a plain `contains` comes first, the regex is
/// built once, and each kind is one warning that lists its lines, where the banner had one per line.
@MainActor func upstreamNameWarnings(_ rawToml: String) -> [TomlParseError] {
    var variableLines: [Int] = []
    var cliLines: [Int] = []
    for (index, line) in rawToml.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
        let variable = line.contains("AEROSPACE_")
        guard variable || line.contains("aerospace") else { continue }
        if line.trimmingCharacters(in: .whitespaces).hasPrefix("#") { continue }
        if variable { variableLines.append(index + 1) }
        if line.contains(aerospaceCliCall) { cliLines.append(index + 1) }
    }
    var warnings: [TomlParseError] = []
    if !variableLines.isEmpty {
        warnings.append(.deprecation(.emptyRoot, "\(linesLabel(variableLines)): AEROSPACE_* variables are never set. AeroSpork exports AEROSPORK_* instead, for example AEROSPORK_FOCUSED_WORKSPACE."))
    }
    if !cliLines.isEmpty {
        warnings.append(.deprecation(.emptyRoot, "\(linesLabel(cliLines)): runs `aerospace`, which is AeroSpace's CLI. AeroSpork's is `aerospork`."))
    }
    return warnings
}

@MainActor private let aerospaceCliCall = #/(^|[^A-Za-z0-9_.-])aerospace\s/#

private func linesLabel(_ lines: [Int]) -> String {
    lines.count == 1 ? "Line \(lines[0])" : "Lines \(lines.map(String.init).joined(separator: ", "))"
}
