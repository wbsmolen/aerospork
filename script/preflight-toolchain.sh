#!/bin/bash
# Sourced by script/setup.sh, after its `swift` function, so every build and test script runs it.
# A wrong toolchain does not fail: `swift build` stops at 0 compiled files and spins at 100% CPU with
# no error. These checks take under a second and name the fix. dev-docs/development.md#toolchain.
#
# Passing once exports AEROSPORK_PREFLIGHT_DONE, so the scripts a script runs skip it.
# AEROSPORK_SKIP_PREFLIGHT=1 skips it, for a toolchain you know works.

preflight_fail() {
    {
        echo "!!! Toolchain preflight: $1"
        shift
        for line in "$@"; do echo "    $line"; done
        echo "    See dev-docs/development.md#toolchain. AEROSPORK_SKIP_PREFLIGHT=1 skips this check."
    } > /dev/stderr
    exit 1
}

preflight_toolchain() {
    local developer_dir sdk_version macos_version wanted swift_line have
    local xcode_hint="Select Xcode: sudo xcode-select -s /Applications/Xcode.app, or put DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer before the command."

    developer_dir="$(/usr/bin/xcode-select -p 2> /dev/null)" ||
        preflight_fail "no developer directory is selected." "$xcode_hint"
    case "$developer_dir" in
        */CommandLineTools*)
            preflight_fail "the Command Line Tools are selected ($developer_dir), not Xcode." \
                "The app bundle builds need xcodebuild, which only Xcode has." "$xcode_hint"
            ;;
    esac

    # An older SDK than the macOS is the Xcode that does not match the macOS. A newer one is fine:
    # Xcode runs on the macOS before it.
    sdk_version="$(/usr/bin/xcrun --sdk macosx --show-sdk-version 2> /dev/null)" ||
        preflight_fail "the Xcode at $developer_dir has no usable macOS SDK." "$xcode_hint"
    macos_version="$(/usr/bin/sw_vers -productVersion)"
    if test "${sdk_version%%.*}" -lt "${macos_version%%.*}"; then
        preflight_fail "the macOS SDK is $sdk_version, older than macOS $macos_version." \
            "Install the Xcode for macOS ${macos_version%%.*} (a beta Xcode on a beta macOS), then select it." \
            "Selected now: $developer_dir"
    fi

    if test "${AEROSPORK_SWIFT:-}" = swiftly; then
        # TRADEOFF: Apple seed builds end in a lowercase letter (25A5279m). A beta it misses still hangs.
        if /usr/bin/sw_vers -buildVersion | /usr/bin/grep -q '[a-z]$'; then
            preflight_fail "AEROSPORK_SWIFT=swiftly on a beta macOS ($macos_version $(/usr/bin/sw_vers -buildVersion))." \
                "The swiftly toolchain hangs against a beta SDK. Unset AEROSPORK_SWIFT to build with Xcode's toolchain."
        fi
    fi

    wanted="$(/usr/bin/tr -d '[:space:]' < .swift-version | /usr/bin/cut -d. -f1-2)"
    swift_line="$(swift --version 2> /dev/null | /usr/bin/grep -m1 -o 'Swift version [0-9]*\.[0-9]*')" ||
        preflight_fail "\`swift --version\` failed (AEROSPORK_SWIFT=${AEROSPORK_SWIFT:-unset})." \
            "Run it yourself to see why. Unset AEROSPORK_SWIFT to build with Xcode's toolchain."
    have="${swift_line#Swift version }"
    if test "$have" != "$wanted"; then
        preflight_fail "the Swift toolchain is $have, and .swift-version wants $wanted." \
            "AEROSPORK_SWIFT=${AEROSPORK_SWIFT:-unset}, TOOLCHAINS=${TOOLCHAINS:-unset}, developer directory $developer_dir." \
            "Select the Xcode that ships Swift $wanted, or, if this toolchain is the one to use, update .swift-version."
    fi
}

if test -z "${AEROSPORK_PREFLIGHT_DONE:-}" && test -z "${AEROSPORK_SKIP_PREFLIGHT:-}"; then
    preflight_toolchain
    export AEROSPORK_PREFLIGHT_DONE=1
fi
