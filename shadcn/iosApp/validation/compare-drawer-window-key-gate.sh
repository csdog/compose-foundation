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
      -D DRAWER_WINDOW_KEY_GATE_AUDIT \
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

run_case() {
  local arm="$1" case_name="$2" reversal=false
  local log="$RUNNER_TEMP/drawer-local-monitor-$arm-$case_name.log"
  local result=0 status=0 phases=(first)
  local flags=(drawer-nova --trace-drawer-focus --probe-drawer-window-key-gate)
  if [[ "$case_name" == reversal ]]; then
    phases+=(final)
    reversal=true
  else
    flags+=(--without-reversal)
  fi
  if [[ "$arm" != disabled ]]; then flags+=(--enable-background-while-exiting); fi
  if [[ "$arm" == monitor ]]; then flags+=(--monitor-drawer-exit-window); fi
  if [[ "$case_name" == controls ]]; then flags+=(--verify-drawer-other-window); fi

  open -n -W --stdout "$log" --stderr "$log" "$app" --args "${flags[@]}" || status=$?
  cat "$log" || result=1
  grep -Fxq 'macOS Reduce Motion=false' "$log" || result=1
  grep -Eq '^DRAWER_WINDOW_PRECHECK activePanelKey=true exactPrimaryReturn=true mount=[[:xdigit:]-]+$' "$log" || result=1
  grep -Fxq 'DRAWER_WINDOW_VETO armed=false' "$log" || result=1

  if [[ "$case_name" == controls ]]; then
    test "$status" -eq 0 || result=1
    grep -Fxq 'PASS: owning window preserves a modified menu shortcut and the other window receives the same unmodified key' "$log" || result=1
    grep -Eq '^DRAWER_WINDOW_MONITOR episode=1 installed=true window=[0-9]+$' "$log" || result=1
    grep -Fxq 'DRAWER_WINDOW_MONITOR episode=1 removed=true' "$log" || result=1
  else
    if [[ "$reversal" == true ]]; then grep -Fxq 'DRAWER_WINDOW_REVERSED armed=false episode=2' "$log" || result=1; fi
    grep -Eq "^DRAWER_WINDOW_FINAL eligible=true armed=false panelActivations=[0-9]+ requests=[0-9]+ callbacks=1 intercepted=[0-9]+$" "$log" || result=1
    local phase
    for phase in "${phases[@]}"; do
      case "$arm" in
        disabled)
          grep -Fxq "DRAWER_WINDOW_SAMPLE phase=$phase eligible=true backgroundEnabled=false exactPrimaryReturn=true primaryKeys=1 panelActivations=1 falseWrites=1" "$log" || result=1 ;;
        split)
          grep -Eq "^DRAWER_WINDOW_SAMPLE phase=$phase eligible=true backgroundEnabled=true exactPrimaryReturn=(true|false) primaryKeys=[0-9]+ panelActivations=[0-9]+ falseWrites=[0-9]+$" "$log" || result=1 ;;
        monitor)
          grep -Fxq "DRAWER_WINDOW_SAMPLE phase=$phase eligible=true backgroundEnabled=true exactPrimaryReturn=false primaryKeys=0 panelActivations=0 falseWrites=0" "$log" || result=1 ;;
      esac
    done
    case "$arm" in
      disabled)
        grep -Fq "result observedFocus=false nativeReopen=false backgroundRestored=true BLeaks=0 reversal=$reversal" "$log" || result=1 ;;
      split)
        grep -Eq "result observedFocus=(true|false) nativeReopen=(true|false) backgroundRestored=true BLeaks=[0-9]+ reversal=$reversal" "$log" || result=1 ;;
      monitor)
        test "$status" -eq 0 || result=1
        grep -Fq "result observedFocus=true nativeReopen=true backgroundRestored=true BLeaks=0 reversal=$reversal" "$log" || result=1
        grep -Fxq 'PASS: Nova Drawer isolates background keyboard input and restores it after dismissal' "$log" || result=1
        local episode code
        for ((episode = 1; episode <= ${#phases[@]}; episode++)); do
          test "$(grep -Ec "^DRAWER_WINDOW_MONITOR episode=$episode installed=true window=[0-9]+$" "$log")" -eq 1 || result=1
          test "$(grep -Fxc "DRAWER_WINDOW_MONITOR episode=$episode removed=true" "$log")" -eq 1 || result=1
          for code in 2 11 35 36; do
            test "$(grep -Ec "^DRAWER_WINDOW_INTERCEPT episode=$episode window=[0-9]+ code=$code route=localMonitor$" "$log")" -eq 1 || result=1
          done
        done
        local requests=$(( 1 + ${#phases[@]} ))
        grep -Fxq "DRAWER_WINDOW_FINAL eligible=true armed=false panelActivations=1 requests=$requests callbacks=1 intercepted=$((4 * ${#phases[@]}))" "$log" || result=1 ;;
    esac
  fi
  printf '%s\t%s\t%s\t%s\n' "$arm" "$case_name" "$status" "$result" | tee -a "$RUNNER_TEMP/drawer-local-monitor-results.tsv"
  return "$result"
}

app="$RUNNER_TEMP/DrawerLocalMonitor.app"
uname -m
build_audit "$app"
defaults write "$preference" reduceMotion -bool false
printf 'variant\tcase\tprocess_status\tevidence_status\n' > "$RUNNER_TEMP/drawer-local-monitor-results.tsv"
result=0
for scenario in normal reversal; do
  for arm in disabled split monitor; do
    run_case "$arm" "$scenario" || result=1
  done
done
run_case monitor controls || result=1
exit "$result"
