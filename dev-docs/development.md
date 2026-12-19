# Development

This document tells you how to build AeroSpork from source, which script does what, how signing and
notarization work, and how to cut a release. `CONTRIBUTING.md` is the short path to a first pull
request. This document is the reference behind it.

## Toolchain

Use the Xcode that matches your macOS version, and build through Xcode's toolchain.

1. Install Xcode from the [App Store](https://apps.apple.com/us/app/xcode/id497799835). On a beta
   macOS, install the matching Xcode beta. For example, on macOS 27 use Xcode 27.0.
2. Point the build at that Xcode. Use one of these two ways:
   - Select it for the whole machine: `sudo xcode-select -s /Applications/Xcode.app`.
   - Select it for one command: put `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`
     before the command.
3. Run the scripts. They build through `xcrun` by default:

   ```bash
   AEROSPORK_SWIFT=xcrun ./run-tests.sh
   AEROSPORK_SWIFT=xcrun ./build-debug-app.sh
   DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test   # Swift tests only
   ```

> [!NOTE]
> Every script sources `script/setup.sh`. Its `swift` function runs `xcrun swift`, so the Xcode
> that step 2 selected builds everything. `AEROSPORK_SWIFT=xcrun` asks for the same thing
> explicitly: the commands in these documents keep it, and it is safe to drop.
> `AEROSPORK_SWIFT=swiftly` is the only opt-in to `swiftly run swift`, the toolchain that
> [swiftly](https://github.com/swiftlang/swiftly) and `.swift-version` pin. Having swiftly installed
> does not change the choice.

> [!WARNING]
> If the toolchain does not match the macOS SDK, `swift build` can stop at 0 compiled files and use
> 100% CPU with no error. The swiftly toolchain that `.swift-version` pins does this on a beta macOS,
> on the TOMLKit manifest, which is why it is opt-in. If a build makes no progress for a minute, stop
> it, unset `AEROSPORK_SWIFT=swiftly`, and check that step 2 selected the Xcode for your macOS.

`script/setup.sh` sources `script/preflight-toolchain.sh`, so every script checks the toolchain
first, in under a second, and stops with the fix when one of these is true:

- No developer directory is selected, or it is the Command Line Tools and not Xcode.
- The selected Xcode has no usable macOS SDK, or its SDK is older than the running macOS.
- `AEROSPORK_SWIFT=swiftly` on a beta macOS (a build number that ends in a letter).
- `swift --version` fails, or its major.minor is not the one in `.swift-version`. `TOOLCHAINS` can
  cause this too.

A script that passes exports `AEROSPORK_PREFLIGHT_DONE`, so the scripts it runs do not check again.
When a new Xcode ships a newer Swift on purpose, update `.swift-version`. To skip the check for a
toolchain you know works, set `AEROSPORK_SKIP_PREFLIGHT=1`.

## Dependencies

Xcode is the only thing you must install. The scripts download the rest.

`script/install-dep.sh` downloads pinned versions of SwiftFormat, SwiftLint and XcodeGen into
`.deps/`, checks each download against its SHA-256 sum, and does it again only when the pin changes.
`run-tests.sh`, `format.sh` and `generate.sh` call it with the flag they need. It also installs
complgen (with `cargo`) and the Ruby gems (with `bundler`) when a script asks for them. To install
everything at once, run `./script/install-dep.sh --all`.

Some scripts need tools that `install-dep.sh` does not install:

| Tool | Needed by | Install |
|---|---|---|
| Ruby (`.ruby-version`) and bundler | `build-docs.sh` (asciidoctor for the site and the man pages) | `rbenv install "$(cat .ruby-version)"`, then `bundler install` |
| Rust (`cargo`), bash, fish | `build-shell-completion.sh` | [rustup](https://www.rust-lang.org/tools/install), then `brew install bash fish` |
| xcbeautify (optional) | `build-release.sh`, for a readable Xcode log | `brew install xcbeautify` |
| swiftly (optional) | `script/setup.sh`, only when `AEROSPORK_SWIFT=swiftly` | `brew install swiftly` |
| `gh`, `gcloud`, `python3` | `script/publish-release.sh`, and `script/deploy-site.sh` (`gcloud`, `python3`) | `brew install gh`, `brew install --cask gcloud-cli`, then `gcloud auth login`. `python3` comes with Xcode |

`script/setup.sh` replaces `PATH` with `.deps/bin:/bin:/usr/bin` so that a build cannot use whatever
else is installed. It links each tool in this table into `.deps/bin` when it finds the tool.

`Package.resolved` pins the Swift packages, Sparkle and TOMLKit, to exact revisions. `generate.sh`
copies it into `aerospork.xcodeproj`, because Xcode reads the pins of the workspace and not those of
the local package. `build-release.sh` builds the CLI and the app from those pins only, and fails if
the checkouts under `.xcode-build/SourcePackages` are not the pinned revisions. To move a package,
change `Package.swift`, run `swift package update <name>`, and commit the new `Package.resolved`.

## Scripts

| Script | What it does | Output |
|---|---|---|
| `build-debug.sh` | Builds the app, the CLI and both test targets with one SwiftPM build. Xcode is not involved. | `.debug/aerosporkApp`, `.debug/aerospork` |
| `build-debug-app.sh` | Runs `build-debug.sh`, then assembles and signs a debug `.app` bundle with Sparkle, `Info-Debug.plist`, the default config and the icon. A debug copy needs the bundle to get Accessibility permission. | `.debug/AeroSpork-Debug.app` |
| `launch-debug-app.sh` | Opens the debug bundle. It builds the bundle first if it does not exist. | — |
| `run-debug.sh` | Builds only the app, then runs the bare binary `.debug/aerosporkApp` in the terminal. Arguments go to the binary. | — |
| `run-cli.sh` | Builds only the CLI, then runs it. Arguments go to `aerospork`. | — |
| `run-tests.sh` | The full check. See [What run-tests.sh checks](#what-run-testssh-checks). | — |
| `run-e2e.sh` | The live e2e tier, on request only: a debug copy, throwaway windows, assertions on the CLI. `--list` prints the cases. See `dev-docs/testing.md`, "The live e2e tier". | `.debug/e2e/` |
| `format.sh` | Runs SwiftFormat, which rewrites files in place, then SwiftLint, which only reports. | — |
| `generate.sh` | Regenerates the `*Generated.swift` files and `aerospork.xcodeproj`. `--ignore-xcodeproj` skips the project. `--all` regenerates everything. | — |
| `build-docs.sh` | Builds the site and the man pages from `docs/`. | `.site/`, `.man/` |
| `build-shell-completion.sh` | Regenerates the completions from `grammar/commands-bnf-grammar.txt`. The output is in git. To try it, run `source ./shell-completion/zsh/_aerospork`. | `shell-completion/` |
| `build-release.sh` | Builds the universal Release configuration with Xcode, signs it, and notarizes it when it can. `--build-version X.Y.Z` sets the version. `--arch-only` builds for this Mac's architecture only and never notarizes: a smoke check of the Release configuration. | `.release/` |
| `install-from-sources.sh` | Runs `build-release.sh`, then installs the result as the `aerospork-dev` Homebrew cask. `--dont-rebuild` skips the build. | — |
| `script/publish-release.sh` | Cuts a release. See [Cutting a release](#cutting-a-release). | — |
| `script/deploy-site.sh` | Deploys `updates-site/` and `.site/` to the hosted site. `publish-release.sh` calls it. | — |
| `script/reset-accessibility-permission-for-debug.sh` | Removes the Accessibility grant of the debug bundle ID, so that macOS asks again. | — |
| `script/clean-project.sh` | Deletes build output and every ignored file except your own state folders, then runs `generate.sh`. | — |

> [!CAUTION]
> `install-from-sources.sh` uninstalls the `aerospork` and `aerospork-dev` Homebrew casks before it
> installs the new build. Your config stays, but the installed app is replaced.

### What run-tests.sh checks

`run-tests.sh` runs these steps in order and stops at the first failure:

1. `generate.sh --all`. The script records `git status` before this step and compares it right after.
   If the tree changed, the generated files are out of date: commit what `generate.sh` wrote. Local
   work and untracked files do not fail it.
2. `swiftformat --lint`, `swiftlint lint`, `shellcheck -S warning ./*.sh script/*.sh script/git-hooks/* script/e2e/*.sh`,
   `py_compile` of `script/*.py`, and the self-check of `script/release-notes-html.py`. None of them
   rewrites a file.
3. `build-debug.sh`, then a count of build warnings, which never fails the run.
4. Smoke checks of the CLI: `-h`, `--help`, `-v` and `--version`.
5. `swift test --skip-build`, which runs `AppBundleTests` and `CommonTests` from the build of step 3.
   The run fails unless `AppBundleTests` actually ran.
6. A second comparison with the `git status` of step 1. If it fails, "A test wrote into the tree":
   a test created or changed a file in the repository, which regenerating will not fix. Find the test.

The project has no CI service. `build-release.sh` is the only build of the Release configuration.
A release pull request runs `AEROSPORK_SWIFT=xcrun ./build-release.sh --arch-only` once, so that a
Release-only compile error or a signing fault shows up in minutes and not at publish time.

## Run a debug copy

The debug build has its own bundle ID (`com.wbs.aerospork.debug`), its own config
(`~/.aerospork-debug.toml`), its own CLI socket and its own log subsystem. Your release config is not
touched.

> [!WARNING]
> Quit the installed AeroSpork before you start a debug copy. The single-instance check
> (`initAppBundle.swift`) looks only for its own bundle ID, so the debug copy and the release copy
> both start, and both move the same windows. To recover, quit one of the two.

1. Quit the installed AeroSpork.
2. Run `AEROSPORK_SWIFT=xcrun ./build-debug-app.sh`.
3. Run `./launch-debug-app.sh`.
4. When macOS asks, give Accessibility permission to AeroSpork-Debug. AeroSpork quits after the
   prompt. Run `./launch-debug-app.sh` again.
5. Send commands with `./run-cli.sh <command>`.

When you finish, quit the debug copy and open the installed AeroSpork again.

## Read a debug build's logs

The debug build writes to the `com.wbs.aerospork.debug` subsystem, and its process is `AeroSporkApp`.
For a release build, the subsystem is `com.wbs.aerospork` and the process is `AeroSpork`.

To read the always-on records of the last hour:

```bash
log show --last 1h --predicate 'subsystem == "com.wbs.aerospork.debug"' --style compact
```

To see the verbose trace, stream the log and switch the trace on in the running debug copy:

```bash
log stream --debug --predicate 'subsystem == "com.wbs.aerospork.debug"'   # in one terminal
./run-cli.sh debug-log on                                                # in another; off when you finish
```

To trace from launch, set `AEROSPORK_DEBUG_LOG` and restart the debug copy instead:

1. Run `launchctl setenv AEROSPORK_DEBUG_LOG 1`.
2. Restart the debug copy, so that it gets the variable. Wait for the old process to exit, or `open`
   brings back the old one without the variable:

   ```bash
   killall AeroSporkApp; while pgrep -qx AeroSporkApp; do sleep 0.2; done; open .debug/AeroSpork-Debug.app
   ```

3. Run `log stream --debug --predicate 'subsystem == "com.wbs.aerospork.debug"'`.
4. Reproduce the problem.
5. When you finish, run `launchctl unsetenv AEROSPORK_DEBUG_LOG` and restart the debug copy.

Do not use `open -a AeroSpork` for a debug copy. That command opens the release app next to it.

`debugLog` writes the trace at the `.debug` level, which the unified log does not keep. `log show` cannot
find it later, so start `log stream` before you reproduce the problem. In Console.app, filter by the
subsystem and enable **Action > Include Debug Messages**. `dev-docs/architecture.md`, "Logging",
explains the two channels.

To count the apps that move a parked window without a `kAXMoved` or `kAXResized` notification, switch
the trace on as above, then leave this running during normal use:

```bash
log stream --debug --predicate 'subsystem == "com.wbs.aerospork.debug" AND eventMessage CONTAINS "Parked window moved without a notification"'
```

The message names the app's bundle ID and the window ID, for example
`Parked window moved without a notification: com.apple.Terminal window 1234 was at (100.0, 100.0), parked at (-799.0, 900.0)`.
The check that follows AeroSpork's own park write never counts, since that write notifies too.

## Code signing

`script/signing-identity.sh` finds signing identities in your keychain. `generate.sh`,
`build-debug-app.sh` and `build-release.sh` use it. No identity is written into the repository.

**The bare SwiftPM binary** (`.debug/aerosporkApp`) is not signed.

**The debug bundle** needs no certificate of your own. `build-debug-app.sh` signs it with a Developer ID
Application identity, or with an Apple Development identity when there is no Developer ID. Set
`AEROSPORK_CODESIGN_IDENTITY` to choose a different identity. Without an identity, it signs
ad hoc. An ad-hoc signature derives the designated requirement from the code hash, so macOS treats
each rebuild as a new app and asks for Accessibility permission again. An Apple Development
certificate keeps the requirement stable across rebuilds.

**A release build** needs an Apple Development certificate at minimum. `build-release.sh` reads
`DEVELOPMENT_TEAM` from the `OU` field of the certificate, not from the `(XXXXXXXXXX)` in its common
name. On an Apple Development certificate, that part of the name is the ID of an API key, so a team
read from the name looks correct and then fails at signing. `build-release.sh` fails before the
universal build when it finds no identity.

**Sparkle** puts a framework with its own helpers in `Contents/Frameworks`. `build-release.sh`
copies it with `cp -R`, which keeps the symlinks of the framework, removes the Downloader and Installer
XPC services, which only a sandboxed app uses, and signs the nested code deepest first before it seals
the bundle. It then checks that each nested Mach-O file has its own signature.

**The Sparkle keys** `SUFeedURL` and `SUPublicEDKey` come from the `info:` `properties:` block in
`project.yml`. Do not move them to `INFOPLIST_KEY_*` settings. Xcode accepts that prefix only for keys
it knows, and drops other keys with no error. `build-release.sh` checks that both keys are in the
finished bundle.

### Notarization

To distribute a build outside the Mac App Store, you need a **Developer ID Application**
certificate. Two other certificate types do not work:

- **Apple Distribution** is for the Mac App Store. Apple does not notarize it, and Gatekeeper blocks a
  downloaded build signed with it. Xcode lists it directly above the certificate you need.
  `warn_if_only_app_store_distribution` reports this at build time.
- **Apple Development** signs a build that runs on your Mac. Gatekeeper blocks it on every other Mac.

The App Store Connect API cannot create a Developer ID certificate. It answers
`403 This operation can only be performed by the Account Holder`. Create the certificate in Xcode:
**Xcode > Settings > Accounts > Manage Certificates > + > Developer ID Application**. Xcode shows that
entry only when the Apple ID is the Account Holder of the team. If the entry is missing, select the
correct account.

Store a notary credential once. An App Store Connect API key is better than an app-specific password,
because one key works for all your projects:

```bash
xcrun notarytool store-credentials aerospork-notary \
  --key <AuthKey_XXXXXXXXXX.p8> --key-id <key id> --issuer <issuer uuid>

export AEROSPORK_NOTARY_PROFILE=aerospork-notary
```

Without a Developer ID certificate or without `AEROSPORK_NOTARY_PROFILE`, `build-release.sh` signs
the build, skips notarization and says so. The local build works. Only distribution is blocked.

To check a finished build, use Apple's preflight check. It is stricter than `codesign -v`:

```bash
syspolicy_check distribution .release/AeroSpork.app
```

## Cutting a release

`script/publish-release.sh` builds, tags and publishes a release, signs the appcast, deploys the site
and updates the Homebrew tap. It needs a Developer ID certificate, a notary profile, and the `gh`,
`gcloud` and `python3` tools.

1. Write the release notes under `## Unreleased` in `CHANGELOG.md`, then rename that heading to
   `## X.Y.Z (YYYY-MM-DD)`. The script reads that section and stops if it is missing or empty. It
   converts the notes to HTML for the update dialog with `script/release-notes-html.py`. To wrap a
   bullet, indent its next lines.
2. Merge the changelog to `main`, and switch to a clean, up-to-date `main`. Before it builds, the
   script refuses a tree with uncommitted or untracked files, a HEAD that is not `origin/main`, an
   `updates-site/appcast.xml` that differs from the live feed (the previous release's appcast PR has
   not merged), a version that is not above the newest in the feed, and a `vX.Y.Z` tag that exists
   but is not at HEAD. A tag at HEAD is reused, so you can run the script again when a step before
   the site deploy fails. The script never replaces a release asset: it keeps one whose bytes are
   this build's, and stops before the tag on one that differs. A rebuild is signed again, so if the
   failed run uploaded its archives, delete them first (`gh release delete-asset vX.Y.Z <file>`). Restore
   `updates-site/appcast.xml` first (`git checkout updates-site/appcast.xml`) if the run got as far as
   signing it. Once the deploy has landed, the live feed names the new version and the script refuses
   to run again; what is left is the appcast pull request.
3. Run the script:

   ```bash
   AEROSPORK_NOTARY_PROFILE=aerospork-notary \
   DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer AEROSPORK_SWIFT=xcrun \
   script/publish-release.sh --build-version X.Y.Z
   ```

4. Commit `updates-site/appcast.xml` exactly as the script leaves it, on a branch, and merge it with
   a pull request titled "Publish X.Y.Z in the appcast".

The script takes these flags:

| Flag | Meaning |
|---|---|
| `--build-version X.Y.Z` | Required. The version to build and tag. |
| `--notes-file <file>` | A Markdown file with the release notes. When you leave it out, the script reads the version's section of `CHANGELOG.md`, and stops before it tags anything if that section is empty. |
| `--cask-git-repo-path <dir>` | A local checkout of the Homebrew tap to update. |

The script makes two archives, and a release needs both:

- `aerospork-vX.Y.Z.zip` is the package that Homebrew and a manual install use.
- `AeroSpork-X.Y.Z.zip` is the Sparkle update archive, with the `.app` at the root. Sparkle refuses
  the other archive.

Before it tags anything, the script runs `run-tests.sh`, builds the release, and checks that both
unpacked archives pass `stapler validate` and `spctl`. After it publishes, it checks that the appcast
signature matches the asset that GitHub serves, that GitHub serves the same bytes of the distribution
zip that the build made, and that the hosted site serves the signed feed. The cask hashes the local
zip, not a download.

> [!WARNING]
> Never edit `updates-site/appcast.xml` by hand. Builds set `SURequireSignedFeed`, so a client
> refuses a feed whose signature does not match. The failure has no visible error: clients report an
> error for 20 days and offer no update. To change the feed, re-sign it with Sparkle's `sign_update`
> and deploy it again.

## Editors

**Xcode.** Open `Package.swift` with **File > Open**, not `aerospork.xcodeproj`. The SwiftPM project
is lighter. Only the `*release*.sh` scripts use the Xcode project, which `generate.sh` writes from
`project.yml`.

In Xcode, set **Edit Scheme > Options > Console** to **Terminal**. Then macOS asks Terminal for
Accessibility permission once. With the Xcode console, macOS asks again after each rebuild, because
the binary that Xcode runs is not signed.

**Other editors.** Any editor with [sourcekit-lsp](https://github.com/apple/sourcekit-lsp) works.
To attach a debugger without Xcode, use `lldb`.

**Other tools.**

- Accessibility Inspector, which comes with Xcode, shows the accessibility properties of a window.
- [DeskPad](https://github.com/Stengo/DeskPad) and [BetterDisplay 2](https://github.com/waydabber/BetterDisplay)
  emulate more monitors. For DisplayLink behavior, use a real DisplayLink dock.

## When the build goes wrong

- **The build stops at 0 compiled files and uses 100% CPU.** The toolchain does not match the SDK.
  See [Toolchain](#toolchain).
- **macOS asks for Accessibility permission after each rebuild.** The bundle has an ad-hoc signature.
  See [Code signing](#code-signing).
- **Accessibility is granted, but the debug copy does not manage windows.** A stale grant can stay
  after a signature change. Run `script/reset-accessibility-permission-for-debug.sh`, then launch the
  debug copy and grant permission again.
- **`run-tests.sh` says "This run changed the tree".** The generated files are out of date. Run
  `./generate.sh --all` and commit what it changes.
- **Nothing else works.** Run `script/clean-project.sh`.

> [!CAUTION]
> `script/clean-project.sh` refuses to run on a tree with uncommitted changes. It then deletes every
> ignored file except `.local`, `.claude`, `.serena`, `.agents` and `AGENTS.md`, and the Xcode
> DerivedData of the project. Other local files in ignored paths are lost. Commit or move them first.
