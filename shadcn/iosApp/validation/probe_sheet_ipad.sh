#!/usr/bin/env bash
set -euo pipefail

output="${1:?Pass the artifact directory}"
swiftui=shadcn/iosApp
bundle=com.toutiaoyan.compose.foundation.audit
mkdir -p "$output"
work="$(mktemp -d)"
device=''
cleanup() {
  if [[ -n "$device" ]]; then
    xcrun simctl shutdown "$device" || true
    xcrun simctl delete "$device" || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT

python3 shadcn/registry/build.py --output "$work/registry"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
current_sources=("$swiftui"/Sources/ComposeFoundationSwiftUI/*.swift)
build() {
  local app="$1"
  shift
  mkdir -p "$app"
  cp "$swiftui/validation/IOSAuditInfo.plist" "$app/Info.plist"
  cp "$work/registry/swiftui/registry.json" "$app/registry.json"
  cp shadcn/validation/plan.json "$app/parity-plan.json"
  cp app/shared/src/commonMain/composeResources/font/geist_{medium,regular}.ttf "$app/"
  xcrun --sdk iphonesimulator swiftc -sdk "$sdk" -parse-as-library -swift-version 6 \
    -target "$(uname -m)-apple-ios14.0-simulator" "$@" \
    "$swiftui"/validation/{AuditFixtures,IOSAuditApp}.swift -o "$app/ComposeFoundationAudit"
}

current_app="$work/current/ComposeFoundationAudit.app"
build "$current_app" "${current_sources[@]}"

device=''
cleanup() {
  if [[ -n "$device" ]]; then
    xcrun simctl shutdown "$device" || true
    xcrun simctl delete "$device" || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT

python3 shadcn/registry/build.py --output "$work/registry"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
current_sources=("$swiftui"/Sources/ComposeFoundationSwiftUI/*.swift)
build() {
  local app="$1"
  shift
  mkdir -p "$app"
  cp "$swiftui/validation/IOSAuditInfo.plist" "$app/Info.plist"
  cp "$work/registry/swiftui/registry.json" "$app/registry.json"
  cp shadcn/validation/plan.json "$app/parity-plan.json"
  cp app/shared/src/commonMain/composeResources/font/geist_{medium,regular}.ttf "$app/"
  xcrun --sdk iphonesimulator swiftc -sdk "$sdk" -parse-as-library -swift-version 6 \
    -target "$(uname -m)-apple-ios14.0-simulator" "$@" \
    "$swiftui"/validation/{AuditFixtures,IOSAuditApp}.swift -o "$app/ComposeFoundationAudit"
}

current_app="$work/current/ComposeFoundationAudit.app"
reference_app="$work/reference/ComposeFoundationAudit.app"
build "$current_app" "${current_sources[@]}"
build "$reference_app" "${reference_sources[@]}"

device="$(xcrun simctl create 'Sheet capture A-B' com.apple.CoreSimulator.SimDeviceType.iPad-mini-A17-Pro com.apple.CoreSimulator.SimRuntime.iOS-26-2)"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcrun simctl status_bar "$device" override --time '9:41' --dataNetwork wifi \
  --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4 \
  --batteryState discharging --batteryLevel 100
xcrun simctl spawn "$device" defaults write com.apple.Accessibility ReduceMotionEnabled -bool YES

capture() {
  local name="$1" mode="$2" attempt container mobile launch pid image state
  shift 2
  local destination="$output/$name"
  mkdir -p "$destination"
  xcrun simctl terminate "$device" "$bundle" >/dev/null 2>&1 || true
  xcrun simctl install "$device" "$current_app"
  container="$(xcrun simctl get_app_container "$device" "$bundle" data)"
  mobile="$container/Documents/ParityAudit"
  rm -rf "$mobile"
  launch="$(SIMCTL_CHILD_SHEET_LAYOUT_PROBE="$mode" xcrun simctl launch \
    --stdout="$destination/app-stdout.log" --stderr="$destination/app-stderr.log" \
    "$device" "$bundle" -AppleLanguages '(en)' -AppleLocale en_US "$@")"
  printf '%s\n' "$launch" > "$destination/launch.txt"
  pid="${launch##*: }"
  for ((attempt=0; attempt<35; attempt++)); do
    [[ ! -s "$mobile/result.txt" ]] || break
    if ((attempt >= 2)) && [[ "$pid" =~ ^[0-9]+$ ]] && ! kill -0 "$pid" 2>/dev/null; then
      break
    fi
    if ((attempt == 6)) && [[ "$pid" =~ ^[0-9]+$ ]]; then
      sample "$pid" 1 -file "$destination/initial-sample.txt" > "$destination/initial-sample.log" 2>&1 || true
    fi
    sleep 1
  done
  for image in "$mobile"/*; do
    [[ ! -f "$image" ]] || cp "$image" "$destination/"
  done
  if [[ -f "$mobile/result.txt" ]]; then
    state="$(cat "$mobile/result.txt")"
  else
    state="TIMEOUT"
    if [[ "$pid" =~ ^[0-9]+$ ]] && ! kill -0 "$pid" 2>/dev/null; then
      state="PROCESS EXITED"
    fi
    if [[ "$pid" =~ ^[0-9]+$ ]]; then
      ps -p "$pid" -o pid,state,etime,command > "$destination/process.txt" || true
      sample "$pid" 3 -file "$destination/process-sample.txt" > "$destination/sample.log" 2>&1 || true
    fi
    xcrun simctl spawn "$device" log show --last 2m --style compact \
      --predicate 'process == "ComposeFoundationAudit"' > "$destination/simulator.log" 2>&1 || true
  fi
  printf '%s: %s\n' "$name" "$state" | tee -a "$output/results.txt"
  if [[ -f "$destination/progress.txt" ]]; then
    printf 'Last stage: %s\n' "$(cat "$destination/progress.txt")" | tee -a "$output/results.txt"
  fi
  if [[ "$state" != PASS* ]] || [[ ! -s "$destination/sheet-default-initial-light.png" ]]; then
    failures=$((failures + 1))
  fi
}

failures=0
capture control-cold control --audit-component=sheet
capture no-context-cold no-context --audit-component=sheet
capture no-observer-cold no-observer --audit-component=sheet
for mode in no-context no-observer; do
  if [[ -s "$output/$mode-cold/result.txt" ]] && grep -q '^PASS ' "$output/$mode-cold/result.txt"; then
    capture "$mode-grouped" "$mode" --audit-component=calendar --audit-component=select --audit-component=sheet --audit-component=theme
  fi
done
diagnostics="$HOME/Library/Logs/DiagnosticReports"
if [[ -d "$diagnostics" ]]; then
  find "$diagnostics" -maxdepth 1 -name 'ComposeFoundationAudit*' -mmin -20 \
    -exec cp {} "$output/" \;
fi
[[ "$failures" == 0 ]]
