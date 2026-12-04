#!/usr/bin/env bash
set -euo pipefail

output=${1:?Pass a directory for the Calendar viewport audit logs}
expected=${CALENDAR_VIEWPORT_EXPECT:-legacy}
if [[ "$expected" != legacy && "$expected" != shared ]]; then
  echo 'CALENDAR_VIEWPORT_EXPECT must be legacy or shared' >&2
  exit 2
fi
mkdir -p "$output"
output=$(cd "$output" && pwd)
validation=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
swiftui=$(dirname "$validation")
sources="$swiftui/Sources/ComposeFoundationSwiftUI"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

app="$scratch/CalendarViewportAudit.app"
plist="$app/Contents/Info.plist"
mkdir -p "$app/Contents/MacOS"
plutil -create xml1 "$plist"
plutil -insert CFBundleExecutable -string CalendarViewportAudit "$plist"
plutil -insert CFBundleIdentifier -string com.composefoundation.calendar-viewport-audit "$plist"
plutil -insert CFBundlePackageType -string APPL "$plist"
if ! xcrun swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
  "$sources"/Foundation{Theme,Calendar,CalendarNavigation,CalendarSelection}.swift \
  "$validation/MacCalendarViewportAudit.swift" -o "$app/Contents/MacOS/CalendarViewportAudit" \
  > "$output/compile.log" 2>&1; then
  cat "$output/compile.log"
  exit 1
fi

args=()
if [[ "$expected" == legacy ]]; then args+=(--expect-legacy); fi
if [[ "${CALENDAR_VIEWPORT_KEYBOARD:-0}" == 1 ]]; then args+=(--keyboard); fi
printf 'source %s\nexpected %s\nkeyboard %s\n' "$(git -C "$validation" rev-parse HEAD)" "$expected" \
  "${CALENDAR_VIEWPORT_KEYBOARD:-0}" > "$output/scenarios.txt"
failed=0
for direction in LTR RTL; do
  direction_flag=--ltr
  if [[ "$direction" == RTL ]]; then direction_flag=--rtl; fi
  for scenario in single stacked horizontal wrapped; do
    log="$output/$direction-$scenario.log"
    : > "$log"
    status=0
    open -n -W --stdout "$log" --stderr "$log" "$app" --args "$direction_flag" "--$scenario" \
      ${args[@]+"${args[@]}"} || status=$?
    cat "$log"
    if [[ "$status" != 0 ]] || grep -Eq '^(FAIL|INCONCLUSIVE):' "$log" ||
      ! grep -Fxq "PASS: native Calendar viewport $scenario $direction" "$log"; then
      failed=1
    fi
  done
done
exit "$failed"
