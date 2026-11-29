#!/bin/bash
# The live e2e tier: a debug copy of AeroSpork, throwaway windows, and assertions on the CLI's answers.
# It runs on request only, never from run-tests.sh. dev-docs/testing.md, "The live e2e tier", says what it needs.
cd "$(dirname "$0")" || exit 1
set -u -o pipefail
# shellcheck source=script/e2e/with-virtual-display.sh
source ./script/e2e/with-virtual-display.sh # and lib.sh through it

all_cases="declared-workspaces one-copy close-focus busy-app window-rule workspace-env settings-front subscribe sticky panel-return scratchpad socket-paths debug-log geometry layout-event"

case_doc() {
    case "$1" in
        declared-workspaces) echo 'workspaces = "1-9" and no mod: list-workspaces --all lists 1 to 9 at launch (#40)' ;;
        one-copy) echo 'the bundle binary started again says on stderr that a copy runs, and exits; one copy stays' ;;
        close-focus) echo 'closing the focused window on 1 makes macOS focus one on 3; the focused workspace stays 1 (#39)' ;;
        busy-app) echo 'the focused app is stopped during workspace 2; the focused workspace stays 2 (#39)' ;;
        window-rule) echo 'an [on-window] rule moves a new window to 3 with no click, also when the app starts stopped (#40)' ;;
        workspace-env) echo 'on-focused-workspace-changed gets AEROSPORK_PREV_WORKSPACE and AEROSPORK_FOCUSED_WORKSPACE (#40)' ;;
        settings-front) echo 'open-settings brings the app to the front; its window stays on screen across a switch (#40)' ;;
        subscribe) echo 'a subscribe stream outlives the 30 s frame timeout, gets events, and enable off ends it with exit 1' ;;
        sticky) echo 'a sticky window stays on its monitor when move-workspace-to-monitor moves its workspace (virtual panel)' ;;
        panel-return) echo 'a panel that leaves and comes back at another origin, same UUID, shows its workspace again' ;;
        scratchpad) echo 'put away, shown floating and focused, put back; the quit cleanup puts it on the main monitor' ;;
        socket-paths) echo 'the CLI socket is in the per-user temporary directory, and the old /tmp path still answers' ;;
        debug-log) echo 'debug-log on streams verbose records with no restart, and off stops them' ;;
        geometry) echo 'window-x/y/width/height print a tiled and a floating frame, and nothing for a window not on screen' ;;
        layout-event) echo 'subscribe sends window-layout-changed when a window floats and when it tiles again' ;;
        lock) echo 'behind the lock screen live windows stay and a closed one goes; you unlock by hand (--lock)' ;;
        *) return 1 ;;
    esac
}

usage() {
    cat << EOF
usage: ./run-e2e.sh [--quit-release] [--lock] [--no-build] [<case>...]
       ./run-e2e.sh --list

Runs every case, or the ones named. The debug copy takes over every window on this Mac while it runs.
  --quit-release  Quit the release AeroSpork for the run and open it again after. Without it, a
                  running release copy stops the run before it starts.
  --lock          Add the lock case, which locks your session. You unlock it by hand.
  --no-build      Use the debug bundle as it is instead of running build-debug-app.sh first.
  --list          Print the cases and exit.
Environment: E2E_PANEL_A and E2E_PANEL_B ("<x> <y>", where the virtual panel goes first and when it comes
back), E2E_SUBSCRIBE_IDLE (seconds of silence, default 35), E2E_AX_TIMEOUT (default 15).
EOF
}

quit_release=0 lock=0 build=1 selected=""
while test $# -gt 0; do
    case "$1" in
        --quit-release) quit_release=1 ;;
        --lock) lock=1 ;;
        --no-build) build=0 ;;
        --list)
            for name in $all_cases lock; do printf '%-20s %s\n' "$name" "$(case_doc "$name")"; done
            exit 0
            ;;
        -h | --help) usage && exit 0 ;;
        -*) usage >&2 && exit 2 ;;
        *)
            case_doc "$1" > /dev/null || die "No case '$1'. ./run-e2e.sh --list prints them."
            selected="$selected $1"
            ;;
    esac
    shift
done
test -n "$selected" || selected="$all_cases"
if ((lock)) && ! [[ " $selected " == *" lock "* ]]; then selected="$selected lock"; fi
if [[ " $selected " == *" lock "* ]] && ((!lock)); then die "The lock case locks your session: pass --lock to run it."; fi

# Etiquette, before anything changes.
command -v jq > /dev/null || die "jq is missing (macOS 15 and later ship /usr/bin/jq)."
pid="$(debug_pid)" && die "A debug copy already runs (pid $pid). Quit it first."
if pid="$(release_pid | head -1)" && ((!quit_release)); then
    die "The release AeroSpork runs (pid $pid). Pass --quit-release to quit it for the run and open it again after."
fi

if ((build)); then AEROSPORK_SWIFT="${AEROSPORK_SWIFT:-xcrun}" ./build-debug-app.sh > /dev/null || die "build-debug-app.sh failed."; fi
build_e2e_tools || die "Could not build the e2e helpers."
pkill -f "^$e2e_dir/" # what a run that was killed left behind: probes and panels, all of them ours

probe="$e2e_dir/E2EProbe"
config="$e2e_dir/config.toml"
ws_log="$e2e_dir/workspace-changes.log"
user_config="$HOME/.aerospork-debug.toml"
config_backup="$e2e_dir/aerospork-debug.toml.backup"
release_app="" probe_pid="" subscriber_pid=""

# The run uses its own config through --config-path, so it should never write the debug config. It is backed
# up anyway, and put back byte for byte if anything did.
rm -f "$config_backup"
if test -e "$user_config"; then cp -p "$user_config" "$config_backup" || die "Could not back up $user_config."; fi

cleanup() {
    trap - EXIT INT TERM
    stop_probe
    stop_subscriber
    panel_remove
    quit_debug
    pkill -f "^$e2e_dir/"
    if test -e "$config_backup"; then
        cmp -s "$config_backup" "$user_config" || { cp -p "$config_backup" "$user_config" && echo "Put back $user_config."; }
    elif test -e "$user_config"; then
        rm -f "$user_config" && echo "Removed the $user_config that the run created."
    fi
    if [[ "$release_app" == *.app ]]; then
        open "$release_app" && echo "Opened $release_app again."
    elif test -n "$release_app"; then
        open -b com.wbs.aerospork && echo "Opened the release AeroSpork again."
    fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM

if pid="$(release_pid | head -1)"; then
    exe="$(ps -o comm= -p "$pid")"
    kill -TERM "$pid"
    wait_until 30 not_running "$pid" || die "The release AeroSpork (pid $pid) did not quit."
    release_app="${exe%/Contents/MacOS/*}"
fi

# No mod and no [keys]: the run binds no key, so the keyboard stays yours.
cat > "$config" << EOF
# Written by run-e2e.sh on each run.
workspaces = "1-9"
on-focused-workspace-changed = ['exec-and-forget echo "\$AEROSPORK_PREV_WORKSPACE>\$AEROSPORK_FOCUSED_WORKSPACE" >> "$ws_log"']

[on-window]
'$rule_bundle_id' = 'move-node-to-workspace 3'
EOF

start_debug() {
    ./script/e2e/require-ax.sh --keep-running --config-path "$config" || return 1
    aero enable on > /dev/null
}

# ------------------------------------------------------------------------------------------------- helpers

expect() { # <what must be true> <command...>
    local what="$1"
    shift
    "$@" && return 0
    echo "  FAIL: $what"
    return 1
}
run() { aero "$@" > /dev/null || { echo "  FAIL: aerospork $* failed"; return 1; }; }

# One probe at a time, fed through fd 7. The child opens the FIFO before the parent, so it alone reads it, and it
# quits at end of input if this script dies without its trap.
launch_probe() { # <bundle name> <title>...
    local bundle="$e2e_dir/$1.app" fifo="$e2e_dir/probe.fifo"
    shift
    rm -f "$fifo" && mkfifo "$fifo"
    "$bundle/Contents/MacOS/E2EProbe" "$@" < "$fifo" > "$e2e_dir/probe.log" 2>&1 &
    probe_pid=$!
    exec 7> "$fifo"
}
start_probe() { # <bundle name> <title>...: and waits until each window is registered
    launch_probe "$@"
    expect "the probe's $(($# - 1)) windows are registered" wait_until 10 probe_count_is $(($# - 1))
}
stop_probe() {
    test -n "$probe_pid" || return 0
    kill -CONT "$probe_pid" 2> /dev/null
    exec 7>&-
    kill -TERM "$probe_pid" 2> /dev/null
    wait "$probe_pid" 2> /dev/null
    probe_pid=""
}
probe_say() { kill -0 "$probe_pid" 2> /dev/null && echo "$*" >&7; } # never into a pipe nobody reads: SIGPIPE
stop_subscriber() {
    test -n "$subscriber_pid" || return 0
    kill -TERM "$subscriber_pid" 2> /dev/null
    wait "$subscriber_pid" 2> /dev/null
    subscriber_pid=""
}

probe_windows() {
    aero list-windows --monitor all --pid "$probe_pid" --json \
        --format '%{window-id} %{window-title} %{workspace} %{monitor-id} %{window-is-floating} %{window-is-sticky}'
}
win_id() { # <title>
    local id
    id="$(probe_windows | jq -r --arg t "$1" '.[] | select(.["window-title"] == $t) | .["window-id"]')"
    test -n "$id" && echo "$id"
}
win_field() { # <window id> <field>
    probe_windows | jq -r --argjson id "$1" --arg f "$2" '.[] | select(.["window-id"] == $id) | .[$f]'
}
probe_count_is() { test "$(aero list-windows --monitor all --pid "$probe_pid" --count)" = "$1"; }
listed() { test -n "$(win_field "$1" window-id)"; }
not_listed() { ! listed "$1"; }
win_on() { test "$(win_field "$1" workspace)" = "$2"; }
focused_ws_is() { test "$(aero list-workspaces --focused)" = "$1"; }
focused_window_is() { test "$(aero list-windows --focused --format '%{window-id}')" = "$1"; }
visible_on_is() { test "$(aero list-workspaces --monitor "$1" --visible)" = "$2"; }
where_is() { test "$("$probe" --where "$1" | awk '{print $2}')" = "$2"; }

# ------------------------------------------------------------------------------------------------- cases
# Each returns 0 for a pass, 2 for a skip, anything else for a failure.

case_declared_workspaces() {
    local all ws
    all="$(aero list-workspaces --all)"
    for ws in 1 2 3 4 5 6 7 8 9; do
        expect "list-workspaces --all lists the declared workspace $ws" grep -qx "$ws" <<< "$all" || return 1
    done
}

case_one_copy() {
    local err="$e2e_dir/second-copy.err" pid
    "$debug_app/Contents/MacOS/AeroSporkApp" --config-path "$config" > /dev/null 2> "$err" &
    pid=$!
    if ! wait_until 10 not_running "$pid"; then
        kill -TERM "$pid"
        wait "$pid"
        die "A second copy kept running and may have taken the socket: the run cannot go on."
    fi
    wait "$pid"
    expect "the second copy says on stderr that a copy already runs" grep -q "already running" "$err" || return 1
    expect "one debug copy runs" test "$(pgrep -x AeroSporkApp | wc -l | tr -d ' ')" = 1
}

case_close_focus() {
    local a b
    start_probe E2EProbe A B || return 1
    a="$(win_id A)" && b="$(win_id B)" || return 1
    run move-node-to-workspace 1 --window-id "$a" && run move-node-to-workspace 3 --window-id "$b" &&
        run focus --window-id "$a" || return 1
    expect "the focused workspace is 1" wait_until 5 focused_ws_is 1 || return 1
    probe_say close A # what ⌘W does: AppKit makes B, on workspace 3, the key window
    expect "window A closes" wait_until 5 not_listed "$a" || return 1
    expect "the focused workspace stays 1" holds_for 3 focused_ws_is 1
}

case_busy_app() {
    local c
    start_probe E2EProbe C || return 1
    c="$(win_id C)" || return 1
    run move-node-to-workspace 1 --window-id "$c" && run focus --window-id "$c" || return 1
    expect "the focused workspace is 1" wait_until 5 focused_ws_is 1 || return 1
    kill -STOP "$probe_pid" # each AX call to it now misses the 1 s timeout
    run workspace 2 || return 1
    expect "the focused workspace is 2 while the app does not answer" holds_for 3 focused_ws_is 2 || return 1
    kill -CONT "$probe_pid"
    expect "the focused workspace stays 2 once it answers again" holds_for 5 focused_ws_is 2
}

rule_windows_on_3_are() { test "$(aero list-windows --workspace 3 --app-bundle-id "$rule_bundle_id" --count)" = "$1"; }
case_window_rule() {
    local stopped
    for stopped in no yes; do
        launch_probe E2ERule R
        if test "$stopped" = yes; then
            kill -STOP "$probe_pid"
            sleep 2
            kill -CONT "$probe_pid"
        fi
        expect "the rule puts the window on workspace 3 within 10 s (stopped at launch: $stopped)" \
            wait_until 10 rule_windows_on_3_are 1 || return 1
        stop_probe
        expect "the window is gone after its app quits" wait_until 10 rule_windows_on_3_are 0 || return 1
    done
}

case_workspace_env() {
    : > "$ws_log"
    run workspace 4 && run workspace 5 || return 1
    expect "the callback logged 4>5" wait_until 5 grep -qx "4>5" "$ws_log"
}

# `-only pid` does not filter on every macOS, and the field reads `"pid"=N` or `pid = N`.
front_pid_is() { test "$(lsappinfo info -only pid "$(lsappinfo front)" | grep -oE '"?pid"? ?= ?[0-9]+' | grep -oE '[0-9]+' | head -1)" = "$1"; }
on_a_screen() { "$probe" --where-pid "$1" | grep -E ' (main|other)$' > /dev/null; }
case_settings_front() {
    local pid
    pid="$(debug_pid)" || return 1
    run open-settings || return 1
    expect "the debug copy is the front app" wait_until 5 front_pid_is "$pid" || return 1
    run workspace 2 || return 1
    expect "the Settings window stays on a screen" holds_for 2 on_a_screen "$pid"
}

events() { jq -rR 'fromjson? | .event' "$1"; }
first_event_is() { test "$(events "$2" | head -1)" = "$1"; }
has_event() { events "$2" | grep -x "$1" > /dev/null; } # not -q: jq killed by SIGPIPE fails the pipe
case_subscribe() {
    local out="$e2e_dir/subscribe.out" err="$e2e_dir/subscribe.err" idle="${E2E_SUBSCRIBE_IDLE:-35}" status
    "$cli" subscribe --all > "$out" 2> "$err" 7>&- & # the binary, not `aero`: $! must be the CLI itself
    subscriber_pid=$!
    expect "the stream starts with a snapshot" wait_until 5 first_event_is snapshot "$out" || return 1
    echo "  quiet for $idle s"
    sleep "$idle"
    expect "the stream outlives $idle s of silence" kill -0 "$subscriber_pid" || return 1
    run workspace 4 && run workspace 5 || return 1
    expect "a focused-workspace-changed event arrives" wait_until 5 has_event focused-workspace-changed "$out" || return 1
    run enable off || return 1
    expect "enable off ends the stream" wait_until 5 not_running "$subscriber_pid"
    status=$?
    run enable on || return 1
    ((status == 0)) || return 1
    wait "$subscriber_pid"
    status=$?
    subscriber_pid=""
    expect "the stream exits 1 (it exited $status)" test "$status" = 1 || return 1
    expect "the stream says why on stderr" test -s "$err"
}

stayed_on_its_monitor() { # <window id> <workspace it must not be on>
    local monitor workspace
    monitor="$(win_field "$1" monitor-id)" && workspace="$(win_field "$1" workspace)" || return 1
    test "$monitor" != "$panel_monitor_id" && test "$workspace" != "$2" && visible_on_is "$monitor" "$workspace"
}
case_sticky() {
    local t s ws x y
    read -r x y <<< "${E2E_PANEL_A:-100000 0}"
    panel_add "$x" "$y" || return 1
    start_probe E2EProbe T S || return 1
    t="$(win_id T)" && s="$(win_id S)" && ws="$(aero list-workspaces --focused)" || return 1
    run move-node-to-workspace "$ws" --window-id "$t" && run move-node-to-workspace "$ws" --window-id "$s" &&
        run focus --window-id "$t" && run sticky on --window-id "$s" || return 1
    expect "S is sticky" test "$(win_field "$s" window-is-sticky)" = true || return 1
    sleep 0.5 # a refresh pass records where it is
    run move-workspace-to-monitor "$panel_monitor_id" || return 1
    expect "workspace $ws is on the panel" wait_until 5 visible_on_is "$panel_monitor_id" "$ws" || return 1
    expect "T went with its workspace" win_on "$t" "$ws" || return 1
    expect "S stayed on its monitor, on the workspace that monitor shows now" wait_until 5 stayed_on_its_monitor "$s" "$ws" || return 1
    expect "T kept focus" focused_window_is "$t" || return 1
    run sticky off --window-id "$s"
}

case_panel_return() {
    local p uuid origin home x y
    read -r x y <<< "${E2E_PANEL_A:-100000 0}"
    panel_add "$x" "$y" || return 1
    start_probe E2EProbe P || return 1
    p="$(win_id P)" || return 1
    run move-node-to-workspace 7 --window-id "$p" && run move-workspace-to-monitor --workspace 7 "$panel_monitor_id" || return 1
    expect "workspace 7 is on the panel" wait_until 5 visible_on_is "$panel_monitor_id" 7 || return 1
    home="$(aero list-monitors --format '%{monitor-id}' | grep -vx "$panel_monitor_id" | head -1)" || return 1
    run workspace "$(aero list-workspaces --monitor "$home" --visible)" || return 1 # focus on another screen
    uuid="$panel_uuid" origin="$panel_origin"
    panel_remove || return 1
    expect "the window on workspace 7 is kept while its panel is away" listed "$p" || return 1
    read -r x y <<< "${E2E_PANEL_B:--100000 0}"
    panel_add "$x" "$y" || return 1
    expect "the panel came back with the same UUID" test "$panel_uuid" = "$uuid" || return 1
    if test "$panel_origin" = "$origin"; then
        echo "  SKIP: macOS put the panel back at $origin, where it was. Set E2E_PANEL_A and E2E_PANEL_B to two other spots."
        return 2
    fi
    expect "the panel, back at $panel_origin (it was at $origin), shows workspace 7" wait_until 5 visible_on_is "$panel_monitor_id" 7
}

scratchpad_shows() { aero scratchpad > /dev/null 2>&1 && wait_until 3 listed "$1"; }
case_scratchpad() {
    local w ws
    start_probe E2EProbe W || return 1
    w="$(win_id W)" && ws="$(aero list-workspaces --focused)" || return 1
    run move-node-to-workspace "$ws" --window-id "$w" && run move-node-to-scratchpad --window-id "$w" || return 1
    expect "a window put away is on no workspace" wait_until 5 not_listed "$w" || return 1
    run scratchpad || return 1
    expect "scratchpad shows it on the focused workspace" wait_until 5 win_on "$w" "$ws" || return 1
    expect "it floats" test "$(win_field "$w" window-is-floating)" = true || return 1
    expect "it has focus" wait_until 5 focused_window_is "$w" || return 1
    run scratchpad || return 1
    expect "scratchpad again puts it away" wait_until 5 not_listed "$w" || return 1
    quit_debug || return 1
    expect "the quit cleanup put it on the main monitor" wait_until 5 where_is "$w" main || return 1
    start_debug || return 1
    expect "after a restart it is still in the scratchpad" wait_until 15 scratchpad_shows "$w"
}

# A request in the socket's own framing, a 4-byte big-endian length and then JSON, so a path that the CLI
# would not pick is still tried on its own.
socket_answers() { # <path>
    python3 -I -c '
import json, socket, struct, sys
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.settimeout(5)
s.connect(sys.argv[1])
body = json.dumps({"args": ["list-workspaces", "--focused"], "stdin": ""}).encode()
s.sendall(struct.pack(">I", len(body)) + body)
size = struct.unpack(">I", s.recv(4))[0]
data = b""
while len(data) < size:
    data += s.recv(size - len(data))
sys.exit(0 if json.loads(data).get("exitCode") == 0 else 1)
' "$1"
}
case_socket_paths() {
    local private legacy
    private="$(getconf DARWIN_USER_TEMP_DIR)com.wbs.aerospork.debug.sock"
    legacy="/tmp/com.wbs.aerospork.debug-$(id -un).sock"
    expect "the socket is at $private" test -S "$private" || return 1
    expect "only this account can reach its folder" test "$(stat -f %Lp "$(dirname "$private")")" = 700 || return 1
    expect "a request through $private is answered" socket_answers "$private" || return 1
    expect "a request through the old $legacy is answered" socket_answers "$legacy"
}

case_debug_log() {
    local out="$e2e_dir/debug-log.out" ws
    ws="$(aero list-workspaces --focused)" || return 1
    /usr/bin/log stream --level debug --style compact --predicate 'subsystem == "com.wbs.aerospork.debug"' > "$out" 2>&1 &
    local log_pid=$!
    sleep 2
    run debug-log on || { kill "$log_pid"; return 1; }
    run workspace 4 && run workspace "$ws" || { kill "$log_pid"; return 1; }
    sleep 2
    run debug-log off
    sleep 1
    local before
    before="$(wc -l < "$out")"
    run workspace 4 && run workspace "$ws"
    sleep 2
    kill "$log_pid" 2> /dev/null
    wait "$log_pid" 2> /dev/null
    expect "debug records arrive while tracing is on" grep -q ' Db ' "$out" || return 1
    expect "no debug record arrives after debug-log off" test -z "$(tail -n +$((before + 1)) "$out" | grep ' Db ')"
}

frame_of() { # <window id>: "x y width height", empty fields for a window that is not on screen
    aero list-windows --all --json --format '%{window-id} %{window-x} %{window-y} %{window-width} %{window-height}' |
        jq -r --argjson id "$1" '.[] | select(.["window-id"] == $id) | "\(.["window-x"]) \(.["window-y"]) \(.["window-width"]) \(.["window-height"])"'
}
is_frame() { [[ "$1" =~ ^-?[0-9]+\ -?[0-9]+\ [0-9]+\ [0-9]+$ ]] && test "$(cut -d' ' -f3 <<< "$1")" -gt 0; }
case_geometry() {
    local t f h ws
    start_probe E2EProbe T F H || return 1
    t="$(win_id T)" && f="$(win_id F)" && h="$(win_id H)" && ws="$(aero list-workspaces --focused)" || return 1
    run move-node-to-workspace "$ws" --window-id "$t" && run move-node-to-workspace "$ws" --window-id "$f" &&
        run layout floating --window-id "$f" && run move-node-to-workspace 9 --window-id "$h" || return 1
    sleep 1
    expect "the tiled window prints a frame ($(frame_of "$t"))" is_frame "$(frame_of "$t")" || return 1
    expect "the floating window prints a frame ($(frame_of "$f"))" is_frame "$(frame_of "$f")" || return 1
    expect "a window on a hidden workspace prints no frame ($(frame_of "$h"))" test "$(frame_of "$h")" = "null null null null"
}

case_layout_event() {
    local out="$e2e_dir/layout-event.out" w ws
    start_probe E2EProbe E || return 1
    w="$(win_id E)" && ws="$(aero list-workspaces --focused)" || return 1
    run move-node-to-workspace "$ws" --window-id "$w" || return 1
    "$cli" subscribe window-layout-changed > "$out" 2> /dev/null 7>&- &
    subscriber_pid=$!
    expect "the stream starts with a snapshot" wait_until 5 first_event_is snapshot "$out" || return 1
    run layout floating --window-id "$w" || return 1
    expect "floating the window sends window-layout-changed" wait_until 5 has_event window-layout-changed "$out" || return 1
    local count
    count="$(events "$out" | grep -cx window-layout-changed)"
    run layout tiling --window-id "$w" || return 1
    expect "tiling it again sends another" wait_until 5 test "$(events "$out" | grep -cx window-layout-changed)" -gt "$count"
}

lock_checks() {
    local l1 l2
    l1="$(win_id L1)" && l2="$(win_id L2)" || return 1
    "$e2e_dir/lock" || { echo "  FAIL: the lock helper failed"; return 1; }
    expect "the screen locks" wait_until 10 "$probe" --locked || return 1
    expect "both windows stay for 5 s behind the lock screen" holds_for 5 listed "$l1" || return 1
    expect "L2 is still there too" listed "$l2" || return 1
    probe_say close L2
    expect "the window that closed is collected while locked" wait_until 10 not_listed "$l2" || return 1
    expect "L1 is still there" listed "$l1"
}
case_lock() {
    local status l1
    start_probe E2EProbe L1 L2 || return 1
    lock_checks
    status=$?
    if "$probe" --locked; then
        echo "  Unlock the Mac to go on (the run waits up to 10 minutes)."
        wait_until 600 not_locked || { echo "  FAIL: still locked after 10 minutes"; return 1; }
    fi
    ((status == 0)) || return "$status"
    sleep 2
    l1="$(win_id L1)"
    expect "L1 is still there after the unlock" test -n "$l1"
}
not_locked() { ! "$probe" --locked; }

# ------------------------------------------------------------------------------------------------- run

echo "The debug copy takes over every window on this Mac until the run ends (a few minutes)."
start_debug || exit 1
passed=0 failed=0 skipped=0 failures=""
for name in $selected; do
    echo "== $name: $(case_doc "$name")"
    "case_${name//-/_}"
    status=$?
    stop_probe
    stop_subscriber
    panel_remove
    case "$status" in
        0) passed=$((passed + 1)) && echo "  ok" ;;
        2) skipped=$((skipped + 1)) ;;
        *) failed=$((failed + 1)) && failures="$failures $name" ;;
    esac
    if ! cli_answers; then
        echo "!!! The debug copy stopped answering, so the run stops here."
        failed=$((failed + 1))
        break
    fi
    aero enable on > /dev/null
done

echo
echo "e2e: $passed passed, $failed failed, $skipped skipped${failures:+ (failed:$failures)}"
((failed == 0))
