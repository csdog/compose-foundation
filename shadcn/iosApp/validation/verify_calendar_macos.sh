#!/usr/bin/env bash
set -euo pipefail

output=${1:?Pass a directory for the Calendar audit logs}
mkdir -p "$output"
output=$(cd "$output" && pwd)
swiftui=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
sources="$swiftui/Sources/ComposeFoundationSwiftUI"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

xcrun swiftc -swift-version 6 -parse-as-library \
  "$sources"/Foundation{Theme,CalendarNavigation,CalendarSelection,Checkbox}.swift \
  "$swiftui/validation/SelectionAudit.swift" -o "$scratch/selection-audit"
"$scratch/selection-audit"

app="$scratch/CalendarAudit.app"
mkdir -p "$app/Contents/MacOS"
plist="$app/Contents/Info.plist"
plutil -create xml1 "$plist"
plutil -insert CFBundleExecutable -string CalendarAudit "$plist"
plutil -insert CFBundleIdentifier -string com.composefoundation.calendar-audit "$plist"
plutil -insert CFBundlePackageType -string APPL "$plist"
xcrun swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
  "$sources"/Foundation{Theme,Calendar,CalendarNavigation,CalendarSelection}.swift \
  "$swiftui/validation/MacCalendarAudit.swift" -o "$app/Contents/MacOS/CalendarAudit"

failed=0
for direction in ltr rtl; do
  label=$(printf '%s' "$direction" | tr a-z A-Z)
  for scenario in pointer outside-enabled outside-disabled one two rapid-one rapid-two rapid-unbounded external rapid-exit rejected; do
    args=("--$direction")
    case "$scenario" in
      pointer) expected='Calendar rejects disabled days, accepts selection, and stops at the month boundary' ;;
      outside-enabled) args+=(--outside-day --unbounded); expected='Calendar selects an enabled outside day' ;;
      outside-disabled) args+=(--outside-day); expected='Calendar rejects an out-of-bounds outside day' ;;
      one) args+=(--keyboard); expected='Calendar keyboard moves focus independently from selection' ;;
      two) args+=(--keyboard --two-months); expected='two-month Calendar keyboard crosses between dates without changing selection until activation' ;;
      rapid-one|rapid-two|rapid-unbounded)
        args+=(--keyboard --rapid-activation)
        if [[ "$scenario" != rapid-one ]]; then args+=(--two-months); fi
        if [[ "$scenario" == rapid-unbounded ]]; then args+=(--unbounded); fi
        expected='immediate Calendar activation commits the newly requested date'
        ;;
      external) args+=(--keyboard --external-selection); expected='external Calendar month changes preserve outside keyboard focus' ;;
      rapid-exit) args+=(--keyboard --rapid-exit); expected='Tab cancels an uncompleted Calendar focus handoff' ;;
      rejected) args+=(--keyboard --reject-selection); expected='a rejected Calendar selection does not block a later external month update' ;;
    esac
    log="$output/$direction-$scenario.log"
    : > "$log"
    status=0
    open -n -W --stdout "$log" --stderr "$log" "$app" --args "${args[@]}" || status=$?
    cat "$log"
    if [[ "$status" != 0 ]] || grep -q '^FAIL:' "$log" || ! grep -Fxq "PASS: $label $expected" "$log"; then
      failed=1
    fi
  done
done
exit "$failed"
