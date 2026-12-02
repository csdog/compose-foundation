#!/usr/bin/env bash
set -euo pipefail

output=${1:?Pass a directory for the macOS horizontal motion logs}
mkdir -p "$output"
output=$(cd "$output" && pwd)
swiftui=$(cd "$(dirname "$0")/.." && pwd)
sources="$swiftui/Sources/ComposeFoundationSwiftUI"
build=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/swiftui-nova-horizontal-motion.XXXXXX")
domain=com.apple.universalaccess
key=reduceMotion
previous=absent
changed=false

cleanup() {
    local status=$?
    if [[ "$changed" == true ]]; then
        case "$previous" in
            absent) defaults delete "$domain" "$key" || status=1 ;;
            *) defaults write "$domain" "$key" -bool "$previous" || status=1 ;;
        esac
    fi
    rm -rf "$build" || status=1
    exit "$status"
}
trap cleanup EXIT

{
    git -C "$swiftui" rev-parse HEAD
    git -C "$swiftui" ls-tree HEAD -- Sources/ComposeFoundationSwiftUI/Foundation{Sheet,PresentationHeader}.swift
    xcodebuild -version
    sw_vers
    uname -m
} > "$output/environment.txt"

if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
    if value=$(defaults read "$domain" "$key" 2>/dev/null); then
        [[ "$(defaults read-type "$domain" "$key")" == 'Type is boolean' ]]
        case "$value" in
            1|true|YES) previous=true ;;
            0|false|NO) previous=false ;;
            *) echo 'The hosted runner has an unreadable Reduce Motion preference.' >&2; exit 1 ;;
        esac
    fi
    defaults write "$domain" "$key" -bool false
    changed=true
fi

app="$build/PresentationFocusAudit.app"
plist="$app/Contents/Info.plist"
mkdir -p "$app/Contents/MacOS"
plutil -create xml1 "$plist"
plutil -insert CFBundleExecutable -string PresentationFocusAudit "$plist"
plutil -insert CFBundleIdentifier -string com.composefoundation.nova-sheet-horizontal-motion "$plist"
plutil -insert CFBundlePackageType -string APPL "$plist"
xcrun swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
    "$sources"/Foundation{Theme,ButtonStyle,Input,PresentationHeader,Drawer,Dialog,Sheet}.swift \
    "$swiftui/validation/MacPresentationFocusAudit.swift" -o "$app/Contents/MacOS/PresentationFocusAudit"

log="$output/motion.log"
: > "$log"
result=0
open -n -W --stdout "$log" --stderr "$log" "$app" --args sheet-trailing-nova --check-horizontal-motion || result=1
cat "$log"
grep -Fqx 'PASS: Nova Sheet leading and trailing motion follows both physical edges in LTR and RTL' "$log" || result=1
if grep -q '^FAIL' "$log"; then result=1; fi
exit "$result"
