#!/usr/bin/env bash
set -euo pipefail

output=${1:?Pass a directory for the Calendar caption audit logs}
mkdir -p "$output"
output=$(cd "$output" && pwd)
validation=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=$(git -C "$validation" rev-parse --show-toplevel)
source_path=shadcn/iosApp/Sources/ComposeFoundationSwiftUI
before=d977621c03db2f4ba6a4a858f3069a44863c40a2
after=f189df44dedd70519d5ca535a633b59af1e5abdd
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
printf 'before %s\nafter %s\n' "$before" "$after" > "$output/revisions.txt"

audit() {
  local mode=$1 revision=$2 expected=$3
  shift 3
  local parent="$scratch/$mode"
  local app="$parent/CalendarCaptionAudit.app"
  local plist="$app/Contents/Info.plist"
  local compile_log="$output/$mode-compile.log"
  local log="$output/$mode.log"
  local file
  mkdir -p "$app/Contents/MacOS" || return 1
  : > "$log"
  : > "$compile_log"
  for file in Foundation{Theme,Calendar,CalendarNavigation,CalendarSelection}.swift; do
    if ! git -C "$repo" show "$revision:$source_path/$file" > "$parent/$file" 2>> "$compile_log"; then
      cat "$compile_log"
      return 1
    fi
  done
  if ! xcrun swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
    "$parent"/Foundation{Theme,Calendar,CalendarNavigation,CalendarSelection}.swift \
    "$validation/MacCalendarCaptionAudit.swift" -o "$app/Contents/MacOS/CalendarCaptionAudit" \
    > "$compile_log" 2>&1; then
    cat "$compile_log"
    return 1
  fi
  plutil -create xml1 "$plist" &&
    plutil -insert CFBundleExecutable -string CalendarCaptionAudit "$plist" &&
    plutil -insert CFBundleIdentifier -string "com.composefoundation.calendar-caption-audit.$mode" "$plist" &&
    plutil -insert CFBundlePackageType -string APPL "$plist" || return 1

  local status=0
  open -n -W --stdout "$log" --stderr "$log" "$app" --args --evidence-prefix "$output/$mode" "$@" || status=$?
  cat "$log"
  [[ "$status" == 0 ]] && ! grep -q '^FAIL:' "$log" && grep -Fxq "$expected" "$log"
}

failed=0
entry=()
if [[ "${CALENDAR_CAPTION_NATIVE_CELL:-0}" == 1 ]]; then entry+=(--native-cell-open); fi
audit before "$before" 'PASS: before exposes two selectable caption no-ops' --expect-unfiltered ${entry[@]+"${entry[@]}"} || failed=1
audit after "$after" 'PASS: after filters both impossible choices and preserves valid caption navigation' ${entry[@]+"${entry[@]}"} || failed=1
exit "$failed"
