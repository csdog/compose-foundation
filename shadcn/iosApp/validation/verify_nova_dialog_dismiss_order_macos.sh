#!/usr/bin/env bash
set -euo pipefail

output=${1:?Pass a directory for the macOS dismissal logs}
mkdir -p "$output"
output=$(cd "$output" && pwd)
swiftui=$(cd "$(dirname "$0")/.." && pwd)
sources="$swiftui/Sources/ComposeFoundationSwiftUI"
build=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/swiftui-nova-dismiss-order.XXXXXX")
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
    git -C "$swiftui" ls-tree HEAD -- Sources/ComposeFoundationSwiftUI/Foundation{Dialog,PresentationHeader}.swift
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
plutil -insert CFBundleIdentifier -string com.composefoundation.nova-dialog-dismiss-order "$plist"
plutil -insert CFBundlePackageType -string APPL "$plist"
python3 - "$sources/FoundationDialog.swift" "$build/FoundationDialog.swift" <<'PY'
from pathlib import Path
import sys

source, output = (Path(path) for path in sys.argv[1:])
text = source.read_text()
label = '''            Image(systemName: "xmark")
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())'''
if text.count(label) != 1:
    raise SystemExit("Expected one unmodified Close label in the pinned Dialog source")
probe = '''
                .background {
                    DismissOrderCloseFrameProbe()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }'''
output.write_text(text.replace(label, label + probe))
PY
xcrun swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
    "$sources"/Foundation{Theme,ButtonStyle,PresentationHeader,Drawer,Sheet}.swift \
    "$build/FoundationDialog.swift" \
    "$swiftui/validation/MacPresentationFocusAudit.swift" -o "$app/Contents/MacOS/PresentationFocusAudit"

result=0
for mode in animated caller-disabled; do
    args=(dialog-centered --nova --nova-dismiss-order)
    if [[ "$mode" == caller-disabled ]]; then args+=(--no-animation); fi
    log="$output/$mode.log"
    : > "$log"
    open -n -W --stdout "$log" --stderr "$log" "$app" --args "${args[@]}" || result=1
    cat "$log"
    grep -Fqx 'PASS: Nova Return, Escape and physical Close restore the trigger after both lifecycle removal signals' "$log" || result=1
    if grep -q '^FAIL' "$log"; then result=1; fi
done
exit "$result"
