#!/usr/bin/env bash
set -euo pipefail

output="$1"
update="$2"
shift 2
passes=(actual)
if [[ "$update" == true ]]; then
  passes+=(repeat)
fi

work="$(mktemp -d)"
device=
cleanup() {
  if [[ -n "$device" ]]; then xcrun simctl delete "$device" || true; fi
  rm -rf "$work"
}
trap cleanup EXIT

xcodebuild -project app/iosApp/iosApp.xcodeproj -scheme iosApp -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath "$work/derived" CODE_SIGNING_ALLOWED=NO build
app="$work/derived/Build/Products/Debug-iphonesimulator/ShadcnComposeCatalog.app"
bundle="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")"
device="$(xcrun simctl create 'Compose component screenshots' com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro \
  com.apple.CoreSimulator.SimRuntime.iOS-26-2)"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
documents="$(xcrun simctl get_app_container "$device" "$bundle" data)/Documents"

for pass in "${passes[@]}"; do
  for component in "$@"; do
    destination="$output/$pass/$component/initial"
    mkdir -p "$destination"
    for theme in light dark; do
      rm -f "$documents/component-result" "$documents/component.png"
      xcrun simctl launch --terminate-running-process "$device" "$bundle" --component-screenshot "$component" "$theme"
      for ((attempt = 0; attempt < 60; attempt++)); do
        [[ ! -f "$documents/component-result" ]] || break
        sleep 1
      done
      if [[ ! -f "$documents/component-result" ]]; then
        echo "Timed out waiting for $component ($theme)" >&2
        exit 1
      fi
      if [[ "$(cat "$documents/component-result")" != PASS ]]; then
        cat "$documents/component-result" >&2
        exit 1
      fi
      cp "$documents/component.png" "$destination/$theme.png"
    done
  done
done
