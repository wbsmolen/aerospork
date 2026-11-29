#!/bin/bash
# usage: script/e2e/with-virtual-display.sh [--serial <hex>] <x> <y> -- <command>...
# Adds a virtual 1920x1080 panel at x,y (macOS snaps it to the nearest edge), waits until the running debug copy
# lists it, runs the command, removes the panel, and checks that the debug copy lets it go. The command gets
# E2E_PANEL_UUID, E2E_PANEL_MONITOR_ID and E2E_PANEL_ORIGIN. The same serial always gives the same UUID.
# Exits with the command's status, or 1 when the panel does not come or go.
#
# run-e2e.sh sources this file for panel_add and panel_remove.

# shellcheck source=script/e2e/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

panel_pid=""

# The debug copy's monitor ID of the panel with this UUID, from list-monitors --json. Empty when it is not listed.
monitor_id_of_uuid() {
    aero list-monitors --json --format '%{monitor-id} %{monitor-fingerprint}' |
        jq -r --arg uuid "$1" '.[] | select(.["monitor-fingerprint"] | contains($uuid)) | .["monitor-id"]'
}
uuid_listed() { test -n "$(monitor_id_of_uuid "$1")"; }
uuid_gone() { ! uuid_listed "$1"; }

# panel_add <x> <y> [serial hex]: sets panel_pid, panel_uuid, panel_origin and panel_monitor_id.
panel_add() {
    local out="$e2e_dir/vdisp.out" line
    panel_uuid=""
    "$e2e_dir/vdisp" "$@" > "$out" 2>&1 7>&- & # 7>&-: run-e2e.sh's probe must see its input end
    panel_pid=$!
    if ! wait_until 10 grep -q '^display ' "$out"; then
        echo "!!! vdisp placed no display: $(cat "$out")" >&2
        panel_remove
        return 1
    fi
    # display <id> uuid <uuid> at <x>,<y> (config err <n>)
    line="$(grep '^display ' "$out")"
    panel_uuid="$(echo "$line" | awk '{print $4}')"
    panel_origin="$(echo "$line" | awk '{print $6}')"
    if ! wait_until 10 uuid_listed "$panel_uuid"; then
        echo "!!! The debug copy did not list the panel $panel_uuid within 10 s." >&2
        panel_remove
        return 1
    fi
    sleep 1 # past the 250 ms monitor debounce in GlobalObserver, and the rearrange and refresh after it
    panel_monitor_id="$(monitor_id_of_uuid "$panel_uuid")"
    echo "panel $panel_uuid at $panel_origin is monitor $panel_monitor_id"
}

# panel_remove: ends vdisp, and checks that the debug copy no longer lists the panel.
panel_remove() {
    test -n "$panel_pid" || return 0
    kill -TERM "$panel_pid" 2> /dev/null
    wait "$panel_pid" 2> /dev/null
    panel_pid=""
    test -n "${panel_uuid:-}" || return 0
    wait_until 10 uuid_gone "$panel_uuid" || { echo "!!! The debug copy still lists the panel $panel_uuid." >&2; return 1; }
    sleep 1
}

if test "${BASH_SOURCE[0]}" = "$0"; then
    set -u
    serial=""
    if test "${1:-}" = --serial; then
        serial="$2"
        shift 2
    fi
    test $# -ge 4 && test "$3" = -- || die "usage: $0 [--serial <hex>] <x> <y> -- <command>..."
    x="$1" y="$2"
    shift 3
    cli_answers || die "No debug copy answers. Start one: ./launch-debug-app.sh (or run ./run-e2e.sh)."
    command -v jq > /dev/null || die "jq is missing (macOS 15 and later ship /usr/bin/jq)."
    build_e2e_tools || die "Could not build the e2e helpers."
    trap panel_remove EXIT
    panel_add "$x" "$y" ${serial:+"$serial"} || exit 1
    aero list-monitors --json --format '%{monitor-id} %{monitor-name} %{monitor-fingerprint}'
    aero list-workspaces --monitor "$panel_monitor_id" --visible --json
    E2E_PANEL_UUID="$panel_uuid" E2E_PANEL_MONITOR_ID="$panel_monitor_id" E2E_PANEL_ORIGIN="$panel_origin" "$@"
    status=$?
    panel_remove || status=1
    exit "$status"
fi
