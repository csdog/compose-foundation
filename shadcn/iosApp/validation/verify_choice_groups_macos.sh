#!/usr/bin/env bash
set -euo pipefail

output=${1:?Pass an output directory for the macOS grouped-choice audit logs}
mkdir -p "$output"
output=$(cd "$output" && pwd)
swiftui=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
sources="$swiftui/Sources/ComposeFoundationSwiftUI"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

run_audit() {
    local component="$1" bundle_component="$2"
    local executable="Grouped${component}Audit"
    local app="$scratch/$executable.app"
    local plist="$app/Contents/Info.plist"
    local log="$output/$bundle_component.log"
    mkdir -p "$app/Contents/MacOS" &&
        plutil -create xml1 "$plist" &&
        plutil -insert CFBundleExecutable -string "$executable" "$plist" &&
        plutil -insert CFBundleIdentifier -string "com.composefoundation.$bundle_component-audit" "$plist" &&
        plutil -insert CFBundlePackageType -string APPL "$plist" || return 1
    xcrun swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
        "$sources/FoundationTheme.swift" "$sources/Foundation$component.swift" \
        "$swiftui/validation/Mac$executable.swift" -o "$app/Contents/MacOS/$executable" || return 1

    local launch_status=0
    : > "$log" || return 1
    open -n -W --stdout "$log" --stderr "$log" "$app" || launch_status=$?
    cat "$log" || return 1
    [[ "$launch_status" == 0 ]] && grep -q '^PASS:' "$log" && ! grep -q '^FAIL:' "$log"
}

failed=0
run_audit Select select || failed=1
run_audit Combobox combobox || failed=1
exit "$failed"
