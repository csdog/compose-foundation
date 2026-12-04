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
      -D DRAWER_CLOSE_REQUEST_AUDIT \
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
  local guard_enabled="$2"
  local reversal="$3"
  local expected_nested=2 expected_exit_writes=1 expected_panel=2
  local result=0
  local log="$RUNNER_TEMP/drawer-interlock-$label.log"
  local flags=(drawer-nova --trace-drawer-focus --probe-drawer-close-interlock)
  if [[ "$guard_enabled" == true ]]; then
    flags+=(--drawer-close-interlock)
    expected_nested=1
    expected_exit_writes=0
  fi
  if [[ "$reversal" == false ]]; then
    flags+=(--without-reversal)
  else
    expected_panel=3
  fi

  open -n -W --stdout "$log" --stderr "$log" "$app" --args "${flags[@]}" || true
  cat "$log" || result=1
  grep -Fxq 'macOS Reduce Motion=false' "$log" || result=1
  grep -Eq '^DRAWER_INTERLOCK_PRECHECK activePanelKey=true exactPrimaryReturn=true mount=[[:xdigit:]-]+$' "$log" || result=1
  grep -Fxq "DRAWER_INTERLOCK_VETO exact=true reentered=true nestedWrites=$expected_nested retryWrites=1 stillPresented=true" "$log" || result=1
  local sample="eligible=true sameCloseFocused=true exactPrimaryReturn=true panelActivations=1 falseWrites=$expected_exit_writes"
  grep -Fxq "DRAWER_INTERLOCK_SAMPLE phase=first $sample" "$log" || result=1
  if [[ "$reversal" == true ]]; then
    grep -Fxq "DRAWER_INTERLOCK_SAMPLE phase=final $sample" "$log" || result=1
    grep -Fxq 'DRAWER_INTERLOCK_REOPEN exact=true newCloseWrites=1' "$log" || result=1
    if [[ "$guard_enabled" == true ]]; then
      grep -Fxq 'DRAWER_INTERLOCK_EXTERNAL exact=true immediateWrites=0' "$log" || result=1
    else
      grep -Eq '^DRAWER_INTERLOCK_EXTERNAL exact=true immediateWrites=[01]$' "$log" || result=1
    fi
  fi
  grep -Eq "^DRAWER_INTERLOCK_FINAL requestEvidence=true panelActivations=$expected_panel requests=[0-9]+ callbacks=1$" "$log" || result=1
  # Existing caller-focus failure remains observable. Passing this experiment only
  # means the per-presentation close interlock met the request-specific checks.
  grep -q "result observedFocus=false nativeReopen=false backgroundRestored=true BLeaks=0 reversal=$reversal" "$log" || result=1
  if [[ "$guard_enabled" == true ]]; then
    local accepted_generation
    accepted_generation=$(sed -n 's/^DRAWER_CLOSE_GATE generation=\([[:xdigit:]-]*\) outcome=accepted$/\1/p' "$log")
    test "$(grep -c '^DRAWER_CLOSE_GATE .* outcome=accepted$' "$log")" -eq 1 || result=1
    test "$(grep -c '^DRAWER_CLOSE_GATE .* outcome=vetoed$' "$log")" -eq 3 || result=1
    if [[ "$reversal" == true && -n "$accepted_generation" ]]; then
      if grep -Fxq "DRAWER_CLOSE_GATE generation=$accepted_generation outcome=vetoed" "$log"; then result=1; fi
    fi
  fi
  printf '%s\t%s\t%s\n' "$label" "$guard_enabled" "$result" | tee -a "$RUNNER_TEMP/drawer-interlock-results.tsv"
  return "$result"
}

app="$RUNNER_TEMP/DrawerCloseInterlock.app"
uname -m
build_audit "$app"
defaults write "$preference" reduceMotion -bool false
printf 'case\tinterlock\tevidence_status\n' > "$RUNNER_TEMP/drawer-interlock-results.tsv"
result=0
run_trace control-normal false false || result=1
run_trace gated-normal true false || result=1
run_trace control-reversal false true || result=1
run_trace gated-reversal true true || result=1
exit "$result"
