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
current_app="${SHEET_AUDIT_APP:?Pass the shared app path}"
bash "$swiftui/validation/build_ios_audit_app.sh" "$current_app"
cp "$work/registry/swiftui/registry.json" "$current_app/registry.json"
cp shadcn/validation/plan.json "$current_app/parity-plan.json"
cp app/shared/src/commonMain/composeResources/font/geist_{medium,regular}.ttf "$current_app/"

device="$(xcrun simctl create 'Sheet capture A-B' com.apple.CoreSimulator.SimDeviceType.iPad-mini-A17-Pro com.apple.CoreSimulator.SimRuntime.iOS-26-2)"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcrun simctl status_bar "$device" override --time '9:41' --dataNetwork wifi \
  --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4 \
  --batteryState discharging --batteryLevel 100
xcrun simctl spawn "$device" defaults write com.apple.Accessibility ReduceMotionEnabled -bool YES
xcrun simctl install "$device" "$current_app"

capture() {
  local name="$1" attempt container mobile launch pid image state simulator_diagnostics
  shift
  local destination="$output/$name"
  mkdir -p "$destination"
  xcrun simctl terminate "$device" "$bundle" >/dev/null 2>&1 || true
  container="$(xcrun simctl get_app_container "$device" "$bundle" data)"
  simulator_diagnostics="${container%%/Containers/*}/Library/Logs/CrashReporter"
  mobile="$container/Documents/ParityAudit"
  rm -rf "$mobile"
  launch="$(xcrun simctl launch \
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
      --predicate 'process == "ComposeFoundationAudit" OR eventMessage CONTAINS[c] "ComposeFoundationAudit" OR eventMessage CONTAINS[c] "com.toutiaoyan.compose.foundation.audit"' \
      > "$destination/simulator.log" 2>&1 || true
    if [[ -d "$simulator_diagnostics" ]]; then
      find "$simulator_diagnostics" -maxdepth 2 -name 'ComposeFoundationAudit*' -mmin -20 \
        -exec cp {} "$destination/" \;
    fi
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
capture sheet-cold --audit-component=sheet
if [[ "$failures" == 0 ]]; then
  capture sheet-grouped --audit-component=calendar --audit-component=select --audit-component=sheet --audit-component=theme
fi
diagnostics="$HOME/Library/Logs/DiagnosticReports"
if [[ -d "$diagnostics" ]]; then
  find "$diagnostics" -maxdepth 1 -name 'ComposeFoundationAudit*' -mmin -20 \
    -exec cp {} "$output/" \;
fi
if [[ "$failures" != 0 ]]; then
  python3 - "$output" "$current_app/ComposeFoundationAudit" <<'PYTHON' || true
import json
from pathlib import Path
import subprocess
import sys

output, executable = map(Path, sys.argv[1:])
for report in output.rglob("*.ips"):
    try:
        summary, detail = report.read_text().split("\n", 1)
        crash = json.loads(detail)
        thread = crash["threads"][crash["faultingThread"]]
        for frame in thread["frames"][:30]:
            image = crash["usedImages"][frame["imageIndex"]]
            if image.get("name") != executable.name:
                continue
            address = image["base"] + frame["imageOffset"]
            result = subprocess.check_output(
                ["xcrun", "atos", "-o", str(executable), "-l", hex(image["base"]), hex(address)],
                text=True
            ).strip()
            print(report.name, hex(address), result)
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError):
        continue
PYTHON
fi
[[ "$failures" == 0 ]]
