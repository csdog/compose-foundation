#!/usr/bin/env bash
set -euo pipefail

output=${1:?Pass a directory for native SheetTrigger logs}
mkdir -p "$output"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
app="$scratch/SheetTriggerFocusAudit.app"
mkdir -p "$app/Contents/MacOS"
plist="$app/Contents/Info.plist"
plutil -create xml1 "$plist"
plutil -insert CFBundleExecutable -string SheetTriggerFocusAudit "$plist"
plutil -insert CFBundleIdentifier -string com.composefoundation.sheet-trigger-focus-audit "$plist"
plutil -insert CFBundlePackageType -string APPL "$plist"

swiftui=shadcn/iosApp
sources="$swiftui/Sources/ComposeFoundationSwiftUI"
xcrun swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
    "$sources"/Foundation{Theme,ButtonStyle,PresentationHeader,Sheet}.swift \
    "$swiftui/validation/MacSheetTriggerFocusAudit.swift" \
    -o "$app/Contents/MacOS/SheetTriggerFocusAudit"

status=0
for scenario in first second programmatic; do
    log="$output/$scenario.log"
    : > "$log"
    launch_status=0
    open -n -W --stdout "$log" --stderr "$log" "$app" --args "$scenario" || launch_status=$?
    cat "$log"
    if grep -q '^FAIL:' "$log"; then
        status=1
    elif grep -q '^INCONCLUSIVE:' "$log"; then
        if [[ "$status" == 0 ]]; then status=2; fi
    elif [[ "$launch_status" != 0 ]] || ! grep -q '^PASS:' "$log"; then
        status=1
    fi
done
exit "$status"
