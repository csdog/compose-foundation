#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

output="$(mkdir -p "${1:?pass the artifact directory}" && cd "$1" && pwd)"
mode="${2:-all}"
case "$mode" in all|remaining|center|stack-middle|exit-fade|exit-edges|review) ;; *) echo 'Use all, remaining, center, stack-middle, exit-fade, exit-edges, or review' >&2; exit 2;; esac
scratch="$(mktemp -d)"
device=
recording=
companion_pid=
recorder_failure=75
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
    -target "$(uname -m)-apple-ios14.0-simulator" -D TOAST_STACK_MOTION_AUDIT \
    "$swiftui"/Sources/ComposeFoundationSwiftUI/*.swift \
    "$swiftui/validation/IOSToastMotionAudit.swift" -o "$app/ComposeFoundationAudit"
device="$(xcrun simctl create 'Nova Toast Motion' com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro \
    com.apple.CoreSimulator.SimRuntime.iOS-26-2)"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
{ git rev-parse HEAD; xcodebuild -version; xcrun simctl list devices booted; } >"$output/environment.txt"

wait_for_marker() {
    local marker="$1" attempts="$2" attempt
    for ((attempt = 0; attempt < attempts; attempt++)); do
        [[ ! -s "$marker" ]] || return 0
        sleep 0.25
    done
    [[ -s "$marker" ]]
}

record_cycle() (
    local scenario="$1" destination="$2" capture_id="${2##*/}"
    local documents prefix attempt
    mkdir "$destination" || exit 1
    xcrun simctl launch --terminate-running-process \
        "--stdout=$destination/app-stdout.log" "--stderr=$destination/app-stderr.log" \
        "$device" "$bundle" "--$scenario" "--capture-id=$capture_id" >"$destination/launch.log" 2>&1 ||
        { cat "$destination/launch.log" >&2; exit 1; }
    documents="$(xcrun simctl get_app_container "$device" "$bundle" data)" || exit 1
    prefix="$documents/Documents/toast-$capture_id"
    printf '%s\n' "$prefix" >"$destination/marker-path.txt"

    collect_evidence() {
        local marker
        if ! stop_recording; then
            touch "$destination/restart-recorder"
        fi
        for marker in ready started; do
            if [[ -f "$prefix-$marker" ]]; then
                cp "$prefix-$marker" "$destination/fixture-$marker.txt" || true
            fi
        done
    }
    trap collect_evidence EXIT

    if ! wait_for_marker "$prefix-ready" 120; then
        echo "Toast fixture did not announce readiness for $capture_id" >&2
        exit 1
    fi

    xcrun simctl io "$device" recordVideo --codec=h264 "$destination/recording.mov" >"$destination/recording.log" 2>&1 &
    recording=$!
    for attempt in {1..30}; do
        if grep -q 'Recording started' "$destination/recording.log" || ! kill -0 "$recording" 2>/dev/null; then break; fi
        sleep 0.25
    done
    if ! grep -q 'Recording started' "$destination/recording.log"; then
        cat "$destination/recording.log" >&2
        touch "$destination/restart-recorder"
        exit "$recorder_failure"
    fi
    sleep 1
    touch "$prefix-start" || exit 1
    if ! wait_for_marker "$prefix-result" 60; then
        if [[ -s "$prefix-started" ]]; then
            echo "Toast fixture accepted the trigger but did not finish $capture_id" >&2
        else
            echo "Toast fixture did not acknowledge the trigger for $capture_id" >&2
        fi
        exit 1
    fi
    cp "$prefix-result" "$destination/fixture-result.txt" || exit 1
    if [[ -s "$prefix-motion-setting" ]]; then
        cp "$prefix-motion-setting" "$destination/motion-setting.json" || exit 1
    fi
    if [[ -s "$prefix-native-ms" ]]; then
        cp "$prefix-native-ms" "$destination/native-marker-ms.txt" || exit 1
    fi
    grep -Fxq complete "$destination/fixture-result.txt" || { cat "$destination/fixture-result.txt" >&2; exit 1; }
    if ! stop_recording; then
        touch "$destination/restart-recorder"
        exit "$recorder_failure"
    fi
    python3 "$swiftui/validation/report_toast_motion.py" "$destination" "$scenario"
)

restart_recorder() {
    local destination="$1"
    if [[ -n "$companion_pid" ]]; then
        kill "$companion_pid" 2>/dev/null || true
        companion_pid=
    fi
    echo "Restarting the same simulator after a host recorder failure"
    python3 - "$device" >"$destination/recorder-recovery.log" 2>&1 <<'RECOVERY'
import subprocess
import sys

device = sys.argv[1]
for command, timeout in [(["shutdown", device], 30), (["boot", device], 30), (["bootstatus", device, "-b"], 150)]:
    subprocess.run(["xcrun", "simctl", *command], check=True, timeout=timeout)
RECOVERY
}

enable_reduce_motion() {
    # The same idb release drives the live setting in the Tabs motion audit.
    local release=https://github.com/facebook/idb/releases/download/v1.7.8
    local archive=idb-companion.macos-arm64.tar.gz wheel=fb_idb-1.7.8-py3-none-any.whl
    local port=10882 attempt item
    if [[ ! -x "$scratch/venv/bin/idb" ]]; then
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
    fi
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

run_scenario() {
    local scenario="$1" destination="$output/$1" status=0 reduced=false
    if [[ "$scenario" == reduced || "$scenario" == stack-reduced-middle ]]; then reduced=true; fi
    record_cycle "$scenario" "$destination" || status=$?
    if [[ ! -f "$destination/restart-recorder" ]]; then
        return "$status"
    fi

    restart_recorder "$destination" || return 1
    # A fixture/comparator failure remains a failure even if its recorder also got stuck.
    if (( status != recorder_failure )); then
        return "$status"
    fi

    if "$reduced"; then
        enable_reduce_motion >>"$output/reduce-motion-setting.log" 2>&1 || return 1
    fi
    destination="$destination-retry"
    status=0
    record_cycle "$scenario" "$destination" || status=$?
    if ! "$reduced" && [[ -f "$destination/restart-recorder" ]]; then
        restart_recorder "$destination" || return 1
    fi
    return "$status"
}

failed=0
if [[ "$mode" == exit-edges ]]; then
    run_scenario stack-top-single || failed=1
    run_scenario stack-top-middle || failed=1
    if enable_reduce_motion >"$output/reduce-motion-setting.log" 2>&1; then
        run_scenario stack-reduced-middle || failed=1
    else
        cat "$output/reduce-motion-setting.log"
        failed=1
    fi
    exit "$failed"
fi
if [[ "$mode" == exit-fade ]]; then
    run_scenario stack-fade-single || failed=1
    run_scenario stack-fade-middle || failed=1
    exit "$failed"
fi
if [[ "$mode" == review ]]; then
    failed=0
    run_scenario queue-center || failed=1
    run_scenario stack-middle || failed=1
    exit "$failed"
fi

if [[ "$mode" == center ]]; then
    run_scenario queue-center
    exit
fi
if [[ "$mode" == stack-middle ]]; then
    run_scenario stack-middle
    exit
fi
if [[ "$mode" == all ]]; then
    for scenario in single queue queue-center; do
        run_scenario "$scenario" || failed=1
    done
fi
run_scenario queue-top || failed=1
if enable_reduce_motion >"$output/reduce-motion-setting.log" 2>&1; then
    run_scenario reduced || failed=1
else
    cat "$output/reduce-motion-setting.log"
    failed=1
fi
exit "$failed"
