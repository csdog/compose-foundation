#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
    iphone) model=iPhone-17-Pro; size_class=compact ;;
    ipad) model=iPad-mini-A17-Pro; size_class=regular ;;
    *) echo "Select iphone or ipad." >&2; exit 2 ;;
esac
output="${2:?Pass an artifact directory}"
mode="${3:-ordinary}"
driver_flags=()
build_flags=()
case "$mode" in
    ordinary) ;;
    stock-focus-control) driver_flags+=(--stock-focus-control) ;;
    full-keyboard-access)
        if [[ "$size_class" != compact ]]; then echo "Select iphone for Full Keyboard Access." >&2; exit 2; fi
        driver_flags+=(--full-keyboard-access)
        ;;
    *) echo "Select ordinary, stock-focus-control, or full-keyboard-access." >&2; exit 2 ;;
esac
adaptive_navigation="${CAPTURE_COMPACT_NAVIGATION_ADAPTIVE:-0}"
resize_navigation="${CAPTURE_COMPACT_NAVIGATION_RESIZE:-0}"
if [[ "$resize_navigation" == 1 ]]; then
    adaptive_navigation=1
fi
stock_overflow="${CAPTURE_COMPACT_NAVIGATION_STOCK_OVERFLOW:-0}"
ordinary_empty_trace=0
if [[ "$mode" == ordinary && "$size_class" == compact && "$adaptive_navigation" == 1 &&
      "$resize_navigation" == 0 && "$stock_overflow" == 0 && "${CAPTURE_MENU_EMPTY_PANELS_ONLY:-0}" == 1 ]]; then
    ordinary_empty_trace=1
fi
if [[ "$stock_overflow" == 1 && ( ( "$adaptive_navigation" == 1 && "$resize_navigation" != 1 ) ||
      "${CAPTURE_COMPACT_NAVIGATION_FIT:-0}" == 1 || "${CAPTURE_COMPACT_NAVIGATION_SCROLL_POLICY:-0}" == 1 ||
      "${CAPTURE_COMPACT_MENU_INGRESS:-0}" == 1 ) ]]; then
    echo 'The stock overflow control can be combined only with the compact Navigation resize audit.' >&2
    exit 2
fi
if [[ "$adaptive_navigation" == 1 && "${CAPTURE_COMPACT_NAVIGATION_SCROLL_POLICY:-0}" == 1 ]]; then
    echo 'Select one compact Navigation Menu diagnostic.' >&2
    exit 2
fi
if [[ "${CAPTURE_COMPACT_MENU_INGRESS:-0}" == 1 || "${CAPTURE_COMPACT_NAVIGATION_FIT:-0}" == 1 ||
      "${CAPTURE_COMPACT_NAVIGATION_SCROLL_POLICY:-0}" == 1 || "$adaptive_navigation" == 1 || "$stock_overflow" == 1 ]] &&
    [[ "$mode" != full-keyboard-access && "$ordinary_empty_trace" != 1 ]]; then
    echo 'Select full-keyboard-access for compact Menu ingress.' >&2
    exit 2
fi
if [[ "$stock_overflow" == 1 && "$resize_navigation" != 1 ]]; then
    build_flags+=(-D MENU_COMPACT_TRACE)
    driver_flags+=(--compact-routing-trace --compact-stock-overflow)
elif [[ "$mode" == full-keyboard-access || "$ordinary_empty_trace" == 1 ]] &&
    [[ "${CAPTURE_COMPACT_MENU_INGRESS:-0}" == 1 || "${CAPTURE_COMPACT_NAVIGATION_FIT:-0}" == 1 ||
       "${CAPTURE_COMPACT_NAVIGATION_SCROLL_POLICY:-0}" == 1 || "$adaptive_navigation" == 1 ]]; then
    build_flags+=(-D MENU_COMPACT_TRACE)
    driver_flags+=(--compact-routing-trace --compact-ingress)
    if [[ "${CAPTURE_COMPACT_NAVIGATION_FIT:-0}" == 1 || "${CAPTURE_COMPACT_NAVIGATION_SCROLL_POLICY:-0}" == 1 ||
          "$adaptive_navigation" == 1 ]]; then
        driver_flags+=(--compact-navigation-fit)
    fi
    if [[ "${CAPTURE_COMPACT_NAVIGATION_SCROLL_POLICY:-0}" == 1 ]]; then
        driver_flags+=(--compact-navigation-scroll-policy)
    fi
    if [[ "$adaptive_navigation" == 1 ]]; then
        driver_flags+=(--compact-navigation-adaptive)
    fi
    if [[ "$resize_navigation" == 1 ]]; then
        driver_flags+=(--compact-navigation-resize)
    fi
    if [[ "$stock_overflow" == 1 ]]; then
        driver_flags+=(--compact-stock-overflow)
    fi
elif [[ "$mode" == full-keyboard-access && "${CAPTURE_COMPACT_MENU_ROUTING:-0}" == 1 ]]; then
    build_flags+=(-D MENU_COMPACT_TRACE)
    driver_flags+=(--compact-routing-trace)
    if [[ "${CAPTURE_COMPACT_NAVIGATION_COMPARISON:-0}" == 1 ]]; then
        driver_flags+=(--compact-navigation-comparison)
    fi
    if [[ "${CAPTURE_COMPACT_STOCK_MENUBAR:-0}" == 1 ]]; then
        driver_flags+=(--compact-stock-menubar)
    fi
fi
if [[ "${CAPTURE_MENU_EMPTY_PANELS_ONLY:-0}" == 1 ]]; then
    driver_flags+=(--empty-panels)
fi
if [[ "${CAPTURE_MENU_EMPTY_PANELS_TOUCH_ENTRY:-0}" == 1 ]]; then
    driver_flags+=(--empty-panels-touch-entry)
fi
if [[ "${CAPTURE_MENU_EMPTY_NAVIGATION_OVERFLOW:-0}" == 1 ]]; then
    driver_flags+=(--empty-navigation-overflow)
fi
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
python3 -m venv "$work/venv"
wheel=fb_idb-1.7.8-py3-none-any.whl
curl --retry 3 --retry-all-errors --max-time 60 -fsSL \
    "$release/$wheel?download=${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-1}" -o "$work/$wheel"
printf '%s  %s\n' 'ed8557a4c54ffee53006c1fe63f070cda567949312ab24be56faf987c5a3d04b' "$work/$wheel" | shasum -a 256 -c
"$work/venv/bin/pip" install "$work/$wheel"
if [[ "$mode" == full-keyboard-access ]]; then
    "$work/venv/bin/pip" install Pillow==11.3.0
fi

swiftui=shadcn/iosApp
app="$work/ComposeFoundationAudit.app"
bundle=com.toutiaoyan.compose.foundation.audit
runtime=com.apple.CoreSimulator.SimRuntime.iOS-26-2
device="$(xcrun simctl create 'SwiftUI menu USB HID audit' "com.apple.CoreSimulator.SimDeviceType.$model" "$runtime")"
xcrun simctl boot "$device"
bash "$swiftui/validation/build_ios_audit_app.sh" "$app" ${build_flags[@]+"${build_flags[@]}"}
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

ordinary_result=0
if [[ "$mode" == full-keyboard-access && "${CAPTURE_ORDINARY_STOCK:-0}" == 1 ]]; then
    "$work/venv/bin/python" "$swiftui/validation/verify_menu_keyboard.py" \
        --idb "$work/venv/bin/idb" --companion "127.0.0.1:$port" --bundle "$bundle" --device "$device" \
        --size-class "$size_class" --trace-output "$output/ordinary-stock" --stock-focus-only \
        2>&1 | tee "$output/ordinary-stock.log" || ordinary_result=$?
fi

menu_result=0
{
    printf 'Simulator %s, runtime %s, %s hardware-keyboard mode\n' "$model" "$runtime" "$mode"
    "$work/venv/bin/python" "$swiftui/validation/verify_menu_keyboard.py" \
        --idb "$work/venv/bin/idb" --companion "127.0.0.1:$port" --bundle "$bundle" --device "$device" \
        --size-class "$size_class" --trace-output "$output" ${driver_flags[@]+"${driver_flags[@]}"}
} 2>&1 | tee "$output/verification.log" || menu_result=$?
exit "$((ordinary_result != 0 || menu_result != 0))"
