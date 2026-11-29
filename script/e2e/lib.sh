#!/bin/bash
# Shared by run-e2e.sh and script/e2e/*.sh: paths, the debug CLI, polling, and the helpers built on demand.
# Source it. It runs nothing on its own.

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
e2e_dir="$repo/.debug/e2e" # gitignored, with the rest of .debug
# shellcheck disable=SC2034 # the scripts that source this file use it
debug_app="$repo/.debug/AeroSpork-Debug.app"
cli="$repo/.debug/aerospork"
probe_bundle_id=com.wbs.aerospork.e2e.probe
rule_bundle_id=com.wbs.aerospork.e2e.rule

die() { echo "!!! $*" >&2; exit 1; }
aero() { "$cli" "$@"; }

# wait_until <seconds> <command...>: true once the command succeeds, false when time runs out.
wait_until() {
    local deadline=$((SECONDS + $1))
    shift
    until "$@"; do
        ((SECONDS >= deadline)) && return 1
        sleep 0.2
    done
}

# holds_for <seconds> <command...>: true when the command succeeds on every poll for that long.
holds_for() {
    local deadline=$((SECONDS + $1))
    shift
    while ((SECONDS < deadline)); do
        "$@" || return 1
        sleep 0.2
    done
}

debug_pid() { pgrep -x AeroSporkApp; }
release_pid() { pgrep -x AeroSpork; }
cli_answers() { "$cli" list-monitors --count > /dev/null 2>&1; }

# quit_debug: SIGTERM, which runs the quit cleanup that puts every window back on screen. Waits for the exit.
quit_debug() {
    local pid
    pid="$(debug_pid)" || return 0
    kill -TERM "$pid"
    wait_until 30 not_running "$pid" || { echo "!!! The debug copy (pid $pid) did not quit in 30 s." >&2; return 1; }
}
not_running() { ! kill -0 "$1" 2> /dev/null; }

# build_e2e_tools: compiles each helper whose source is newer than its binary, into .debug/e2e/.
build_e2e_tools() {
    mkdir -p "$e2e_dir"
    local src="$repo/script/e2e" xcrun=/usr/bin/xcrun
    stale() { ! test "$e2e_dir/$1" -nt "$src/$2"; }
    if stale vdisp vdisp.m; then
        "$xcrun" clang -fobjc-arc -framework Foundation -framework CoreGraphics -framework ColorSync \
            "$src/vdisp.m" -o "$e2e_dir/vdisp" || return 1
    fi
    if stale lock lock.c; then "$xcrun" clang "$src/lock.c" -o "$e2e_dir/lock" || return 1; fi
    if stale E2EProbe probe-app.swift; then "$xcrun" swiftc -O "$src/probe-app.swift" -o "$e2e_dir/E2EProbe" || return 1; fi
    # Two bundles of one binary: the second has a bundle ID of its own for the window-rule case.
    make_probe_bundle E2EProbe "$probe_bundle_id" && make_probe_bundle E2ERule "$rule_bundle_id"
}

make_probe_bundle() { # <name> <bundle id>
    local bundle="$e2e_dir/$1.app"
    rm -rf "$bundle"
    mkdir -p "$bundle/Contents/MacOS"
    cp "$e2e_dir/E2EProbe" "$bundle/Contents/MacOS/E2EProbe"
    cat > "$bundle/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleIdentifier</key><string>$2</string>
    <key>CFBundleName</key><string>$1</string>
    <key>CFBundleExecutable</key><string>E2EProbe</string>
    <key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
EOF
    codesign -s - -f "$bundle" > /dev/null 2>&1
}
