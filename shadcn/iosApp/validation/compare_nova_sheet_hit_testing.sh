#!/usr/bin/env bash
set -euo pipefail

baseline="${1:?Pass the pre-fix commit}"
output="${2:?Pass the output directory}"
swiftui=shadcn/iosApp
sources="$swiftui/Sources/ComposeFoundationSwiftUI"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
mkdir -p -- "$output"

git show "$baseline:$sources/FoundationSheet.swift" > "$work/FoundationSheet.swift"
{
  git rev-parse "$baseline" HEAD
  xcodebuild -version
  sw_vers
} > "$output/environment.txt"

run_case() {
  local variant=$1 sheet=$2 app log plist
  app="$work/$variant/SheetDismissalAudit.app"
  log="$output/$variant.log"
  plist="$app/Contents/Info.plist"
  mkdir -p "$app/Contents/MacOS"
  plutil -create xml1 "$plist"
  plutil -insert CFBundleExecutable -string SheetDismissalAudit "$plist"
  plutil -insert CFBundleIdentifier -string "com.composefoundation.sheet-dismissal-audit.$variant" "$plist"
  plutil -insert CFBundlePackageType -string APPL "$plist"
  xcrun swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
    "$sources"/Foundation{Theme,ButtonStyle,Input,PresentationHeader,Drawer,Dialog}.swift \
    "$sheet" "$swiftui/validation/MacPresentationFocusAudit.swift" \
    -o "$app/Contents/MacOS/SheetDismissalAudit"
  open -n -W --stdout "$log" --stderr "$log" "$app" --args sheet-trailing-nova || true
  cat "$log"
}

run_case before "$work/FoundationSheet.swift"
run_case after "$sources/FoundationSheet.swift"

grep -q '^Nova Sheet click delivery in ms:' "$output/before.log"
if grep -q '^FAIL' "$output/before.log"; then
  grep -q '^FAIL Nova Sheet taps reached the background or an underlying view during dismissal:' "$output/before.log"
fi
grep -q '^PASS: sheet-trailing-nova blocks the background during panel exit' "$output/after.log"
if grep -q '^FAIL' "$output/after.log"; then exit 1; fi
