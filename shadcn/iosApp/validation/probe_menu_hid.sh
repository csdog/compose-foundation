#!/usr/bin/env bash
set -euo pipefail

mode=ordinary
case "${1:-}" in
    iphone) model=iPhone-17-Pro; size_class=compact ;;
    iphone-fka) model=iPhone-17-Pro; size_class=compact; mode=full-keyboard-access ;;
    iphone-controls-fka) model=iPhone-17-Pro; size_class=compact; mode=full-keyboard-access-controls ;;
    iphone-focused-fka) model=iPhone-17-Pro; size_class=compact; mode=full-keyboard-access-menus ;;
    ipad) model=iPad-mini-A17-Pro; size_class=regular ;;
    *) echo "Select iphone, iphone-fka, iphone-controls-fka, iphone-focused-fka, or ipad." >&2; exit 2 ;;
esac
output="${2:?Pass an artifact directory}"
mkdir -p "$output"

work="$(mktemp -d)"
device=''
server=''
cleanup() {
    if [[ -n "$device" ]]; then
        xcrun simctl io "$device" screenshot "$output/final.png" || true
    fi
    if [[ -n "$server" ]]; then kill "$server" || true; fi
    if [[ -n "$device" ]]; then
        xcrun simctl shutdown "$device" || true
        xcrun simctl delete "$device" || true
    fi
    rm -rf "$work"
}
trap cleanup EXIT

# Match the idb companion and client used by the Calendar simulator HID audit.
release=https://github.com/facebook/idb/releases/download/v1.7.8
curl --retry 3 -fsSL "$release/idb-companion.macos-arm64.tar.gz" -o "$work/companion.tar.gz"
printf '%s  %s\n' '44369a2df0b62e3a1764de61bd09280999c7e9b27ea8f20bff1ea3a9db0302a2' "$work/companion.tar.gz" | shasum -a 256 -c
mkdir "$work/companion"
tar -xzf "$work/companion.tar.gz" -C "$work/companion"
wheel=fb_idb-1.7.8-py3-none-any.whl
# Retry with a fresh release redirect rather than installing a cached error response.
curl --retry 3 --retry-all-errors --max-time 60 -fsSL \
    "$release/$wheel?download=${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-1}" -o "$work/$wheel"
printf '%s  %s\n' 'ed8557a4c54ffee53006c1fe63f070cda567949312ab24be56faf987c5a3d04b' "$work/$wheel" | shasum -a 256 -c
python3 -m venv "$work/venv"
"$work/venv/bin/pip" install "$work/$wheel"
mode_args=(--size-class "$size_class")
if [[ "$mode" != ordinary ]]; then
    "$work/venv/bin/pip" install Pillow==11.3.0
    mode_args+=(--full-keyboard-access)
fi
if [[ "$mode" == full-keyboard-access-controls ]]; then
    mode_args+=(--native-fka-controls)
elif [[ "$mode" == full-keyboard-access-menus ]]; then
    mode_args+=(--focused-fka-menus)
fi

swiftui=shadcn/iosApp
app="$work/ComposeFoundationAudit.app"
bundle=com.toutiaoyan.compose.foundation.audit
runtime=com.apple.CoreSimulator.SimRuntime.iOS-26-2
device="$(xcrun simctl create 'SwiftUI menu USB HID audit' "com.apple.CoreSimulator.SimDeviceType.$model" "$runtime")"
xcrun simctl boot "$device"
mkdir "$app"
cp "$swiftui/validation/IOSAuditInfo.plist" "$app/Info.plist"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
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
    printf 'Simulator %s, runtime %s, input mode %s\n' "$model" "$runtime" "$mode"
    "$work/venv/bin/python" "$swiftui/validation/verify_menu_keyboard.py" \
        --idb "$work/venv/bin/idb" --companion "127.0.0.1:$port" --bundle "$bundle" --device "$device" \
        "${mode_args[@]}"
} 2>&1 | tee "$output/verification.log"
