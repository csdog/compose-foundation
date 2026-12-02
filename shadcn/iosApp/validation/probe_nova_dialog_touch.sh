#!/usr/bin/env bash
set -euo pipefail

output=${1:?Pass a directory for the native iOS touch evidence}
mkdir -p "$output"
output=$(cd "$output" && pwd)
swiftui=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
device=''
server=''

cleanup() {
    if [[ -n "$device" ]]; then
        xcrun simctl io "$device" screenshot "$output/final.png" || true
    fi
    if [[ -n "$server" ]]; then kill "$server" || true; fi
    if [[ -n "$device" ]]; then xcrun simctl delete "$device" || true; fi
    rm -rf "$work"
}
trap cleanup EXIT

# Use the same idb release and device configuration as the simulator keyboard audit.
release=https://github.com/facebook/idb/releases/download/v1.7.8
curl --retry 3 -fsSL "$release/idb-companion.macos-arm64.tar.gz" -o "$work/companion.tar.gz"
printf '%s  %s\n' '44369a2df0b62e3a1764de61bd09280999c7e9b27ea8f20bff1ea3a9db0302a2' "$work/companion.tar.gz" | shasum -a 256 -c
mkdir "$work/companion"
tar -xzf "$work/companion.tar.gz" -C "$work/companion"
python3 -m venv "$work/venv"
"$work/venv/bin/pip" install "$release/fb_idb-1.7.8-py3-none-any.whl"

app="$work/ComposeFoundationAudit.app"
bundle=com.toutiaoyan.compose.foundation.audit
runtime=com.apple.CoreSimulator.SimRuntime.iOS-26-2
device=$(xcrun simctl create 'Nova Dialog touch audit' com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro "$runtime")
xcrun simctl boot "$device"
mkdir "$app"
cp "$swiftui/validation/IOSAuditInfo.plist" "$app/Info.plist"
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
xcrun --sdk iphonesimulator swiftc -sdk "$sdk" -parse-as-library -swift-version 6 \
    -target "$(uname -m)-apple-ios14.0-simulator" \
    "$swiftui"/Sources/ComposeFoundationSwiftUI/*.swift \
    "$swiftui"/validation/{AuditFixtures,IOSAuditApp}.swift -o "$app/ComposeFoundationAudit"
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"

port=10882
"$work/companion/idb_companion" --udid "$device" --grpc-port "$port" > "$output/companion.log" 2>&1 &
server=$!
for _ in {1..30}; do
    if nc -z 127.0.0.1 "$port"; then break; fi
    kill -0 "$server"
    sleep 1
done
nc -z 127.0.0.1 "$port"

{
    git -C "$swiftui" rev-parse HEAD
    xcodebuild -version
    xcrun simctl list devices booted
    "$work/venv/bin/python" "$swiftui/validation/verify_overlay_focus.py" \
        --idb "$work/venv/bin/idb" --companion "127.0.0.1:$port" --bundle "$bundle" --device "$device" \
        --nova-dialog-touch "$output"
} 2>&1 | tee "$output/verification.log"
