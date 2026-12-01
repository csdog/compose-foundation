#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

output="$(mkdir -p "${1:?pass the artifact directory}" && cd "$1" && pwd)"
scratch="$(mktemp -d)"
device=
recording=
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
    if [[ -s "$documents/toast-motion-native-ms" ]]; then
        cp "$documents/toast-motion-native-ms" "$destination/native-marker-ms.txt" || exit 1
    fi
    stop_recording || exit 1
    grep -Fxq complete "$documents/toast-motion-result" || { cat "$documents/toast-motion-result" >&2; exit 1; }
    python3 "$swiftui/validation/report_toast_motion.py" "$destination" "$scenario"
)

failed=0
for scenario in single queue queue-top; do
    record_cycle "$scenario" || failed=1
done
xcrun simctl spawn "$device" defaults write com.apple.Accessibility ReduceMotionEnabled -bool YES
xcrun simctl shutdown "$device"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
record_cycle reduced || failed=1
exit "$failed"
