#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

output="$(mkdir -p "${1:?pass an artifact directory}" && cd "$1" && pwd)"
device="${2:?pass a booted iPhone 17 Pro UDID}"
companion="${3:?pass its running idb_companion endpoint}"
appearance="${4:-light}"
case "$appearance" in light|dark) ;; *) echo "Use light or dark" >&2; exit 2;; esac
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
{ git rev-parse HEAD; xcodebuild -version; printf 'Appearance: %s\n' "$appearance"; } >"$output/environment.txt"
python3 "$swiftui/validation/probe_nova_tabs_motion.py" "$output" --device "$device" --companion "$companion"
