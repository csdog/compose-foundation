#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

output="$(mkdir -p "${1:?pass the artifact directory}" && cd "$1" && pwd)"
mode="${2:-all}"
case "$mode" in all|remaining) ;; *) echo 'Use all or remaining' >&2; exit 2;; esac
scratch="$(mktemp -d)"
device=
recording=
companion_pid=
stop_recording() {
    if [[ -n "$recording" ]]; then
        kill -INT "$recording" 2>/dev/null || true
        for _ in {1..60}; do
            if ! kill -0 "$recording" 2>/dev/null; then break; fi
            sleep 0.25
        done
        if kill -0 "$recording" 2>/dev/null; then
            echo 'Simulator recording did not finish within 15 seconds' >&2
            kill -KILL "$recording" 2>/dev/null || true
            wait "$recording" 2>/dev/null || true
            recording=
            return 1
        fi
        wait "$recording" || true
        recording=
    fi
}
cleanup() {
    stop_recording || true
    if [[ -n "$companion_pid" ]]; then kill "$companion_pid" 2>/dev/null || true; fi
    if [[ -n "$device" ]]; then xcrun simctl delete "$device" || true; fi
    rm -rf "$scratch"
}
trap cleanup EXIT

swiftui=shadcn/iosApp
bundle=com.toutiaoyan.compose.foundation.audit
app="$scratch/ComposeFoundationAudit.app"
mkdir "$app"
cp "$swiftui/validation/IOSAuditInfo.plist" "$app/Info.plist"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun --sdk iphonesimulator swiftc -sdk "$sdk" -parse-as-library -swift-version 6 \
    -target "$(uname -m)-apple-ios14.0-simulator" \
    "$swiftui"/Sources/ComposeFoundationSwiftUI/*.swift \
    "$swiftui/validation/IOSToastMotionAudit.swift" -o "$app/ComposeFoundationAudit"
device="$(xcrun simctl create 'Nova Toast Motion' com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro \
    com.apple.CoreSimulator.SimRuntime.iOS-26-2)"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
documents="$(xcrun simctl get_app_container "$device" "$bundle" data)/Documents"
mkdir -p "$documents"
{ git rev-parse HEAD; xcodebuild -version; xcrun simctl list devices booted; } >"$output/environment.txt"

record_cycle() (
    local scenario="$1" destination="$output/$1" attempt
    trap stop_recording EXIT
    mkdir "$destination" || exit 1
    rm -f "$documents"/{start-toast-motion,toast-motion-result,toast-motion-native-ms} || exit 1
    xcrun simctl launch --terminate-running-process "$device" "$bundle" "--$scenario" || exit 1
    xcrun simctl io "$device" recordVideo --codec=h264 "$destination/recording.mov" >"$destination/recording.log" 2>&1 &
    recording=$!
    for attempt in {1..30}; do
        if grep -q 'Recording started' "$destination/recording.log"; then break; fi
        kill -0 "$recording" || exit 1
        sleep 0.25
    done
    grep -q 'Recording started' "$destination/recording.log" || exit 1
    # Keep frames before the trigger, including if app start waits for its first scene update.
    sleep 1
    touch "$documents/start-toast-motion" || exit 1
    for attempt in {1..60}; do
        if [[ -s "$documents/toast-motion-result" ]]; then break; fi
        sleep 0.25
    done
    [[ -s "$documents/toast-motion-result" ]] || exit 1
    cp "$documents/toast-motion-result" "$destination/fixture-result.txt" || exit 1
    if [[ -s "$documents/toast-motion-native-ms" ]]; then
        cp "$documents/toast-motion-native-ms" "$destination/native-marker-ms.txt" || exit 1
    fi
    grep -Fxq complete "$destination/fixture-result.txt" || { cat "$destination/fixture-result.txt" >&2; exit 1; }
    stop_recording || exit 1
    python3 "$swiftui/validation/report_toast_motion.py" "$destination" "$scenario"
)

enable_reduce_motion() {
    # The same idb release drives the live setting in the Tabs motion audit.
    local release=https://github.com/facebook/idb/releases/download/v1.7.8
    local archive=idb-companion.macos-arm64.tar.gz wheel=fb_idb-1.7.8-py3-none-any.whl
    local port=10882 attempt item
    for item in "$archive" "$wheel"; do
        curl --retry 3 --retry-all-errors --max-time 60 -fsSL \
            "$release/$item?download=${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-1}" -o "$scratch/$item" || return 1
    done
    (
        cd "$scratch" || exit 1
        printf '%s  %s\n' \
            44369a2df0b62e3a1764de61bd09280999c7e9b27ea8f20bff1ea3a9db0302a2 "$archive" \
            ed8557a4c54ffee53006c1fe63f070cda567949312ab24be56faf987c5a3d04b "$wheel" | shasum -a 256 -c
    ) || return 1
    mkdir "$scratch/companion" || return 1
    tar -xzf "$scratch/$archive" -C "$scratch/companion" || return 1
    python3 -m venv "$scratch/venv" || return 1
    "$scratch/venv/bin/pip" install "$scratch/$wheel" || return 1
    "$scratch/companion/idb_companion" --udid "$device" --grpc-port "$port" >"$output/companion.log" 2>&1 &
    companion_pid=$!
    for attempt in {1..30}; do
        if nc -z 127.0.0.1 "$port"; then break; fi
        kill -0 "$companion_pid" || return 1
        sleep 1
    done
    nc -z 127.0.0.1 "$port" || return 1
    local idb=("$scratch/venv/bin/idb" --companion "127.0.0.1:$port")
    "${idb[@]}" set reduce-motion enable || return 1
    "${idb[@]}" get reduce-motion
}

failed=0
if [[ "$mode" == all ]]; then
    for scenario in single queue; do
        record_cycle "$scenario" || failed=1
    done
fi
record_cycle queue-top || failed=1
if enable_reduce_motion >"$output/reduce-motion-setting.log" 2>&1; then
    record_cycle reduced || failed=1
else
    cat "$output/reduce-motion-setting.log"
    failed=1
fi
exit "$failed"
