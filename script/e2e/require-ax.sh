#!/bin/bash
# usage: script/e2e/require-ax.sh [--keep-running] [<app argument>...]
# Opens the debug bundle and fails at once, with the steps to fix it, when it has no Accessibility permission.
# With --keep-running the debug copy stays up on success (run-e2e.sh uses that). Arguments go to the app.
#
# A shell cannot ask AXIsProcessTrusted about another bundle: the answer is per process. So this launches the
# bundle and reads the answer from what the app does. `checkAccessibilityPermissions` runs before
# `startUnixSocketServer`, so a CLI that gets an answer means the app is trusted. An untrusted copy exits (or,
# if a build waits for the grant instead, stays up without a socket): either way no answer comes.
set -u
# shellcheck source=script/e2e/lib.sh
source "$(dirname "$0")/lib.sh"

keep_running=0
if test "${1:-}" = --keep-running; then
    keep_running=1
    shift
fi
timeout="${E2E_AX_TIMEOUT:-15}"

pid="$(debug_pid)" && die "A debug copy already runs (pid $pid). Quit it first: two copies of one build fight over every window."
test -d "$debug_app" || die "No debug bundle. Build it: AEROSPORK_SWIFT=xcrun ./build-debug-app.sh"
test -x "$cli" || die "No debug CLI. Build it: AEROSPORK_SWIFT=xcrun ./build-debug-app.sh"

# `open`, not the binary: TCC asks about the responsible process, and a binary started from this shell
# would borrow the terminal's grant.
open "$debug_app" --args "$@" || die "open $debug_app failed"

seen_pid=""
deadline=$((SECONDS + timeout))
while ((SECONDS < deadline)); do
    if cli_answers; then
        if ((keep_running)); then
            echo "Accessibility: granted (debug copy pid $(debug_pid))"
        else
            quit_debug
            echo "Accessibility: granted"
        fi
        exit 0
    fi
    pid="$(debug_pid)" && seen_pid="$pid"
    if test -n "$seen_pid" && not_running "$seen_pid"; then break; fi # it exited: untrusted
    sleep 0.2
done
quit_debug # one that waits for the grant instead of exiting

cat >&2 << EOF
!!! AeroSpork-Debug has no Accessibility permission, so the live tier cannot run.
    (The prompt macOS may have shown asks for the same thing. AeroSpork-Debug quit after it.)

    1. Open System Settings > Privacy & Security > Accessibility.
    2. Turn on AeroSpork-Debug. If it is not in the list, click +, and choose
       $debug_app
    3. Run this again.

    If AeroSpork-Debug is on and this still fails, the grant is stale (the bundle's signature changed):
    run script/reset-accessibility-permission-for-debug.sh, then grant it again.
    A bundle signed ad hoc asks again after each rebuild: see dev-docs/development.md, "Code signing".
EOF
exit 1
