# Security

## Reporting a vulnerability

Use GitHub's private vulnerability reporting: **Security → Report a vulnerability** on this
repository. The report then stays private until there is a fix. Do not open a public issue for a
security problem.

If private reporting is unavailable, open an issue that says only that you have a security report
and asks for a contact address. Do not include details in it.

## What this app can do, so you know what a bug here is worth

AeroSpork needs Accessibility permission, which is broad: with it, the app can read and change the
windows of every other running application. It is not sandboxed, because the Accessibility APIs do
not work in a sandbox. Anything that lets an attacker influence what AeroSpork runs is therefore
serious, and the config file is the most likely route:

- `exec-and-forget` and the `after-startup-command` / focus callbacks run shell commands through
  `/bin/bash -c`. `exec-on-workspace-change` runs its program directly with the arguments you list,
  with no shell. A config file is executable content. Treat it like a shell script, not like a
  settings file.
- The config can hold secrets, for example a token in `[exec.env-vars]`. A config that AeroSpork
  creates, from the Settings window or from the bundled default, is mode `0600`. A config that
  already exists keeps its mode.
- Window rules act on `AXTitle` and the bundle ID. Any app that can name its own window controls
  both. A rule that runs a command on a title match is a way for another application to trigger it.
  A rule's regex reads only the first 1024 characters of a title or an app name.
- Window titles, app names and the other values of `--format` are untrusted text. In text output
  AeroSpork prints each control character in them as U+FFFD, so a title cannot send an escape
  sequence to your terminal or add a line to a script's input. `--json` and `subscribe` escape them
  as JSON.
- The IPC socket is `AF_UNIX` in the per-user temporary directory
  (`$(getconf DARWIN_USER_TEMP_DIR)<bundle-id>.sock`), which only your account can write. For scripts
  that name it, the app also listens on the old path, `/tmp/<bundle-id>-<user>.sock`. Another account
  can create that path first and stop the app from listening there, but it cannot impersonate either
  end. Any process running as the same user can reach the socket. Both ends check with `getpeereid`
  that the other runs as the same user and hang up if it does not. There is no other authentication,
  and the app runs the commands that arrive on it, at most 64 connections at once. This is the same
  trust model as the config file: same-user processes are already trusted.
- AeroSpork remembers window placement across a restart in
  `~/Library/Caches/<bundle-id>/workspace-memory.json`, mode `0600`. It reads that file at startup
  and acts on it. A same-user process can edit the file and move windows to a workspace you did not
  choose. That is the same trust boundary as the socket and the config. The file records window IDs,
  workspace names, bundle IDs, monitor fingerprints, the tiling tree of each workspace, the visible
  workspaces, and for each window whether it is floating, fullscreen, sticky or in the scratchpad and
  where a parked floating window goes back to. It records nothing else: no titles and no contents.
  AeroSpork discards a file from another WindowServer session, and an entry that names a different
  app for a window ID.

The CLI refuses `exec-and-forget`, and that refusal is UX, not a security boundary. It keeps a shell
from looking like a window manager subcommand. A process that can reach the socket can already write
the config, which runs `exec-and-forget` on the next reload, and as the same user it could run the
shell itself anyway. Do not rely on it to contain anything. A way around it is not a vulnerability.

Reports about any of the above are in scope. So are signing, notarization and update-channel
problems. Sparkle checks each update against the EdDSA public key in the app's Info.plist before it
unpacks the update, and a way to make it accept an update signed by another key would be a serious
finding. The same key signs the feed, and a build refuses a feed that is not signed. Sparkle never
installs a version older than the one that runs, so a party that can serve the feed cannot offer an
old version. That party can still serve an old feed with a valid signature, which hides newer
releases and delays an update until the real feed is back.

The Homebrew cask in `wbsmolen/tap` installs the same signed and notarized zip as the GitHub
release. Its sha256 is the hash of that zip as GitHub serves it, so it attests to the published
asset, not to the build on the release machine. Gatekeeper still checks the Developer ID signature
and the notarization of what it installs. Problems with the tap are in scope too.

## Out of scope

- Needing Accessibility permission at all. That is what a window manager is.
- A same-user process driving the CLI socket, or editing your config. Both are inherent to the trust
  model above.
- The private `_AXUIElementGetWindow` symbol. It is a documented trade, noted in the README.

## Supported versions

The latest release. This is a young fork with a single maintainer, so there are no backported
security branches.
