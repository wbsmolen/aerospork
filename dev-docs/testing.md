# Testing

This document describes the tests that exist, the seams they use, and what they cannot see.
[Issue #61](https://github.com/wbsmolen/aerospork/issues/61) records the test work that was planned,
what shipped, and what was dropped and why.

## Run the tests

```bash
AEROSPORK_SWIFT=xcrun ./run-tests.sh                                          # the full check
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift test     # Swift tests only
```

`run-tests.sh` builds, runs both test targets, checks the CLI, lints, and checks that the generated
files are current. `dev-docs/development.md` lists its steps and explains the toolchain rule.

The project has no CI service: `run-tests.sh` on your Mac is the check. Run it before you open a
pull request and again before you merge. It also runs `shellcheck` (`brew install shellcheck`).
`build-release.sh` builds the Release configuration, and `script/publish-release.sh` runs
`run-tests.sh` first.

## What the suite covers

There are two test targets, `AppBundleTests` and `CommonTests`. Both run with no windows, no
monitors and no Accessibility permission. This document gives no test count, because a count goes
stale. Run the suite to see it.

| Area | Where |
|---|---|
| Tree operations, normalization, focus order | `AppBundleTests/tree/`, `AppBundleTests/command/` |
| Each command | `AppBundleTests/command/*CommandTest.swift`, `List*Test.swift` |
| Layout geometry | `LayoutRecursiveTest` |
| Config parse, v1 to v2 migration, round trip | `AppBundleTests/config/` |
| The config writer: no-op saves, safety, backups, fuzz | `ConfigTest`, `ConfigurationWriterSafetyTest`, `ConfigSafety*Test`, `ConfigSafetyWriterFuzzTest` |
| Settings logic, pane metadata, render smoke of all seven panes | `UISettingsTest`, `UIKeysBindingsTest`, `UIRenderSmokeTest`, `SettingsApplyTest` |
| Shared Settings chrome | `UIChromeConsistencyTest` |
| Window, dialog and popup classification | `AxWindowKindTest` |
| AX writes and the frame no-op guard | `AxWriteTest` |
| Monitor fingerprints, including DisplayLink UUID matching | `MonitorFingerprintTest`, `MonitorIdentityTest` |
| Focus taken from macOS (#39) | `InvoluntaryFocusTest`, `FocusCacheTest` |
| Window rules, retries, declared workspaces (#40) | `WindowDetectionRetryTest`, `PersistentWorkspacesTest` |
| Workspace memory, away windows, native tabs | `WorkspaceMemoryTest`, `AwayWindowTest`, `NativeTabsTest` |
| The scratchpad | `ScratchpadTest` |
| The refresh scheduler and sessions | `RefreshSchedulerTest`, `ConcurrencyTest` |
| IPC: framing, real `AF_UNIX` sockets, exit codes | `CommonTests/SocketCodecTest`, `UnixSocketTest`, `CliConnectionTest`, `ServerProtocolTest` |
| CLI argument parsing and the command surface | `CommonTests/CmdArgsParsingTest`, `CliSurfaceTest`, `ShellCompletionGrammarTest` |
| Source rules: performance, branding, docs, design kit | `PerfInvariantsTest`, `BrandingTest`, `ReadmeExamplesTest`, `SiteInvariantsTest`, `DefaultConfigParityTest`, `DesignKitParityTest`, `ReleaseFeedTest` |

`dev-docs/architecture.md` names the test that pins each project rule.

## The seams

These seams let the suite run with no live window server:

- **The fake tree.** `TestApp` and `TestWindow` (`AppBundleTests/tree/`) stand in for `MacApp` and
  `MacWindow`. A test builds a real `Workspace` and `TilingContainer` tree from
  `TestWindow.new(...)`, runs real `Command` objects, and compares `layoutDescription`, a structural
  snapshot of the tree.
- **Layout geometry.** `LayoutTestWindow` records the frame that layout gives it instead of writing it
  through Accessibility. `LayoutRecursiveTest` runs `layoutWorkspace()` and checks each frame.
- **Monitors.** `testMonitors` (`model/Monitor.swift`) is a settable array. A test sets it to a two-
  or three-monitor arrangement, and `monitors`, `mainMonitor` and `sortedMonitors` read it.
  `fingerprint` is part of the `Monitor` protocol, so fingerprint resolution works on fake monitors.
- **Accessibility.** `AxWindowKindTest` and `AxWriteTest` use `FakeAxElement` to exercise the same
  attribute getters as macOS. Tests can omit attributes, disable controls and simulate failed writes.
- **AX errors.** `axErrorMeansDestroyed` is a pure function, so the meaning of each `AXError` is
  testable with no live element.
- **An app that does not answer.** `TestApp.shared.focusedWindowReadTimesOut` makes the focused-window
  read throw `NativeFocusUnknown`, as an app that misses the AX timeout does.
- **Source checks.** Some paths need a real `MacApp`. Tests such as `WorkspaceMemoryTest` and
  `WindowDetectionRetryTest` read the Swift source and check that a call is present or absent.
- **Shared state.** `setUpWorkspacesForTests` (`AppBundleTests/testUtil.swift`) resets the config,
  `testMonitors`, the workspaces and `TestApp.shared`. A test that changes the monitors needs no reset
  of its own, as long as every test that reads them calls `setUpWorkspacesForTests` or sets
  `testMonitors` first. `ParkPositionTest` does not touch the tree, so it sets `testMonitors` in its
  own `setUp`.

## Add a test

1. Write the test at the lowest layer that shows the bug. Most window bugs reproduce on the fake tree.
2. Put it next to the tests for that area: `command/`, `config/`, `model/`, `tree/`, or the top of
   `AppBundleTests/` for cross-cutting rules. Put a test of code in `Sources/Common/` in
   `CommonTests/`.
3. Call `setUpWorkspacesForTests()` in `setUp` when the test touches the tree.
4. Reset in `tearDown` any global that the test sets and that `setUpWorkspacesForTests` does not
   reset, such as `_prevFocusedWorkspaceName`. `DegradeInsteadOfDieTest`, `OpenSettingsTest` and `OwnWindowsAndSingleInstanceTest` do
   this. A flag such as `focusedWindowReadTimesOut` can also be reset with `defer`.
5. Cite symbols in comments and messages, not line numbers. A line number goes stale with the next
   edit.

## Add a window classification case

Keep raw Accessibility captures local. They can include document names, URLs, window titles and
details about other windows.

1. Find the window with `./run-cli.sh list-windows --all`. Inspect it locally with
   `./run-cli.sh debug-windows --window-id <id>`.
2. Add a `check` call in [AxWindowKindTest](../Sources/AppBundleTests/AxWindowKindTest.swift).
   Record the bundle ID, subrole, buttons and focus signals that matter. For a button, `nil` means
   absent and `false` means disabled. Replace any personal title with the sample title. Preserve
   the distinction between a missing title, an empty string and the literal `Window`.
3. Specify the expected window type and the independent dialog result. Check both against the
   intended behavior before trusting the values printed by `debug-windows`.
4. Run `xcrun swift test --filter AxWindowKindTest`.

## What the suite cannot see

- **Live Accessibility.** No test in `run-tests.sh` drives another app's `AXUIElement`. `MacApp.forTests()` is
  the test process itself as an app, with its own AX thread and no subscriptions: it shows what `MacApp` does with
  its thread, its jobs and `timedOutThisPass`, but no app under test stops answering or lists a window. A test of
  the socket uses `socketpair` or a socket in a temporary directory, not the running app's.
  [The live e2e tier](#the-live-e2e-tier) drives a real app, on request.
- **Native-control pixels.** `ImageRenderer` forces each pane body to evaluate, but it cannot draw a
  grouped `Form` faithfully without a window. Review the Settings window by eye.
- **Monitor timing.** A virtual display sends one clean notification. A real DisplayLink dock sends a
  burst as it connects and settles, which only the hardware shows.
- **The first-run permission flow.**

## The live e2e tier

`run-e2e.sh` drives a debug copy against throwaway windows and asserts on the CLI's answers. It
encodes the table below. It runs on request only: `run-tests.sh` never runs it, and nothing else
does. It needs a Mac where someone can watch it:

- Accessibility permission for `AeroSpork-Debug`. `script/e2e/require-ax.sh` launches the bundle
  and fails at once with the steps to grant it when it does not answer, instead of waiting on a
  dialog. A shell cannot ask `AXIsProcessTrusted` about another bundle, so it reads the answer from
  the socket: the app checks permission before it opens it.
- No debug copy running. A running release copy stops the run, unless you pass `--quit-release`,
  which quits it for the run and opens it again at the end.
- A few minutes in which nobody uses the Mac. The debug copy takes over every window, not only the
  test windows, and a virtual panel joins the display arrangement for the monitor cases.

```bash
./run-e2e.sh --list                   # the cases, and what each asserts
./run-e2e.sh --quit-release           # every case but lock
./run-e2e.sh --quit-release sticky    # the cases named
./run-e2e.sh --quit-release --lock    # and the lock case, which locks your session: you unlock it
```

The run builds the debug bundle (`--no-build` skips that) and the helpers in `script/e2e/` into
`.debug/e2e/`. It binds no key, and it uses a config of its own through `--config-path`. It still
backs up `~/.aerospork-debug.toml` and puts it back byte for byte. On exit, also on Ctrl-C, it ends
every test window, virtual panel and stream, and quits the debug copy, whose quit cleanup puts every
window back on screen. It prints one line for each failed assertion and exits non-zero when any
case fails.

The windows are a throwaway AppKit app (`script/e2e/probe-app.swift`), never your own apps. The
monitor cases use `script/e2e/vdisp.m`, a `CGVirtualDisplay` with a fixed serial, so it comes back
with the same UUID. `script/e2e/with-virtual-display.sh <x> <y> -- <command>` gives a running debug
copy one such panel for the length of a command. macOS snaps a panel to the nearest edge, so the
panel case skips when both of its spots, `E2E_PANEL_A` and `E2E_PANEL_B`, snap to one origin.

## Live checks before a release

These checks use a debug copy and the CLI at `.debug/aerospork`. `./run-e2e.sh` runs each one that
names a case. Two techniques do most of the work:

- `kill -STOP <pid>` and `kill -CONT <pid>` on a real app make each AX call to it miss the 1 s
  timeout (`.cannotComplete` on macOS 26 and 27).
- `list-workspaces --focused` and `list-windows --workspace N --count` give the result with no
  screenshot.

| Scenario | Action | Expected result | Case |
|---|---|---|---|
| The focused window closes, and macOS focuses a window on another workspace (#39) | Windows of one app on workspaces 1 and 3. Press ⌘W on workspace 1. | `list-workspaces --focused` stays `1`. | `close-focus` |
| An app is too busy to answer during a switch (#39) | `kill -STOP` the focused app, run `workspace 2`, wait 3 s, `kill -CONT` | The focused workspace stays `2` for 5 s. | `busy-app` |
| Empty declared workspaces (#40) | `workspaces = "1-9"` and no `mod` | `list-workspaces --all` lists 1 to 9 at launch. | `declared-workspaces` |
| A rule applies with no click (#40) | Open an app with a rule to workspace 3. Again with `kill -STOP` right after launch. | `list-windows --workspace 3 --app-bundle-id <id> --count` is 1 within 10 s. | `window-rule` |
| Settings comes to the front (#40) | `open-settings` from Terminal, then `workspace 2` | `lsappinfo front` names the app. The window is still on screen. | `settings-front` |
| One copy at a time | Run the binary of the bundle while it runs. | stderr says so. `pgrep -x AeroSporkApp` counts 1. | `one-copy` |
| Workspace-change variables (#40) | `on-focused-workspace-changed = ['exec-and-forget echo "$AEROSPORK_PREV_WORKSPACE>$AEROSPORK_FOCUSED_WORKSPACE" >> /tmp/ws.log']` | Each switch logs both names. | `workspace-env` |
| A status bar's stream while nothing happens (1.4.0) | `subscribe --all`, 35 s of silence, `workspace 4`, `workspace 5`, then `enable off` | The stream outlives the 30 s frame timeout and prints `focused-workspace-changed`. `enable off` ends it with exit 1 and the reason on stderr. | `subscribe` |
| A sticky window when its workspace moves (1.4.0) | A tiled window and a sticky one on the focused workspace, then `move-workspace-to-monitor` to the other monitor | The workspace and the tiled window go. The sticky window stays on its monitor, on the workspace that monitor shows now. Focus stays on the tiled window. | `sticky` |
| The scratchpad (1.5.0) | `move-node-to-scratchpad`, `scratchpad`, `scratchpad`, quit, launch | Put away, the window is on no workspace. Shown, it floats on the focused workspace and has focus. The quit cleanup puts it on the main monitor, and after the launch it is in the scratchpad again. | `scratchpad` |
| A panel comes back at another origin (1.5.1) | A panel shows workspace 7, focus is on another monitor. Remove the panel, add it back somewhere else with the same UUID. | The window on 7 is kept while the panel is away, and the panel shows 7 again. | `panel-return` |
| The lock screen (1.5.1) | Two windows, lock the screen, close one of them while locked, unlock | Both stay while locked, the closed one goes, and the other is still there after the unlock. | `lock` |
| The socket paths | A framed request through `$(getconf DARWIN_USER_TEMP_DIR)<bundle-id>.sock`, then through `/tmp/<bundle-id>-<user>.sock` | Both answer, and the per-user folder is mode 700. | `socket-paths` |
| Verbose tracing with no restart | `log stream --level debug`, `debug-log on`, two switches, `debug-log off`, two switches | Debug records arrive while it is on and stop after `off`. | `debug-log` |
| Window frames for scripts | A tiled window, a floating one, and one on a hidden workspace | `%{window-x}`, `%{window-y}`, `%{window-width}` and `%{window-height}` print the first two frames, and `null` for the third in `--json`. | `geometry` |
| The layout event | `subscribe window-layout-changed`, then `layout floating` and `layout tiling` on a window | Each change sends `window-layout-changed`. | `layout-event` |

Then do these passes by hand:

- **DisplayLink.** With a real dock: pin a workspace by `uuid`, unplug and replug the dock, and check
  that the workspace comes back to the same panel.
- **Settings.** On the current macOS release, open each pane in light and dark appearance, at the
  ideal and the minimum window size, and use each control once.
