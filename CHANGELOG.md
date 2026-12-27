# Changelog

Notable changes to AeroSpork, newest first. This file starts at version 1.2.0. The notes for earlier releases are on the [releases page](https://github.com/wbsmolen/aerospork/releases).

<!--
How to write this file. script/publish-release.sh reads the section of the version that it publishes, and that section becomes the update dialog and the GitHub release.

- Write each bullet on one line. `script/release-notes-html.py` keeps an indented continuation line inside its bullet, but one line per bullet is easier to review.
- Add a change to "Unreleased" in the pull request that makes it. Before a release, rename "Unreleased" to "X.Y.Z (YYYY-MM-DD)" and add a new empty "Unreleased" above it. The release script stops when the section of the version is missing or empty.
- Start a version with one sentence about the change that a user notices first. Do not copy a bullet.
- Use these headings, in this order, and leave out a heading with no items: Upgrade notes, Added, Changed, Fixed, Security. In a large release, group the items under a heading in themes with "####".
- Name the effect on the user, not the mechanism. Not: "A refresh no longer asks LaunchServices for each app's name." Yes: "Each refresh does less work, so AeroSpork uses less CPU while windows change."
- Write one change in each bullet. Make the thing that the user touches the subject. Do not write "we", and do not use contractions.
- An upgrade note puts the condition first, then the action: "If a script reads the old output, change the script to read the new table."
- Do not reword a published section. The GitHub release and the appcast keep their own copies. Fix only a factual error.
-->

## Unreleased

## 1.7.8 (2026-12-26)

This update fixes dividers that snapped back after a quick drag and windows that overlapped when several opened at once.

### Fixed

- AeroSpork now uses the window’s final size even when the app reports it just after you release the mouse.
- Dividers stay in place when a split falls between two points, including on displays above or to the left of the main screen.
- When several windows open together, AeroSpork can stack adjacent pairs from the same app if that makes the whole row fit.
- Dragging a divider past the minimum widths of neighboring windows can now stack them even when they started side by side. Drag back to the starting point before releasing to keep the original arrangement.

## 1.7.7 (2026-12-26)

You can now make room for a wider window even when its neighbors have reached their minimum width.

### Changed

- If a row blocks a divider, dragging past the limit can stack the windows when you release the mouse. The column must hold windows of one app and have room for the stack.

### Fixed

- Dragging a divider back to its starting point cancels the resize.
- Resize shortcuts and the `resize` command start from the visible split. When a window reaches its minimum size, reversing direction moves the divider on the first step.
- Resizing tiles inside an accordion accounts for its padding.

## 1.7.6 (2026-12-26)

Switching to an empty workspace is more reliable when an app takes time to report which window has focus.

### Fixed

- An empty workspace stays selected when the app you left briefly reports no focused window and then names the same window again (#102).
- Cmd-Tab can return to a window even if an earlier request to focus it expired without an answer.

## 1.7.5 (2026-12-25)

Closing a window from the keyboard can no longer hit one behind the window that you type in, and a crash when an app quits is fixed.

### Fixed

- `close` and `close-all-windows-but-current` no longer close a window behind the one that you type in. When AeroSpork does not manage that window, such as its own Settings window or a popup, they close nothing. In a terminal, they also report an error.
- AeroSpork no longer crashes when an app quits before its Accessibility cleanup can run. Thanks to @tadelv for the fix (#101).
- A quick switch through a workspace with windows to an empty one no longer jumps back when the app on the way answers late. Thanks to @tadelv for the report (#102).
- A new display in the place of a disconnected one no longer takes an empty workspace that waits for the disconnected display. Thanks to @tadelv for the fix (#103).

## 1.7.4 (2026-12-22)

A window that AeroSpork refused to tile until you restarted it, and a click that brought another app forward, are both fixed.

### Fixed

- A window no longer stays unmanaged after its app was too busy to answer AeroSpork in time. AeroSpork takes the window the next time that it looks, with no restart. Thanks to @globalshrug for the report and the trace (#97).
- A click on a window that AeroSpork does not manage, on another display, no longer brings a different app in front of it (#97).
- When a window closes while you type in one that AeroSpork does not manage, such as its own Settings window, AeroSpork no longer brings another app forward.
- A drag that starts on one display and ends on another no longer moves focus to the second display. Neither does a click on the menu bar of the second display.
- When several displays have fullscreen windows, a move now prefers the window behind the fullscreen app on the focused workspace. An app's own fullscreen window no longer redirects focus to one of its other windows.

## 1.7.3 (2026-12-19)

In-app updates now use the latest Sparkle, with its security fixes.

### Security

- In-app updates use Sparkle 2.11.0, which adds Sparkle's own security fixes for update links and feed handling.

## 1.7.2 (2026-12-19)

A window behind a fullscreen app, such as a browser behind a fullscreen video, can now be moved to another workspace.

### Changed

- Verbose tracing now says why a key binding's command failed.

### Fixed

- A window behind another app's native fullscreen window, such as a browser behind a fullscreen video, now moves when you bring its app to the front and run the move. Before, the move failed without a message. Thanks to @globalshrug for the report and the trace that found the cause (#82).

## 1.7.1 (2026-12-12)

Workspace switches are more reliable when an app is slow to respond, and diagnostics include fewer details from your config.

### Changed

- Verbose tracing now shows the window IDs reported by macOS and used by AeroSpork, and whether a move targeted a fullscreen, hidden or background window.

### Fixed

- If macOS times out while identifying a newly focused window, AeroSpork keeps its last focus information so a late reply does not undo a workspace switch.

### Security

- Config errors and warnings no longer quote config values in the unified log. Settings still shows the details.
- `debug-windows` lists the commands in matching window rules without their arguments. Review the output for personal information before sharing it.
- The app and CLI no longer include local paths from the Mac that built them.

## 1.7.0 (2026-12-12)

With `new-window-placement = 'longer-side'`, a new window splits the focused tile across its longer side, so a wide monitor fills with columns instead of thin strips.

### Upgrade notes

- If your config sets `new-window-placement = 'longer-side'` and you go back to 1.6.1 or earlier, that version refuses the whole config and runs the default config. Version 1.6.2 only warns and opens new windows beside the focused one.

### Added

- `new-window-placement = 'longer-side'` splits the focused window's tile between it and the new window, across the tile's longer side. On a monitor narrower than 2:1 the result is the same as `nest`. On an ultrawide, the first windows open as columns. The other windows keep their size, and when the new window closes, the window it split from gets its space back. Settings, General, lists it as Longer side.

## 1.6.2 (2026-12-12)

With `new-window-placement = 'nest'`, a new VS Code, Slack or Discord window now nests beside the focused window like any other window.

### Fixed

- With `new-window-placement = 'nest'`, a window that appears as a popup for a moment before it becomes a window, as in VS Code, Slack and Discord, now nests beside the window that was focused when it appeared. Before, it joined the row.
- A `new-window-placement` value that this version does not know, such as one a newer version wrote, now gives a warning and opens new windows beside the focused one. Before, AeroSpork refused the whole config and ran the default config, without your keys and workspaces.

## 1.6.1 (2026-11-29)

Settings panes that are locked while Raw TOML has edits you have not applied now scroll, and a banner no longer makes the Settings window taller than the screen.

### Changed

- The update framework is updated to Sparkle 2.10.1, which fixes delta updates on macOS 27.

### Fixed

- A Settings pane that is locked while Raw TOML has edits you have not applied scrolls with the wheel or trackpad again, so you can read all of it.
- A banner at the top of the Settings window, such as the one about edits you have not applied, no longer makes the window taller than the screen.

## 1.6.0 (2026-11-29)

AeroSpork no longer quits on first launch: it waits in the menu bar for Accessibility access and starts by itself, and Settings can now change the modifier, the workspaces and more of what you used to edit in the config file.

### Upgrade notes

- If a script connects to the socket at `/tmp/<bundle-id>-<user>.sock` directly, it keeps working, but move it to `$(getconf DARWIN_USER_TEMP_DIR)<bundle-id>.sock`. The `aerospork` command finds either one.
- If a script reads `%{window-title}` or another `--format` value in text output, a control character in it now prints as `�`.

### Added

#### Getting started

- On first launch AeroSpork waits in the menu bar until you grant Accessibility access, then starts by itself. You no longer have to open it again.
- When you have an AeroSpace config and no AeroSpork config, Settings offers to import it, renaming `AEROSPACE_*` variables and `aerospace` commands. The original file is not changed.
- The default config binds the scratchpad (`alt-shift-minus` puts a window away, `alt-backtick` shows it), sticky windows (`alt-shift-s`) and `swap` (`alt-shift-enter`). The i3-like example adds a dropdown terminal.
- For a zip install, Settings > General can install the `aerospork` command-line tool.

#### Settings

- The Keys pane changes `mod` and `workspaces`, with a live preview of the generated bindings and the fix for each error.
- The Keys pane marks shortcuts that another app owns.
- The Window Rules pane has guided controls for fullscreen, sticky, moving to a monitor and the scratchpad.
- The Events pane edits `on-mode-changed`.
- The Monitors pane warns when a monitor arrangement shows hidden windows on another monitor, and when "Displays have separate Spaces" is on.

#### Config

- A `workspaces` entry can name its own key, for example `{ name = 'docs', key = 'o' }`, so two workspaces that start with the same letter both get bindings.
- New `open-empty-workspaces-on-focused-monitor`: an empty workspace opens on the focused monitor, as in i3. It is off by default.

#### Scripting

- `%{monitor-uuid}` prints a display's UUID, the key that pins a workspace to one DisplayLink panel.
- `list-windows` can print a window's frame with `%{window-x}`, `%{window-y}`, `%{window-width}` and `%{window-height}`.
- `list-windows --scratchpad` and `%{window-is-scratchpad}` show the scratchpad windows.
- `subscribe` sends `window-layout-changed` when a window is tiled, floated or made sticky, or its container changes layout.
- `aerospork debug-log on|off` switches verbose tracing without a restart.

### Changed

- `split` on a workspace with one window works when flatten normalization is on. Next to other windows its error says what to do instead.
- An empty declared workspace keeps its monitor when AeroSpork restarts.

### Fixed

- A window that closes during a very slow command no longer leaves an empty tile.
- Window-rule config errors link to the issue list instead of an unrelated issue.

### Security

- The CLI socket is in your account's temporary directory, so another account on the Mac can no longer switch the CLI off. The old `/tmp` path still works for scripts, and at most 64 CLI connections are served at once.
- In text output, control characters in a window title or another `--format` value print as `�`, so a title cannot send escape sequences to your terminal or add lines to a script's input.
- A config that AeroSpork creates is readable only by you.
- The log no longer records the arguments or error text of a failed command in readable form.
- Window-rule regexes read only the first 1024 characters of a title or app name, so a long title cannot stall window management.
- Release builds use only the dependency versions pinned in the repository, and the Homebrew cask is hashed from the archive the build made.
- The app no longer ships the update framework's Downloader and Installer services, which only sandboxed apps use. Updates install as before.

## 1.5.1 (2026-11-27)

Windows keep their places through the lock screen and through a monitor that drops out and comes back.

### Fixed

- A window that macOS stops reporting while the screen is locked keeps its tile and workspace, and is removed only if it really closed.
- Waking displays behind the lock screen no longer makes AeroSpork forget where windows were.
- A monitor that disconnects and comes back, as DisplayLink panels do when the displays sleep, shows the workspace it showed before, even when it comes back at a different position. Another monitor in its old position does not take that workspace.

## 1.5.0 (2026-11-27)

A scratchpad keeps windows out of sight until you call them up, and workspace switches are quicker because hidden windows are no longer moved again on every refresh.

### Added

- A window can go to the scratchpad, out of sight and on no workspace, and come back on any workspace: `move-node-to-scratchpad` puts it away, `scratchpad` calls it up floating and centred, and puts it away again. `scratchpad --app-bundle-id` calls up the windows of one app, and a window rule can put new windows there.

### Fixed

- Windows on hidden workspaces are no longer moved again on every refresh. macOS keeps a title bar on screen, so a window parked at the bottom edge never sat exactly where AeroSpork put it, and AeroSpork moved it again each time. A workspace switch now takes about 5 ms instead of 13 ms on a typical setup.
- Turning off Accessibility access for AeroSpork while it runs no longer makes it forget every window's place and workspace.

## 1.4.0 (2026-11-27)

Status bars can follow AeroSpork with `subscribe`, windows of apps that quit no longer leave empty tiles, and AeroSpork survives several situations that used to stop it.

### Upgrade notes

- If your config file exists but cannot be read (wrong permissions, not UTF-8 text, or a link to a missing file), AeroSpork now says so and keeps your file, instead of quietly running the defaults. Fix the file, or the permissions, and it loads again.
- If you migrated a config that binds `swap`, it now loads: `swap` is a command.
- If a script or status bar waits on an `aerospork` command, it now gets exit code 3 and "No response from AeroSpork server within 60 s" when AeroSpork does not answer, instead of waiting forever. Treat exit 3 as "try again later".
- If your config has `on-mode-changed`, AeroSpork now runs it on each mode change. It used to report the key and ignore it. Remove the key if you do not want its commands to run.
- If a workspace range mixes digits and letters, or upper and lower case, such as `0-A`, the config no longer loads. List those workspaces by name instead.

### Added

#### Windows

- `swap` trades the focused window with its neighbour, keeping both slots and sizes.
- `sticky` keeps a floating window on screen as you switch workspaces on its monitor, for video calls and picture-in-picture. A window rule can run `sticky on`, and `%{window-is-sticky}` reports it.
- Window rules can run `move-node-to-monitor` and `fullscreen on`, so a rule can open an app on the monitor you want.
- `new-window-placement = 'nest'` makes a new window share the focused window's tile, so the other windows keep their size and new windows open in a spiral. It is off by default, and the General pane in Settings has the same choice.

#### Status bars and scripts

- `subscribe` prints a line of JSON for each change of focus, workspace, monitor or mode, each new window, and each window that comes to or leaves a workspace, so a status bar can stay current without starting a process for each event. `man aerospork-subscribe` lists every event and field.
- `on-mode-changed` runs commands when the binding mode changes, with `AEROSPORK_MODE` and `AEROSPORK_PREV_MODE` set, so a status bar can show the mode.
- `list-modes --json` prints the binding modes as JSON, and `%{window-layout}`, `%{window-orientation}` and `%{window-is-floating}` tell a status bar how a window is laid out.
- `debug-windows --tree` prints the whole window tree as JSON, with anything that looks inconsistent, for bug reports.

#### Settings

- Settings has "Check for updates…" and an automatic-check switch under General.
- The Monitors pane has an Identify button that shows each monitor's number on that screen.
- "Show config error…" in the menu opens Settings on Raw TOML at the line with the error.

### Changed

- AeroSpork asks apps for less on every workspace switch and refresh, so switching is quicker with many windows open.
- Saving in Settings no longer re-registers every hotkey, so a key pressed during a save is not lost.
- One `split` binding while flatten normalization is on is now a warning, instead of rejecting the whole config.
- A config that names upstream keys on several lines gets one warning per kind, listing the lines.
- Errors in Settings name what happened and offer the way out, on every pane.
- A config error for an unknown key or key name suggests the name you probably meant, and a bad modifier gets the same message everywhere.
- A binding or a monitor pin written in both the v1 and the v2 spelling loads with a warning that names the one that wins, and Settings edits that one.
- The shortcut recorder starts recording on a click, Space or Return, and no longer when Tab moves onto it.
- While Raw TOML has edits you have not applied, the other Settings panes are locked, so the next Apply cannot silently undo a change made there.
- VoiceOver reads the menu bar as a sentence, for example "Workspace 1, focused".
- Monitor sizes in Settings are shown in points, the unit `[monitors]` fingerprints use.

### Fixed

- A window of an app that quit while updating itself no longer leaves an empty tile behind.
- A window that is gone but that its app still seems to hold, for example when the app hangs as it exits, now gives up its empty tile within 30 seconds.
- `move-node-to-workspace` and `move-node-to-monitor` refuse a window in macOS fullscreen or of a hidden app, as `move` does, instead of leaving an empty tile for it on the other workspace.
- AeroSpork no longer quits when a CLI command gives up waiting for it, or is interrupted, while AeroSpork is busy.
- AeroSpork no longer quits when every display is asleep or a DisplayLink dock is reconnecting.
- AeroSpork no longer quits at startup when both `~/.aerospork.toml` and `~/.config/aerospork/aerospork.toml` exist.
- Saving in Settings keeps a symlinked config a symlink, so a dotfiles manager keeps managing it.
- A config file you create, replace or restore is picked up without a restart, and deleting it falls back to the defaults after a second.
- The shortcut recorder can record Shift with a digit or punctuation key, function keys and keypad keys, and follows the key mapping preset.
- Clicking anywhere outside the shortcut recorder cancels it, so a ⌘W that follows closes the window instead of being recorded as a binding.
- Raw TOML shows errors from Apply, Restore and a changed file, undo no longer cuts text out of the config, and Reload waits until unapplied edits are applied or reverted.
- Focusing a minimized window whose workspace was cleaned up brings it back on the focused monitor, instead of on the main monitor.
- A window that stays minimized across a restart keeps its workspace's monitor.
- `reload-config --dry-run` no longer hides the banner that says the defaults are running.
- `list-windows --workspace` with a name that does not exist no longer creates that workspace.
- When a workspace moves to another monitor, the monitor it left goes back to the workspace it showed before, instead of the first one by name.
- The `.pre-v2` backup keeps your config's file permissions.

### Security

- The CLI socket no longer spins a CPU core when the process runs out of file descriptors.

## 1.3.4 (2026-11-06)

A window with native tabs now takes one tile, however many tabs it has.

### Fixed

- A window with native tabs takes one tile, however many tabs it has. Each tab used to take a tile of its own, so Finder, and any app using the macOS tab bar, opened a blank gap for every tab behind the one showing. The tile now keeps its place and size as you open, switch and close tabs, and a tab you move out to its own window gets its own tile.
- A new tab goes where its window is, and doesn't run window rules, so a rule like `"com.apple.finder" = 'move-node-to-workspace 3'` can't pull one tab away from the rest.
- Finder windows are tiled as soon as they open, instead of only once they have been focused.

## 1.3.3 (2026-11-06)

A window macOS hides now comes back to its own place, and Settings is safer and easier to read.

### Fixed

- A window you minimize, hide with cmd-H or put in native fullscreen comes back to its own place at its own size, instead of next to whichever window was most recent. Hiding an app with several windows no longer reorders them. That holds across any number of restarts while the window is away.
- `resize` on a workspace that has never been on screen now works in points. `resize width 500` used to leave that window almost the whole monitor when the workspace was first shown.
- Section footers throughout Settings are left-aligned and muted like the rest of the hints, instead of right-aligned at full brightness.
- Settings keeps the fonts it draws with instead of asking for them on every redraw. Asking could crash the Keys pane in development builds on macOS 27. It wasn't reproduced in a release build, but a crash there takes the window manager with it.

## 1.3.2 (2026-11-06)

A restart now brings back your whole layout, floating windows can be moved and resized from the keyboard, and updates require a signed feed.

### Upgrade notes

- A window rule no longer runs again on a window that was already open when AeroSpork restarted, because that could undo a move you made by hand. Rules with `if.during-aerospork-startup = true` still do.
- AeroSpork now refuses an update feed that isn't signed. The feed at aerospork.app is, so nothing changes unless you serve your own.

### Added

#### A restart keeps everything

- Nested containers, each container's layout and orientation, and which windows are fullscreen in AeroSpork all come back, on top of the order and sizes 1.3.1 added. It doesn't matter which app answers first.
- A floating window stays where you put it when AeroSpork quits, instead of moving to the center of its monitor. That holds on a hidden workspace too, and after a crash.
- A minimized window keeps its place across any number of restarts, not just the first.
- An app that answers late still gets its place back, until you change a layout. From then on a late window goes wherever a new one would, so it can't undo what you just did.

#### Floating windows

- `move` moves a floating window by 50 points and stops at the edge of its monitor. `--boundaries all-monitors-outer-frame` takes it on to the next monitor.
- `resize` resizes a floating window. `smart` changes its width and `smart-opposite` its height, and it stays on its monitor.

### Fixed

- Directional `focus` works on a workspace that has only floating windows. It used to find nothing.
- Switching to a workspace with only floating windows focuses the most recent one, not whichever came first.
- `focus --window-id` brings back a minimized window or a window of a hidden app, and `macos-native-minimize --window-id` unminimizes one. Both used to do nothing.
- `move-mouse` after another command in the same binding goes to where the window is now, not where it was.
- A learned minimum window size is asked about again whenever the windows in its row change, so one that has since come down no longer stays. An accordion's minimum now counts its padding, so windows in one no longer overlap their neighbours by it.
- An app that turns into a regular app without launching or activating, like a background agent opening a window, is noticed within 30 seconds rather than whenever it is next activated.
- Adding a section to a config with no final newline and removing it leaves the file as it was.
- `resize` on a window in an accordion says why it can't, rather than claiming the window is floating.

## 1.3.1 (2026-11-06)

Fixes a crash when removing a window rule in Settings, and brings back window order and sizes after a restart.

### Added

- A restart keeps the order of the windows on each workspace, the sizes you dragged them to, and which ones were floating. Nested containers and a workspace's own layout still start fresh.

### Changed

- A refresh no longer asks LaunchServices for AeroSpork's own activation policy or for each app's name.

### Fixed

- Removing a window rule in Settings could quit AeroSpork, leaving hidden workspaces' windows off screen until it was opened again. A text field still being edited could also write into the rule below the one removed.
- On quit, a window from a hidden workspace could be parked off screen again after it had been restored, and an app that failed to answer left every window after it off screen.
- A learned minimum window size can now come down. Dragging a window smaller than the minimum on record lowers it, and `balance-sizes` and `flatten-workspace-tree` forget it. A minimum that is still real is learned again on the next layout.
- Settings no longer writes the config, reloads it and takes a backup when nothing changed. Merely opening it could do that, and each one pushed a real backup out of the five kept.
- Changing a gap and changing it back leaves your config as it was. Gaps keep the short `inner = 0` spelling when the values match, instead of expanding to six lines.

## 1.3.0 (2026-11-05)

Fixes windows showing up on the wrong workspace or monitor, an invisible window holding an empty tile, and a restart scrambling your arrangement. Also makes each refresh cheaper, and makes Settings safer with your config file.

### Upgrade notes

- AeroSpork now asks once whether to check for updates automatically: on the first launch after this update, or the second launch of a new install. A setting told the update framework never to check and never to ask, so you only got an update by choosing **Check for updates…**.
- Startup no longer switches the first workspace to accordion when it holds more than three windows. `default-root-container-layout` decides.
- `%{monitor-fingerprint}` now prints a table you can paste into `[monitors]`, as the docs always said it could. Anything parsing the old `vendor:… name:…` output needs updating.
- `mode <name>` fails when the config has no such mode, instead of leaving no hotkeys registered. A reload that removes the mode you are in goes back to `main`.
- Runtime error reports are written to `~/Library/Logs/com.wbs.aerospork/`, not to a directory in `/tmp` shared with other accounts.

### Fixed

#### Windows stay on their own workspace

- A hidden workspace's windows no longer show up on another monitor. AeroSpork used to park them only in a bottom corner, and when both bottom corners of a monitor touched another display, they sat in plain view there. It now picks a spot for each window, by its size, that no other monitor can see, including off the right or left edge.
- A window that an app won't shrink to fit its tile no longer spills over its neighbours or onto the next monitor. AeroSpork learns the smallest size the app accepts, gives it that, and shrinks the other tiles to make room. If the minimums can't all fit, each window is kept on its own monitor.
- A window the system draws fully transparent no longer takes up an empty tile. It is set aside after a second and comes back to the tiling once it is visible again.
- On quit, a window from a hidden workspace goes back to its workspace's monitor instead of the monitor it was parked against.
- A restart keeps your arrangement. Each monitor comes back showing the workspace it showed, not just the focused one, and an app that answers slowly after a restart gets its windows back on the right workspace instead of the focused one. Minimized windows are remembered too.
- When two monitors trade places, each workspace stays with its physical monitor.
- `summon-workspace` from another monitor trades the two workspaces, and no longer leaves that monitor empty, which could shuffle every monitor.
- `move-workspace-to-monitor` on a hidden workspace no longer replaces what its old monitor is showing.
- A window that first looked like a popup goes to the workspace it appeared on, even if you have switched away by the time it is recognized.
- `close` on a window that asks about unsaved changes no longer turns it into a new window on the focused workspace with its rules run again.

#### Responsiveness

- Lower CPU use. A refresh no longer asks the system about every running process, which took most of the time in each one.
- Fewer refreshes. A command used to be followed at once by a second full pass; now it is one, coalesced with whatever else happened.
- A steady stream of window events can no longer keep restarting a refresh so that none ever finishes.
- Two fast hotkeys now run strictly in order, so the first can no longer push a stale focus after the second.
- Reading window state takes fewer round trips to each app, and moving or resizing windows ourselves no longer costs an extra read per notification.

#### Reliability

- AeroSpork no longer quits when a CLI command is interrupted (Ctrl-C, or a status-bar timeout) before the reply arrives.
- Un-fullscreening or un-minimizing a window can no longer be cancelled by the layout pass that follows it.
- The first wake after launch no longer rebalances workspaces across monitors as if the displays had changed.
- `move --window-id N --boundaries all-monitors-outer-frame` moves window N, not the focused window.
- A monitor fingerprint that names a display no longer skips its `width` and `height`, so two panels with the same name can be told apart by size.
- `focus` can no longer leave floating windows detached, which could crash the app later, if a window stops answering partway through.

#### Config and Settings

- A binding added or removed in Raw TOML is no longer undone by the next change in another pane, and the other panes show what Raw TOML applied.
- A window rule still waiting for its command no longer loses other rule edits made alongside it. They are all written once that rule has a command.
- Converting a config from v1 to v2 happens once at startup. `reload-config --dry-run` and Settings saves no longer rewrite the file that way.
- Settings keeps one backup each time it is opened, plus one per Raw TOML apply. Autosave used to rotate all five backups out within seconds.
- A hotkey that can't be registered, usually because another app owns it, is recorded in the log.
- `start-at-login` only asks macOS to change something when it needs changing, instead of on every reload.
- A Settings change that can't be made to how the file is written is refused with a message. Some, such as a binding in an inline table, used to report success and write nothing.
- A multi-line value, a quoted key or an inline table no longer locks the whole file out of the Settings panes. Only an edit that touches that spelling is refused.
- Changing a monitor pin, an environment variable, the key mapping preset or `inherit-env-vars` now changes that one line. Comments stay and other rows are not re-spelled.
- Editing gaps keeps `[gaps]` where it is in the file, instead of moving it to the top.
- Settings writes new sections as `[keys]`, `[monitors]` and `[on-window]`, including in an older config. Sections that already exist are edited where they are.
- A window rule whose matcher is its own `[on-window-detected.if]` table can be edited in Settings.
- Saving without a change no longer rewrites a file that mixes line endings. Editing such a file in the panes is refused, because it would change every line.
- A Raw TOML apply that was refused no longer takes effect on the next change in another pane.
- A window rule with no command says so in the pane, since rule changes aren't saved until every rule has one.

### Security

- Updates are verified before they are unpacked, not after. This starts with the update after the one that brings it.
- The CLI reads stdin only for `workspace next`/`prev` and `move-node-to-workspace next`/`prev`. Every other command used to read it too, which swallowed the input of a `while read` loop.
- CLI clients that connect and stall can no longer hold up the rest of the app. Each request and each reply has 30 seconds to finish.
- If another account already holds the CLI socket's path, AeroSpork logs it and runs without the CLI, instead of refusing to start.
- The CLI and the app each hang up if the other end of the socket is running as a different user.
- Error dialogs no longer fail to appear when the message contains a backslash, and a message can no longer run as a script.
- A scheduled update alert comes to the front instead of opening unseen behind your windows.
- Commands run by AeroSpork no longer get a trailing `:` on `PATH`, which means the current directory, when it starts with no `PATH` set.
- Remembering windows across a restart no longer mistakes another process named WindowServer for the real one, or gives up if the process list grows while it reads it.

## 1.2.0 (2026-09-13)

Fixes focus moving to another window when an app is slow to respond ([#39](https://github.com/wbsmolen/aerospork/issues/39)), and several problems with configs migrated from AeroSpace ([#40](https://github.com/wbsmolen/aerospork/issues/40)).

### Upgrade notes

- Every workspace named in `workspaces` (with or without `mod`), in `persistent-workspaces`, or pinned to a monitor now exists even while empty. The default config declares `1-9`, so all nine appear in `list-workspaces --all`, the menu bar and `workspace next`/`prev` from launch. A workspace reached only through a binding is still created when you switch to it and released once empty.
- Starting AeroSpork while it is already running prints "AeroSpork is already running" and exits. Debug and release builds can still run side by side.
- AeroSpork no longer manages its own windows, so the settings window is never tiled or moved to a workspace.
- `config-version`, `auto-reload-config`, `on-mode-changed` and `focus-follows-mouse` are reported and ignored. Previously any of them made AeroSpork reject the whole config and run its default.

### Added

#### Coming from AeroSpace

- `persistent-workspaces` is supported.
- When only an AeroSpace config exists, AeroSpork says that it is running its default config.
- A string `if` in `[[on-window-detected]]` is rejected with an error that names the table form.
- A command that still uses `AEROSPACE_*` variables or the `aerospace` CLI loads with a warning naming the line.
- The guide has a new "Coming from AeroSpace" section.

#### Troubleshooting

- AeroSpork logs a startup record with its version and whether verbose tracing is on, and logs focus changes it makes on its own under the `session` category.
- The troubleshooting guide and bug report template give the right log subsystem for release builds and explain how to capture a verbose trace.

### Fixed

#### Focus and unresponsive apps

- A window whose app is slow to answer Accessibility requests is no longer treated as closed. Previously it was dropped, focus moved to another window, and the window could come back on a different workspace.
- Focus moves after a window closes only if that window was focused. If macOS moves focus to another workspace because of the close, AeroSpork brings it back.
- A late answer from a busy app no longer pulls you back across a workspace switch.
- A minimized window comes back on its own workspace rather than the one you are on.
- While an app is hung, a workspace switch waits about a second for it, not a second per window.
- `killall AeroSpork` exits within 10 seconds even when AeroSpork itself is stuck.

#### Window rules

- A rule applies without clicking the window when the app was still starting, or when the window first looked like a popup.
- A rule's command list always runs to the end. Previously a refresh at the wrong moment could stop it after `layout tiling`.

#### Event callbacks

- `exec-and-forget` run from `on-focused-workspace-changed` now receives `AEROSPORK_FOCUSED_WORKSPACE` and `AEROSPORK_PREV_WORKSPACE`, so the documented replacement for `exec-on-workspace-change` works.

#### Settings

- Settings comes to the front when opened from the menu, with `aerospork open-settings`, or by opening AeroSpork again from Finder or Spotlight.
- A change made just before closing the window is saved instead of dropped.
- A saved change takes effect on screen immediately.
- The General pane says which settings apply only to new workspaces, and that turning off a normalization does not undo earlier changes.
