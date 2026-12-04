#!/usr/bin/env bash
set -euo pipefail

output="${1:?Pass an artifact directory}"
mode="${2:-ordinary}"
device_class="${3:-iphone}"
case "$mode" in
    ordinary|fka) ;;
    *) echo "Select ordinary or fka." >&2; exit 2 ;;
esac
case "$device_class" in
    iphone) model=iPhone-17-Pro ;;
    ipad) model=iPad-mini-A17-Pro ;;
    *) echo "Select iphone or ipad as the third argument." >&2; exit 2 ;;
esac
fka_component="${FKA_COMPONENT:-sheet}"
if [[ "$fka_component" == sheet-edge* && ( "$mode" != fka || "$device_class" != ipad ) ]]; then
    echo "Use FKA_COMPONENT=$fka_component with fka ipad." >&2
    exit 2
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
wheel=fb_idb-1.7.8-py3-none-any.whl
# Retry with a fresh release redirect rather than installing a cached error response.
curl --retry 3 --retry-all-errors --max-time 60 -fsSL \
    "$release/$wheel?download=${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-1}" -o "$work/$wheel"
printf '%s  %s\n' 'ed8557a4c54ffee53006c1fe63f070cda567949312ab24be56faf987c5a3d04b' "$work/$wheel" | shasum -a 256 -c
python3 -m venv "$work/venv"
"$work/venv/bin/pip" install "$work/$wheel"
verification_script=verify_overlay_focus.py
verification_args=()
if [[ "$mode" == fka ]]; then
    "$work/venv/bin/pip" install Pillow==11.3.0
    verification_script=verify_sheet_trigger_fka.py
    verification_args=(--output "$output/fka" --device-class "$device_class")
    if [[ "$fka_component" == combobox ]]; then
        verification_args+=(--combobox)
    elif [[ "$fka_component" == sheet-edge ]]; then
        verification_args+=(--edge-sheet)
    elif [[ "$fka_component" == sheet-edge-system ]]; then
        verification_args+=(--edge-sheet --compare-system-sheet)
    elif [[ "$fka_component" == sheet-edge-all-hosts ]]; then
        verification_args+=(--edge-sheet --compare-system-sheet --compare-uikit-edge --compare-edge-without-trigger-focus)
    elif [[ "$fka_component" == sheet-edge-uikit ]]; then
        verification_args+=(--edge-sheet --compare-system-sheet --compare-uikit-edge)
    elif [[ "$fka_component" == sheet-edge-native-host-veto ]]; then
        verification_args+=(--edge-sheet --verify-uikit-edge-binding-veto --verify-swiftui-cover)
    elif [[ "$fka_component" == sheet-edge-uikit-veto ]]; then
        verification_args+=(--edge-sheet --verify-uikit-edge-binding-veto)
    elif [[ "$fka_component" == sheet-edge-swiftui-cover ]]; then
        verification_args+=(--edge-sheet --verify-swiftui-cover)
    elif [[ "$fka_component" == sheet-edge-swiftui-cover-programmatic ]]; then
        verification_args+=(--edge-sheet --verify-swiftui-cover --verify-swiftui-cover-programmatic)
    elif [[ "$fka_component" == sheet-edge-swiftui-cover-generation ]]; then
        verification_args+=(--edge-sheet --verify-swiftui-cover --verify-swiftui-cover-programmatic
                            --verify-swiftui-cover-generation)
    elif [[ "$fka_component" == sheet-edge-swiftui-cover-epoch ]]; then
        verification_args+=(--edge-sheet --verify-swiftui-cover-epoch)
    elif [[ "$fka_component" == sheet-edge-swiftui-stable-cover ]]; then
        if [[ "${SHEET_STABLE_TOUCH_START:-0}" == 1 ]]; then
            verification_args+=(--edge-sheet --compare-stable-touch-start)
        elif [[ "${SHEET_NATIVE_COVER_REOPEN:-0}" == 1 ]]; then
            verification_args+=(--edge-sheet --compare-native-cover-reopen)
        elif [[ "${SHEET_STABLE_REOPEN_OPENERS:-0}" == 1 ]]; then
            verification_args+=(--edge-sheet --compare-stable-reopen-openers)
        else
            verification_args+=(--edge-sheet --verify-swiftui-stable-cover)
            if [[ "${SHEET_STABLE_FIRST_MOUNT:-0}" == 1 ]]; then
                verification_args+=(--verify-swiftui-stable-cover-first-mount)
            fi
        fi
    fi
fi
swiftui=shadcn/iosApp
app="${SHEET_AUDIT_APP:-$work/ComposeFoundationAudit.app}"
bundle=com.toutiaoyan.compose.foundation.audit
runtime=com.apple.CoreSimulator.SimRuntime.iOS-26-2
device="$(xcrun simctl create 'SwiftUI overlay focus audit' "com.apple.CoreSimulator.SimDeviceType.$model" "$runtime")"
xcrun simctl boot "$device"
if [[ -n "${SHEET_AUDIT_APP:-}" ]]; then
    [[ -x "$app/ComposeFoundationAudit" && -s "$app/Info.plist" ]]
else
    trace_flags=(-D CHOICE_KEY_TRACE)
    if [[ "$fka_component" == sheet-edge* ]]; then
        trace_flags+=(-D SHEET_TRIGGER_FOCUS_TRACE)
    fi
    if [[ "$fka_component" == sheet-edge-uikit || "$fka_component" == sheet-edge-all-hosts ||
          "$fka_component" == sheet-edge-uikit-veto || "$fka_component" == sheet-edge-swiftui-cover ||
          "$fka_component" == sheet-edge-native-host-veto || "$fka_component" == sheet-edge-swiftui-cover-programmatic ||
          "$fka_component" == sheet-edge-swiftui-cover-generation || "$fka_component" == sheet-edge-swiftui-cover-epoch ||
          "$fka_component" == sheet-edge-swiftui-stable-cover ]]; then
        trace_flags+=(-D SHEET_NATIVE_OWNER_AUDIT)
    fi
    bash "$swiftui/validation/build_ios_audit_app.sh" "$app" "${trace_flags[@]}"
fi
xcrun simctl bootstatus "$device" -b
if [[ "$mode" == fka ]]; then
    xcrun simctl ui "$device" appearance light
fi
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
    printf 'Simulator %s, runtime %s\n' "$model" "$runtime"
    "$work/venv/bin/python" "$swiftui/validation/$verification_script" \
        --idb "$work/venv/bin/idb" --companion "127.0.0.1:$port" --bundle "$bundle" --device "$device" \
        ${verification_args[@]+"${verification_args[@]}"}
} 2>&1 | tee "$output/verification.log"
