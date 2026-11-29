import Foundation

/// The CLI link a zip install lacks, for General's "Install…".
///
/// The Homebrew cask links `aerospork` onto `PATH`. The release zip cannot, and the guide's way was a
/// `sudo ln` typed by hand into a folder that a new Apple silicon Mac does not have.
struct CommandLineToolInstall: Equatable {
    /// The CLI inside the app bundle.
    let cli: String
    /// Where the link goes.
    let link: String

    static let linkDirectory = "/usr/local/bin"
    /// Where a shell finds `aerospork`: macOS's folder, and Homebrew's on Apple silicon.
    static let pathDirectories = [linkDirectory, "/opt/homebrew/bin"]
    /// A cask install. Its link is Homebrew's to make and to repair.
    static let caskrooms = ["/opt/homebrew/Caskroom/aerospork", "/usr/local/Caskroom/aerospork"]

    /// The link to offer, or nil: a bundle with no CLI in it (a debug build), an `aerospork` already on
    /// one of the usual paths, or a Homebrew install. `fileExists` follows links, so a link left
    /// dangling by a moved app counts as missing, and `ln -sf` replaces it.
    static func offered(
        bundle: URL = Bundle.main.bundleURL,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
    ) -> CommandLineToolInstall? {
        let cli = bundle.appending(path: "Contents/MacOS/aerospork-cli").path(percentEncoded: false)
        guard fileExists(cli),
              !pathDirectories.contains(where: { fileExists("\($0)/aerospork") }),
              !caskrooms.contains(where: fileExists) else { return nil }
        return CommandLineToolInstall(cli: cli, link: "\(linkDirectory)/aerospork")
    }

    /// The AppleScript that makes the link as root. `with administrator privileges` is the standard
    /// macOS password prompt, and the only privileged step there is: no helper tool stays installed.
    var appleScript: String {
        let shell = "/bin/mkdir -p \(shellQuoted(Self.linkDirectory)) && /bin/ln -sf \(shellQuoted(cli)) \(shellQuoted(link))"
        return "do shell script \(appleScriptQuoted(shell)) with administrator privileges"
    }

    /// Asks for the password and makes the link. `osascript` in its own process, not `NSAppleScript`:
    /// the prompt waits for the user, and the main thread runs the window manager meanwhile. `done` gets
    /// nil on success or when the user cancels the prompt, and the reason otherwise.
    func run(done: @escaping @MainActor @Sendable (String?) -> Void) {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/osascript")
        process.arguments = ["-e", appleScript]
        let errors = Pipe()
        process.standardError = errors
        process.terminationHandler = { process in
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            // -128 is "User canceled": a choice, not a failure.
            let failure: String? = process.terminationStatus == 0 || message.contains("(-128)") ? nil : message
            Task { @MainActor in done(failure) }
        }
        do {
            try process.run()
        } catch {
            Task { @MainActor in done(error.localizedDescription) }
        }
    }
}

private func shellQuoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

private func appleScriptQuoted(_ s: String) -> String {
    "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
}
