#!/usr/bin/env bash
set -euo pipefail

output=${1:?Pass a directory for the PopoverTrigger audit logs}
after=${2:?Pass the exact fixed product commit SHA}
before=e6a125c55e1cc9885a57cb9fa8c301d112bd4a42
if [[ ! "$after" =~ ^[0-9a-f]{40}$ || "$after" == "$before" ]]; then
  printf 'Expected a different 40-character fixed product commit SHA\n' >&2
  exit 1
fi
mkdir -p "$output"
output=$(cd "$output" && pwd)
validation=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=$(git -C "$validation" rev-parse --show-toplevel)
source_path=shadcn/iosApp/Sources/ComposeFoundationSwiftUI
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
printf 'before %s\nafter %s\n' "$before" "$after" > "$output/revisions.txt"

audit() {
  local mode=$1 revision=$2 expected=$3
  shift 3
  local sources="$scratch/$mode"
  local app="$sources/PopoverTriggerAudit.app"
  local plist="$app/Contents/Info.plist"
  local compile_log="$output/$mode-compile.log"
  local log="$output/$mode.log"
  local file
  mkdir -p "$app/Contents/MacOS" || return 1
  : > "$log"
  : > "$compile_log"
  for file in Foundation{Theme,Popover}.swift; do
    if ! git -C "$repo" show "$revision:$source_path/$file" > "$sources/$file" 2>> "$compile_log"; then
      cat "$compile_log"
      return 1
    fi
  done
  if ! xcrun swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
    "$sources"/Foundation{Theme,Popover}.swift "$validation/MacPopoverTriggerAudit.swift" \
    -o "$app/Contents/MacOS/PopoverTriggerAudit" > "$compile_log" 2>&1; then
    cat "$compile_log"
    return 1
  fi
  plutil -create xml1 "$plist" &&
    plutil -insert CFBundleExecutable -string PopoverTriggerAudit "$plist" &&
    plutil -insert CFBundleIdentifier -string "com.composefoundation.popover-trigger-audit.$mode" "$plist" &&
    plutil -insert CFBundlePackageType -string APPL "$plist" || return 1

  local status=0
  open -n -W --stdout "$log" --stderr "$log" "$app" "$@" || status=$?
  cat "$log"
  [[ "$status" == 0 ]] && ! grep -q '^FAIL:' "$log" && grep -Fxq "$expected" "$log"
}

before_status=0
audit before "$before" 'PASS: before attempts dismissal on the trigger mouse down before button release' \
  --args --expect-early-dismissal || before_status=$?
after_status=0
audit after "$after" 'PASS: after preserves release-time close, native Escape and reopen, veto, drag-off, and outside dismissal' || after_status=$?
printf 'before\t%d\nafter\t%d\n' "$before_status" "$after_status" > "$output/results.tsv"
if (( before_status != 0 || after_status != 0 )); then exit 1; fi
