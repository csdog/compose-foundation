#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

output="$(mkdir -p "${1:?pass an artifact directory}" && cd "$1" && pwd)"
device="${2:?pass a booted iPhone 17 Pro UDID}"
companion="${3:?pass its running idb_companion endpoint}"
appearance="${4:-light}"
case "$appearance" in light|dark|both) ;; *) echo "Use light, dark, or both" >&2; exit 2;; esac
mode="${5:-settled}"
case "$mode" in settled|remaining) ;; *) echo "Use settled or remaining" >&2; exit 2;; esac
variant="${6:-default}"
case "$variant" in default|line) ;; *) echo "Use default or line" >&2; exit 2;; esac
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
{ git rev-parse HEAD; git rev-parse HEAD:shadcn/iosApp/Sources/ComposeFoundationSwiftUI
  xcodebuild -version; printf 'Appearance: %s\nVariant: %s\n' "$appearance" "$variant"; } >"$output/environment.txt"
probe=(python3 "$swiftui/validation/probe_nova_tabs_motion.py" --device "$device" --companion "$companion" --variant "$variant")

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

run_appearance() {
  local scheme="$1" destination="$2" failed=0
  mkdir -p "$destination" || return 1
  xcrun simctl ui "$device" appearance "$scheme" || return 1
  if [[ "$mode" == settled ]]; then
    "${probe[@]}" "$destination"
    return
  fi

  mkdir "$destination/reversal" "$destination/reduced" || return 1
  if set_motion disable disabled NO >"$destination/reversal/settings.log" 2>&1; then
    "${probe[@]}" "$destination/reversal" --case reversal || failed=1
  else
    cat "$destination/reversal/settings.log"
    failed=1
  fi
  if set_motion enable enabled YES >"$destination/reduced/settings.log" 2>&1; then
    "${probe[@]}" "$destination/reduced" --case reduced || failed=1
  else
    cat "$destination/reduced/settings.log"
    failed=1
  fi
  return "$failed"
}

if [[ "$appearance" == both ]]; then
  failed=0
  run_appearance light "$output/light" || failed=1
  run_appearance dark "$output/dark" || failed=1
  exit "$failed"
else
  run_appearance "$appearance" "$output"
fi
