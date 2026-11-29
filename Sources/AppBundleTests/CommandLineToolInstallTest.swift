@testable import AppBundle
import XCTest

/// General offers "Install…" for the CLI only where a zip install left it off `PATH`. The privileged step
/// is never run here: these check the decision and the exact script it would run.
final class CommandLineToolInstallTest: XCTestCase {
    private let app = URL(filePath: "/Applications/AeroSpork.app")
    private let cli = "/Applications/AeroSpork.app/Contents/MacOS/aerospork-cli"

    private func offered(_ existing: Set<String>, bundle: URL? = nil) -> CommandLineToolInstall? {
        CommandLineToolInstall.offered(bundle: bundle ?? app, fileExists: { existing.contains($0) })
    }

    func testAZipInstallWithNoCliOnPathIsOffered() {
        assertEquals(offered([cli]), CommandLineToolInstall(cli: cli, link: "/usr/local/bin/aerospork"))
    }

    func testNothingIsOfferedWhenTheCliIsReachableOrHomebrewOwnsIt() {
        XCTAssertNil(offered([cli, "/usr/local/bin/aerospork"]))
        XCTAssertNil(offered([cli, "/opt/homebrew/bin/aerospork"]))
        XCTAssertNil(offered([cli, "/opt/homebrew/Caskroom/aerospork"]), "a cask install: Homebrew makes the link")
        XCTAssertNil(offered([cli, "/usr/local/Caskroom/aerospork"]))
        XCTAssertNil(offered([]), "a bundle with no CLI in it, as a debug build is")
    }

    func testTheScriptLinksTheBundlesCliAsRoot() {
        assertEquals(
            offered([cli])?.appleScript,
            #"do shell script "/bin/mkdir -p '/usr/local/bin' && /bin/ln -sf '/Applications/AeroSpork.app/Contents/MacOS/aerospork-cli' '/usr/local/bin/aerospork'" with administrator privileges"#,
        )
    }

    /// A path from the user's disk reaches a root shell: a quote in it must stay part of the path.
    func testAnAppPathWithQuotesCannotEscapeTheCommand() {
        let odd = URL(filePath: #"/Users/me/My "Apps"/it's/AeroSpork.app"#)
        let oddCli = odd.appending(path: "Contents/MacOS/aerospork-cli").path(percentEncoded: false)
        assertEquals(
            offered([oddCli], bundle: odd)?.appleScript,
            #"do shell script "/bin/mkdir -p '/usr/local/bin' && /bin/ln -sf '/Users/me/My \"Apps\"/it'\\''s/AeroSpork.app/Contents/MacOS/aerospork-cli' '/usr/local/bin/aerospork'" with administrator privileges"#,
        )
    }
}
