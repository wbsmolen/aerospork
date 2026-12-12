<div align="center">

<img src="docs/assets/readme-banner.png" alt="AeroSpork — an i3-like tiling window manager for macOS" width="820">

<p>
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13%2B-000?logo=apple&logoColor=white">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <a href="LICENSE.txt"><img alt="MIT" src="https://img.shields.io/badge/license-MIT-blue"></a>
</p>

</div>

AeroSpork is an i3-style tiling window manager for macOS 13 and later. Use keyboard shortcuts,
the menu bar or the CLI to arrange windows and switch virtual workspaces. Configure it in
Settings or TOML. System Integrity Protection stays on.

AeroSpork is a Swift fork of [AeroSpace](https://github.com/nikitabobko/AeroSpace) by Nikita Bobko.
Both projects use the MIT license. See [credits and licenses](legal/).

<div align="center">
  <img src="docs/assets/layout-modes.png" alt="Tiles layout beside accordion layout" width="820">
</div>

## Quick start

1. Install with Homebrew:

   ```bash
   brew install --cask wbsmolen/tap/aerospork
   ```

2. Open AeroSpork. macOS asks for Accessibility permission, and AeroSpork waits in the menu bar.
3. Open System Settings > Privacy & Security > Accessibility, and enable AeroSpork.
4. AeroSpork starts by itself and tiles the windows on your screen.
5. Try the default bindings: `alt-h/j/k/l` move the focus, `alt-shift-h/j/k/l` move a window,
   `alt-1` to `alt-9` switch workspaces, `alt-shift-2` sends a window to workspace 2, and
   `alt-slash` and `alt-comma` change the layout.
6. To change anything, open Settings from the menu bar icon.

If you use several monitors, check the [tradeoffs of separate Spaces](https://aerospork.app/docs/guide.html#a-note-on-displays-have-separate-spaces)
before changing that setting. Keep it on if you use another display while an app is in native fullscreen.

## Window placement

By default, a new window shares the row with its neighbors. In **Settings → General → New windows
open**, choose **Nested** to alternate split directions or **Longer side** to split a wide tile into
columns and a tall tile into rows. Both choices apply to new windows. Choose **Beside** to return to
the default. See [placement examples and exceptions](https://aerospork.app/docs/guide.html#new-window-placement).

- [Pin workspaces to displays](https://aerospork.app/docs/guide.html#pin-a-workspace-to-a-monitor),
  including identical DisplayLink panels, by display UUID.
- [Send new windows to a workspace](https://aerospork.app/docs/guide.html#send-an-app-to-a-workspace)
  with a window rule.
- [Keep a floating window visible](https://aerospork.app/docs/guide.html#sticky-windows)
  across workspace switches.

## Coming from AeroSpace

With no AeroSpork config, Settings offers **Import config**. It copies your file, updates CLI and
environment variable names, and leaves the original in place. Review [migration and command
differences](https://aerospork.app/docs/guide.html#coming-from-aerospace) before switching.
AeroSpork keeps a `<name>.pre-v2` backup when it converts an older config to the current syntax.

## Other ways to install

Download `aerospork-v<version>.zip`, the notarized universal (arm64 + x86_64) build, from the
[releases page](https://github.com/wbsmolen/aerospork/releases), and move `AeroSpork.app` to
`/Applications`. To install the CLI, open **Settings → General → Command-line tool** or
[create the link manually](https://aerospork.app/docs/guide.html#manual-installation).

On the second launch, AeroSpork asks whether to check for updates automatically. Choose
**Check for updates…** in the menu bar to check now. See the [privacy page](https://aerospork.app/privacy.html)
for what stays on your Mac and what Sparkle sends during updates. See [release notes](CHANGELOG.md)
for changes in each version.

## Configure

Use one file, either `~/.aerospork.toml` or `$XDG_CONFIG_HOME/aerospork/aerospork.toml`
(usually `~/.config/aerospork/aerospork.toml`). With neither, AeroSpork uses the
[default config](docs/config-examples/default-config.toml). Changes reload automatically.
Review configs before using them because bindings and callbacks can run shell commands.

```toml
mod = "alt"                 # generates the i3 keymap: alt-h/j/k/l, alt-shift-h/j/k/l, ...
workspaces = "1-9"          # these nine always exist; alt-1..9 to switch, alt-shift-1..9 to move a window

[gaps]
inner = 8
outer = 8

[keys]                      # anything here overrides a generated binding
alt-shift-semicolon = "mode service"

[keys.service]
esc = ["reload-config", "mode main"]

# [monitors]                # pin a workspace to a monitor
# 2 = { uuid = "..." }      # from `aerospork list-monitors --format '%{monitor-fingerprint}'`

[on-window]                 # where a window goes when it appears
"com.apple.mail" = "move-node-to-workspace 3"
```

Open Settings from the menu bar or with `aerospork open-settings`. Structured changes apply
automatically. Use **Apply** in Raw TOML. See the [guide](https://aerospork.app/docs/guide.html)
or [local documentation](docs/) for the full configuration reference.

## Use the CLI

```bash
aerospork focus left                        # focus the window to the left
aerospork workspace 1                       # switch to workspace 1
aerospork move-node-to-workspace 2          # move the focused window to workspace 2
aerospork list-monitors                     # the connected monitors
aerospork --help
```

Every command has a man page and completions for bash, fish and zsh. The
[command reference](https://aerospork.app/docs/commands.html) lists them all.

## Get help

To report a bug, follow
[Troubleshooting and bug reports](https://aerospork.app/docs/guide.html#troubleshooting) in the guide,
remove secrets and personal details from any attachments, then
[open an issue](https://github.com/wbsmolen/aerospork/issues/new?template=bug_report.md).
For a security problem, see [SECURITY.md](SECURITY.md).

## How it works

AeroSpork stores tiled windows in a tree. It switches workspaces by moving windows on and off
screen. Across an app restart it restores layouts for windows that still have the same WindowServer
IDs. A logout or reboot starts a new session. Use window rules for apps you reopen.

The app uses Accessibility and the private `_AXUIElementGetWindow` API to identify windows.
It coalesces bursts of notifications and skips redundant frame writes. See the
[architecture](dev-docs/architecture.md) and [performance measurements](dev-docs/performance.md).

## Contribute

[CONTRIBUTING.md](CONTRIBUTING.md) says how to build AeroSpork, run the checks and open a pull
request.

## License

MIT. The original AeroSpace copyright is retained alongside the fork's in
[`LICENSE.txt`](LICENSE.txt). Active development; features and configuration may still
change.
