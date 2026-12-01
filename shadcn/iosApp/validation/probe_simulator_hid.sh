#!/usr/bin/env bash
# Build one native iOS simulator audit and run a Python verifier through idb.
set -euo pipefail
cd "$(dirname "$0")/../../.."

output="$(mkdir -p "${1:?pass the artifact directory}" && cd "$1" && pwd)"
verifier="${2:?pass the Python verifier path}"
shift 2
if (( $# == 0 )); then
    echo 'Pass at least one Swift audit fixture source.' >&2
    exit 2
fi

work="$(mktemp -d)"
device=
companion_pid=
cleanup() {
    if [[ -n "$companion_pid" ]]; then
        kill "$companion_pid" 2>/dev/null || true
        wait "$companion_pid" || true
    fi
    if [[ -n "$device" ]]; then
        xcrun simctl shutdown "$device" || true
        xcrun simctl delete "$device" || true
    fi
    rm -rf "$work"
}
trap cleanup EXIT

release=https://github.com/facebook/idb/releases/download/v1.7.8
companion=idb-companion.macos-arm64.tar.gz
wheel=fb_idb-1.7.8-py3-none-any.whl
for archive in "$companion" "$wheel"; do
    curl --retry 3 --retry-all-errors --max-time 60 -fsSL \
        "$release/$archive?download=${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-1}" -o "$work/$archive"
done
(
    cd "$work"
    printf '%s  %s\n' \
        44369a2df0b62e3a1764de61bd09280999c7e9b27ea8f20bff1ea3a9db0302a2 "$companion" \
        ed8557a4c54ffee53006c1fe63f070cda567949312ab24be56faf987c5a3d04b "$wheel" | shasum -a 256 -c
)
mkdir "$work/companion"
tar -xzf "$work/$companion" -C "$work/companion"
python3 -m venv "$work/venv"
"$work/venv/bin/pip" install "$work/$wheel"

swiftui=shadcn/iosApp
app="$work/ComposeFoundationAudit.app"
mkdir "$app"
cp "$swiftui/validation/IOSAuditInfo.plist" "$app/Info.plist"
runtime=com.apple.CoreSimulator.SimRuntime.iOS-26-2
device="$(xcrun simctl create 'SwiftUI HID audit' com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro "$runtime")"
xcrun simctl boot "$device"
{
    git rev-parse HEAD
    xcodebuild -version
    printf 'Simulator runtime %s and device %s\n' "$runtime" "$device"
} > "$output/environment.txt"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun --sdk iphonesimulator swiftc -sdk "$sdk" -parse-as-library -swift-version 6 \
    -target "$(uname -m)-apple-ios14.0-simulator" \
    "$swiftui"/Sources/ComposeFoundationSwiftUI/*.swift "$@" -o "$app/ComposeFoundationAudit"
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"

port=10882
"$work/companion/idb_companion" --udid "$device" --grpc-port "$port" >"$output/companion.log" 2>&1 &
companion_pid=$!
for attempt in {1..30}; do
    if nc -z 127.0.0.1 "$port"; then break; fi
    kill -0 "$companion_pid"
    sleep 1
done
nc -z 127.0.0.1 "$port"

"$work/venv/bin/python" "$verifier" --companion "127.0.0.1:$port" --device "$device" --output "$output" \
    2>&1 | tee "$output/verification.log"
