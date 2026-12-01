#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

output="$(mkdir -p "${1:?pass an artifact directory}" && cd "$1" && pwd)"
device="${2:?pass a booted iPhone 17 Pro UDID}"
companion="${3:?pass its running idb_companion endpoint}"
appearance="${4:-light}"
case "$appearance" in light|dark) ;; *) echo "Use light or dark" >&2; exit 2;; esac
mode="${5:-settled}"
case "$mode" in settled|remaining) ;; *) echo "Use settled or remaining" >&2; exit 2;; esac
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
swiftui=shadcn/iosApp
app="$scratch/ComposeFoundationAudit.app"
mkdir "$app"
cp "$swiftui/validation/IOSAuditInfo.plist" "$app/Info.plist"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun --sdk iphonesimulator swiftc -sdk "$sdk" -parse-as-library -swift-version 6 \
  -target "$(uname -m)-apple-ios14.0-simulator" \
  "$swiftui"/Sources/ComposeFoundationSwiftUI/*.swift \
  "$swiftui/validation/IOSNovaTabsMotionAudit.swift" -o "$app/ComposeFoundationAudit"
xcrun simctl install "$device" "$app"
xcrun simctl ui "$device" appearance "$appearance"
{ git rev-parse HEAD; git rev-parse HEAD:shadcn/iosApp/Sources/ComposeFoundationSwiftUI
  xcodebuild -version; printf 'Appearance: %s\n' "$appearance"; } >"$output/environment.txt"
probe=(python3 "$swiftui/validation/probe_nova_tabs_motion.py" --device "$device" --companion "$companion")
if [[ "$mode" == settled ]]; then
  "${probe[@]}" "$output"
  exit
fi

set_motion() {
  local command="$1" expected="$2" boolean="$3" reading
  if idb --companion "$companion" set reduce-motion "$command" &&
     reading="$(idb --companion "$companion" get reduce-motion)" && [[ "$reading" == "$expected" ]]; then
    printf 'idb effective Reduce Motion: %s\n' "$reading"
    return
  fi
  printf 'idb setting unavailable. Reading the Simulator preference after writing it.\n'
  xcrun simctl spawn "$device" defaults write com.apple.Accessibility ReduceMotionEnabled -bool "$boolean" &&
    reading="$(xcrun simctl spawn "$device" defaults read com.apple.Accessibility ReduceMotionEnabled)" || return 1
  printf 'Simulator stored Reduce Motion preference: %s\n' "$reading"
  case "$command:$reading" in
    enable:1|enable:true|enable:YES|disable:0|disable:false|disable:NO) return 0 ;;
    *) return 1 ;;
  esac
}

mkdir "$output/reversal" "$output/reduced"
failed=0
if set_motion disable disabled NO >"$output/reversal/settings.log" 2>&1; then
  status=0
  "${probe[@]}" "$output/reversal" --case reversal || status=$?
  if [[ "$status" == 75 ]]; then
    mkdir "$output/reversal-retry"
    status=0
    "${probe[@]}" "$output/reversal-retry" --case reversal || status=$?
  fi
  if [[ "$status" != 0 ]]; then failed=1; fi
else
  cat "$output/reversal/settings.log"
  failed=1
fi
if set_motion enable enabled YES >"$output/reduced/settings.log" 2>&1; then
  "${probe[@]}" "$output/reduced" --case reduced || failed=1
else
  cat "$output/reduced/settings.log"
  failed=1
fi
exit "$failed"
