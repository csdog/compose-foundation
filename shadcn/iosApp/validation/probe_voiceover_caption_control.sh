#!/usr/bin/env bash
set -euo pipefail

validation=shadcn/iosApp/validation
output="${1:?Pass the output directory}"
mkdir -p "$output"
work=$(mktemp -d)
device=''
server=''
cleanup() {
  if [[ -n "$server" ]]; then kill "$server" 2>/dev/null || true; fi
  if [[ -n "$device" ]]; then xcrun simctl delete "$device" || true; fi
  rm -rf -- "$work"
}
trap cleanup EXIT

runtime=com.apple.CoreSimulator.SimRuntime.iOS-26-2
device=$(xcrun simctl create 'VoiceOver caption control' com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro "$runtime")
xcrun simctl boot "$device"

release=https://github.com/facebook/idb/releases/download/v1.7.8
archive=idb-companion.macos-arm64.tar.gz
wheel=fb_idb-1.7.8-py3-none-any.whl
curl --retry 3 --retry-all-errors -fsSL "$release/$archive" -o "$work/$archive"
curl --retry 3 --retry-all-errors -fsSL \
  "$release/$wheel?download=${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-1}" -o "$work/$wheel"
printf '%s  %s\n' '44369a2df0b62e3a1764de61bd09280999c7e9b27ea8f20bff1ea3a9db0302a2' "$work/$archive" \
  'ed8557a4c54ffee53006c1fe63f070cda567949312ab24be56faf987c5a3d04b' "$work/$wheel" | shasum -a 256 -c
tar -xzf "$work/$archive" -C "$work"
python3 -m venv "$work/venv"
"$work/venv/bin/pip" install "$work/$wheel"
export PATH="$work/venv/bin:$PATH"

app="$work/ComposeFoundationAudit.app"
bundle=com.toutiaoyan.compose.foundation.audit
mkdir "$app"
cp "$validation/IOSAuditInfo.plist" "$app/Info.plist"
xcrun --sdk iphonesimulator swiftc -swift-version 6 -parse-as-library \
  -target "$(uname -m)-apple-ios14.0-simulator" \
  "$validation/IOSVoiceOverCaptionControl.swift" -o "$app/ComposeFoundationAudit"
xcrun swiftc -swift-version 6 "$validation/ReadVoiceOverCaption.swift" -o "$work/read-caption"
xcrun simctl bootstatus "$device" -b
xcrun simctl ui "$device" appearance light
xcrun simctl install "$device" "$app"
{ git rev-parse HEAD; xcodebuild -version; xcrun simctl list devices booted; } > "$output/environment.txt"

port=10882
companion="127.0.0.1:$port"
"$work/idb_companion" --udid "$device" --grpc-port "$port" > "$output/companion.log" 2>&1 &
server=$!
for _ in {1..30}; do
  if nc -z 127.0.0.1 "$port"; then break; fi
  kill -0 "$server"
  sleep 1
done
nc -z 127.0.0.1 "$port"

python3 "$validation/enable_voiceover_captions.py" --device "$device" --companion "$companion" --output "$output/settings"
xcrun simctl launch "$device" "$bundle" -AppleLanguages '(en)' -AppleLocale en_US
documents="$(xcrun simctl get_app_container "$device" "$bundle" data)/Documents"
for _ in {1..20}; do
  if [[ -f "$documents/voiceover-status.txt" ]]; then break; fi
  sleep 0.25
done
cp "$documents/voiceover-status.txt" "$output/"
grep -qx enabled "$output/voiceover-status.txt"

observe() {
  local name=$1 step=$2
  bash "$validation/capture_voiceover_navigation.sh" "$device" "$companion" "$output/$name" "$step"
  "$work/read-caption" "$output/$name/01-$step.png" | tee "$output/$name/caption.txt"
}

observe initial snapshot
caption="$output/initial/caption.txt"
for index in {1..6}; do
  if grep -iq 'amber' "$caption"; then break; fi
  observe "seek-amber-$index" next
  caption="$output/seek-amber-$index/caption.txt"
done
grep -iq 'amber' "$caption"
observe advance next
grep -iq 'cobalt' "$output/advance/caption.txt"
observe back previous
grep -iq 'amber' "$output/back/caption.txt"
observe activate activate
cp "$documents/voiceover-activations.txt" "$output/"
test "$(cat "$output/voiceover-activations.txt")" = amber
echo 'PASS: VoiceOver system captions changed with navigation and activated one native SwiftUI button'
