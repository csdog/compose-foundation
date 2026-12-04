#!/usr/bin/env bash
set -euo pipefail

swiftui=shadcn/iosApp
sources="$swiftui/Sources/ComposeFoundationSwiftUI"
build_audit() {
  local app="$1"
  mkdir -p "$app/Contents/MacOS"
  local plist="$app/Contents/Info.plist"
  plutil -create xml1 "$plist" &&
    plutil -insert CFBundleExecutable -string DrawerFocus "$plist" &&
    plutil -insert CFBundleIdentifier -string com.composefoundation.drawer-focus "$plist" &&
    plutil -insert CFBundlePackageType -string APPL "$plist" &&
    xcrun swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
      -D DRAWER_MOUNTED_FOCUS_AUDIT \
      "$sources"/Foundation{Theme,ButtonStyle,PresentationHeader,Dialog,Sheet,Drawer}.swift \
      "$swiftui/validation/MacPresentationFocusAudit.swift" -o "$app/Contents/MacOS/DrawerFocus"
}

preference=com.apple.universalaccess
saved=absent
if previous=$(defaults read "$preference" reduceMotion 2>/dev/null); then
  test "$(defaults read-type "$preference" reduceMotion)" = 'Type is boolean'
  case "$previous" in
    0|false|NO) saved=false ;;
    1|true|YES) saved=true ;;
    *) exit 2 ;;
  esac
fi
restore_motion() {
  if [[ "$saved" == absent ]]; then
    defaults delete "$preference" reduceMotion 2>/dev/null || true
  else
    defaults write "$preference" reduceMotion -bool "$saved"
  fi
}
trap restore_motion EXIT

run_trace() {
  local label="$1"
  local reduced="$2"
  shift 2
  local log="$RUNNER_TEMP/drawer-$label.log"
  local process_status=0 result=0 requests=2
  defaults write "$preference" reduceMotion -bool "$reduced" || return
  open -n -W --stdout "$log" --stderr "$log" "$app" --args \
    drawer-nova --trace-drawer-focus --probe-drawer-mounted-focus "$@" || process_status=$?
  cat "$log" || result=1
  grep -Fxq "macOS Reduce Motion=$reduced" "$log" || result=1
  grep -Eq '^DRAWER_MOUNTED_PRECHECK activePanelKey=true exactPrimaryReturn=true mount=[[:xdigit:]-]+$' "$log" || result=1
  if [[ "$label" == control-* && "$reduced" == false ]]; then
    grep -q 'result observedFocus=false nativeReopen=false backgroundRestored=true BLeaks=0' "$log" || result=1
    grep -q '^DRAWER_MOUNTED_SAMPLE phase=first eligible=true ' "$log" || result=1
    if [[ "$label" == *-reversal ]]; then
      grep -q '^DRAWER_MOUNTED_SAMPLE phase=final eligible=true ' "$log" || result=1
    fi
  else
    # A successful candidate must satisfy the existing strict AppKit B/D checks.
    test "$process_status" -eq 0 || result=1
    grep -q 'result observedFocus=true nativeReopen=true backgroundRestored=true BLeaks=0' "$log" || result=1
    grep -Fxq 'PASS: Nova Drawer isolates background keyboard input and restores it after dismissal' "$log" || result=1
    if [[ "$label" == *-reversal ]]; then requests=3; fi
    grep -Fxq "DRAWER_MOUNTED_FINAL safe=true panelActivations=1 requests=$requests callbacks=1" "$log" || result=1
  fi
  if [[ "$label" == mounted-* && "$reduced" == false ]]; then
    local suffix='eligible=true sameCloseFocused=true exactPrimaryReturn=true panelActionBlocked=true closeRequestsUnchanged=true'
    grep -Fxq "DRAWER_MOUNTED_SAMPLE phase=first $suffix" "$log" || result=1
    if [[ "$label" == *-reversal ]]; then
      grep -Fxq "DRAWER_MOUNTED_SAMPLE phase=final $suffix" "$log" || result=1
    fi
    test "$(grep -c '^DRAWER_MOUNTED releasing completed panel id=' "$log")" -eq 1 || result=1
  elif grep -q '^DRAWER_MOUNTED releasing completed panel id=' "$log"; then
    result=1
  fi
  printf '%s\t%s\t%s\t%s\n' "$label" "$reduced" "$process_status" "$result" | tee -a "$RUNNER_TEMP/drawer-results.tsv"
  return "$result"
}

app="$RUNNER_TEMP/DrawerFocus.app"
uname -m
build_audit "$app"
printf 'case\treduce_motion\tprocess_status\tevidence_status\n' > "$RUNNER_TEMP/drawer-results.tsv"
result=0
run_trace control-normal false --without-reversal || result=1
run_trace mounted-normal false --without-reversal --hold-drawer-panel-focus || result=1
run_trace control-reversal false || result=1
run_trace mounted-reversal false --hold-drawer-panel-focus || result=1
run_trace control-reduced true || result=1
run_trace mounted-reduced true --hold-drawer-panel-focus || result=1
exit "$result"
