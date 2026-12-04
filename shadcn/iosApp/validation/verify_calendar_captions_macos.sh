#!/usr/bin/env bash
set -euo pipefail

output=${1:?Pass a directory for the Calendar caption audit logs}
if [[ "${CALENDAR_CAPTION_ENTRIES_ONLY:-0}" == 1 && "${CALENDAR_CAPTION_WINDOW_SERVER_KEYS:-0}" == 1 ]]; then
  echo 'INCONCLUSIVE: WindowServer keyboard and entries-only checks need separate invocations' >&2
  exit 2
fi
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

build() {
  local mode=$1 revision=$2
  local parent="$scratch/$mode"
  local app="$parent/CalendarCaptionAudit.app"
  local plist="$app/Contents/Info.plist"
  local compile_log="$output/$mode-compile.log"
  local file
  mkdir -p "$app/Contents/MacOS" || return 1
  : > "$compile_log"
  for file in Foundation{Theme,Calendar,CalendarNavigation,CalendarSelection}.swift; do
    if ! git -C "$repo" show "$revision:$source_path/$file" > "$parent/$file" 2>> "$compile_log"; then
      cat "$compile_log"
      return 1
    fi
  done
  if ! xcrun swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
    "$parent"/Foundation{Theme,Calendar,CalendarNavigation,CalendarSelection}.swift \
    "$validation"/MacCalendarCaption{Audit,WindowServer}.swift -o "$app/Contents/MacOS/CalendarCaptionAudit" \
    > "$compile_log" 2>&1; then
    cat "$compile_log"
    return 1
  fi
  plutil -create xml1 "$plist" &&
    plutil -insert CFBundleExecutable -string CalendarCaptionAudit "$plist" &&
    plutil -insert CFBundleIdentifier -string "com.composefoundation.calendar-caption-audit.$mode" "$plist" &&
    plutil -insert CFBundlePackageType -string APPL "$plist" || return 1
}

audit() {
  local mode=$1 scenario=$2 expected=$3
  shift 3
  local app="$scratch/$mode/CalendarCaptionAudit.app"
  local log="$output/$scenario.log"
  : > "$log"
  local status=0
  open -n -W --stdout "$log" --stderr "$log" "$app" --args --evidence-prefix "$output/$scenario" "$@" || status=$?
  cat "$log"
  [[ "$status" == 0 ]] && ! grep -Eq '^(FAIL|INCONCLUSIVE):' "$log" && grep -Fxq "$expected" "$log"
}

failed=0
for mode in before after; do
  revision="$after"
  expected='PASS: after filters both impossible choices and preserves valid caption navigation'
  args=()
  if [[ "$mode" == before ]]; then
    revision="$before"
    expected='PASS: before exposes two selectable caption no-ops'
    args+=(--expect-unfiltered)
  fi
  if ! build "$mode" "$revision"; then
    failed=1
    continue
  fi
  if [[ "${CALENDAR_CAPTION_ENTRIES_ONLY:-0}" == 1 ]]; then
    for caption in month year; do
      audit "$mode" "$mode-$caption-entries" "PASS: observed native Calendar $caption menu entries" \
        --entries-only "$caption" ${args[@]+"${args[@]}"} || failed=1
    done
  else
    if [[ "${CALENDAR_CAPTION_WINDOW_SERVER_KEYS:-0}" == 1 ]]; then
      args+=(--window-server-keys)
    elif [[ "${CALENDAR_CAPTION_BALANCED_POINTER:-0}" == 1 ]]; then
      args+=(--balanced-pointer)
    fi
    audit "$mode" "$mode" "$expected" ${args[@]+"${args[@]}"} || failed=1
  fi
done
exit "$failed"
