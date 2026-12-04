#!/usr/bin/env bash
set -euo pipefail

output=${1:?Pass an output directory for the Dialog exit audit}
mkdir -p "$output"
output=$(cd "$output" && pwd)
validation=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=$(git -C "$validation" rev-parse --show-toplevel)
revision=$(git -C "$repo" rev-parse --verify "${2:-HEAD}^{commit}")
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
sources="$scratch/sources"
app="$scratch/DialogExitAudit.app"
plist="$app/Contents/Info.plist"
mkdir -p "$sources" "$app/Contents/MacOS"
printf '%s\n' "$revision" > "$output/revision.txt"

for file in Foundation{Theme,ButtonStyle,PresentationHeader,Dialog}.swift; do
    git -C "$repo" show "$revision:shadcn/iosApp/Sources/ComposeFoundationSwiftUI/$file" > "$sources/$file"
done
xcrun swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
    "$sources"/*.swift "$validation/MacDialogExitAudit.swift" -o "$app/Contents/MacOS/DialogExitAudit" \
    2>&1 | tee "$output/build.log"
plutil -create xml1 "$plist"
plutil -insert CFBundleExecutable -string DialogExitAudit "$plist"
plutil -insert CFBundleIdentifier -string com.composefoundation.dialog-exit-audit "$plist"
plutil -insert CFBundlePackageType -string APPL "$plist"

audit() {
    local scenario=$1 expected=$2
    local log="$output/$scenario.log"
    local status=0
    : > "$log"
    open -n -W --stdout "$log" --stderr "$log" "$app" --args "$scenario" || status=$?
    cat "$log"
    if grep -q '^INCONCLUSIVE:' "$log"; then return 2; fi
    [[ "$status" == 0 ]] && ! grep -q '^FAIL:' "$log" && grep -Fxq "$expected" "$log"
}

background=0
audit background 'PASS: measured mid-exit background click was blocked and the post-exit click activated' || background=$?
stable=0
audit stable-escape 'PASS: stable native Escape closed the same centered Dialog fixture exactly once' || stable=$?
reversal=0
audit reversal 'PASS: native backdrop / F6 / Escape rendered close-open-close; only episode 2 delivered onDismiss' || reversal=$?
handoff=0
audit reversal-handoff 'PASS: native backdrop / F6 / Escape rendered close-open-close; only episode 2 delivered onDismiss' || handoff=$?
printf 'background\t%d\nstable-escape\t%d\nreversal\t%d\nreversal-handoff\t%d\n' \
    "$background" "$stable" "$reversal" "$handoff" > "$output/results.tsv"
# A diagnostic handoff cannot satisfy or invalidate the unmodified behavioral route.
if (( background == 1 || stable == 1 || reversal == 1 )); then exit 1; fi
if (( background == 2 || stable == 2 || reversal == 2 )); then exit 2; fi
