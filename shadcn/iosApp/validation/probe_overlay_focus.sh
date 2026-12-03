#!/usr/bin/env bash
set -euo pipefail

output="${1:?Pass an artifact directory}"
mode="${2:-ordinary}"
device_class="${3:-iphone}"
case "$mode" in
    ordinary|fka|components|overlays|all-interactions) ;;
    *) echo "Select ordinary, fka, components, overlays, or all-interactions." >&2; exit 2 ;;
esac
case "$device_class" in
    iphone) model=iPhone-17-Pro ;;
    ipad) model=iPad-mini-A17-Pro ;;
    *) echo "Select iphone or ipad as the third argument." >&2; exit 2 ;;
esac
if [[ ( "$mode" == components || "$mode" == overlays || "$mode" == all-interactions ) && "$device_class" != iphone ]]; then
    echo "The component and overlay interaction batches use an iPhone." >&2
    exit 2
fi
fka_component="${FKA_COMPONENT:-sheet}"
if [[ "$fka_component" == sheet-edge && ( "$mode" != fka || "$device_class" != ipad ) ]]; then
    echo "Use FKA_COMPONENT=sheet-edge with fka ipad." >&2
    exit 2
fi
if [[ "$fka_component" == select && ( "$mode" != fka || "$device_class" != iphone ) ]]; then
    echo "Use FKA_COMPONENT=select with fka iphone." >&2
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
if [[ "$mode" == fka || "$mode" == components || "$mode" == all-interactions ]]; then
    "$work/venv/bin/pip" install Pillow==11.3.0
fi
if [[ "$mode" == fka ]]; then
    verification_script=verify_sheet_trigger_fka.py
    verification_args=(--output "$output/fka" --device-class "$device_class")
    if [[ "$fka_component" == combobox ]]; then
        verification_args+=(--combobox)
    elif [[ "$fka_component" == sheet-edge ]]; then
        verification_args+=(--edge-sheet)
    elif [[ "$fka_component" == select ]]; then
        verification_args+=(--select)
    fi
fi
swiftui=shadcn/iosApp
app="$work/ComposeFoundationAudit.app"
bundle=com.toutiaoyan.compose.foundation.audit
runtime=com.apple.CoreSimulator.SimRuntime.iOS-26-2
device="$(xcrun simctl create 'SwiftUI overlay focus audit' "com.apple.CoreSimulator.SimDeviceType.$model" "$runtime")"
xcrun simctl boot "$device"
bash "$swiftui/validation/build_ios_audit_app.sh" "$app" -D CHOICE_KEY_TRACE
xcrun simctl bootstatus "$device" -b
if [[ "$mode" == fka || "$mode" == components || "$mode" == all-interactions ]]; then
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

system_dialog_result=0
if [[ "$mode" == fka && "$fka_component" == select && "${VERIFY_SYSTEM_DIALOG:-0}" == 1 ]]; then
    "$work/venv/bin/python" "$swiftui/validation/verify_overlay_focus.py" \
        --idb "$work/venv/bin/idb" --companion "127.0.0.1:$port" --bundle "$bundle" --device "$device" \
        --slots --slot-case dialog-system --output "$output/system-dialog" \
        2>&1 | tee "$output/system-dialog-verification.log" || system_dialog_result=$?
fi

overlay_result=0
if [[ "$mode" == overlays || "$mode" == all-interactions ]]; then
    {
        result=0
        companion="127.0.0.1:$port"
        "$work/venv/bin/python" "$swiftui/validation/verify_overlay_focus.py" \
            --idb "$work/venv/bin/idb" --companion "$companion" --bundle "$bundle" --device "$device" \
            --slots --compare-popover-roots --output "$output/dialog-popover" || result=1
        "$work/venv/bin/python" "$swiftui/validation/verify_drawer_focus.py" \
            --idb "$work/venv/bin/idb" --companion "$companion" --bundle "$bundle" --device "$device" \
            --touch-slots --output "$output/drawer" || result=1
        exit "$result"
    } 2>&1 | tee "$output/overlay-verification.log" || overlay_result=$?
    if [[ "$mode" == overlays ]]; then
        exit "$overlay_result"
    fi
fi

if [[ "$mode" == components || "$mode" == all-interactions ]]; then
    run_component() {
        local name="$1" driver="$2" stage=launch status=0
        local case_output="$output/$name"
        shift 2
        local launch_args=()
        while [[ "$1" != -- ]]; do
            launch_args+=("$1")
            shift
        done
        shift
        mkdir -p "$case_output" || return
        {
            if xcrun simctl launch --terminate-running-process \
                "--stdout=$case_output/startup.log" "--stderr=$case_output/error.log" \
                "$device" "$bundle" "${launch_args[@]}" -AppleLanguages '(en)' -AppleLocale en_US; then
                stage=verification
                "$work/venv/bin/python" "$swiftui/validation/$driver" \
                    --idb "$work/venv/bin/idb" --companion "127.0.0.1:$port" "$@" || status=$?
            else
                status=$?
            fi
            printf '%s\t%s\t%s\n' "$name" "$stage" "$status" | tee -a "$output/results.tsv" || return
            return "$status"
        } 2>&1 | tee "$case_output/verification.log"
    }

    printf 'case\tstage\texit\n' > "$output/results.tsv"
    {
        printf 'Simulator %s, runtime %s\n' "$model" "$runtime"
        result="$overlay_result"
        run_component carousel-ltr verify_carousel.py --carousel-interaction -- \
            --capture-drag "$output/carousel-ltr/drag.png" || result=1
        run_component carousel-rtl verify_carousel.py --carousel-interaction --carousel-rtl -- \
            --rtl --capture-drag "$output/carousel-rtl/drag.png" || result=1
        run_component carousel-nova-ltr verify_carousel.py --carousel-interaction --carousel-nova -- \
            --capture-drag "$output/carousel-nova-ltr/drag.png" || result=1
        run_component carousel-nova-rtl verify_carousel.py --carousel-interaction --carousel-nova --carousel-rtl -- \
            --rtl --capture-drag "$output/carousel-nova-rtl/drag.png" || result=1
        run_component carousel-disabled verify_carousel.py --carousel-interaction --carousel-nova --carousel-disabled -- \
            --disabled || result=1
        run_component theme verify_theme_presets.py --theme-presets -- || result=1
        run_component calendar verify_calendar_navigation.py --calendar-navigation -- || result=1
        run_component grouped-choices verify_choice_groups.py --choice-groups-interaction -- || result=1
        run_component select-keyboard verify_choice_groups.py --choice-groups-interaction -- \
            --device "$device" --select-keyboard-output "$output/select-keyboard" || result=1
        exit "$result"
    } 2>&1 | tee "$output/verification.log"
    exit 0
fi

verification_result=0
{
    printf 'Simulator %s, runtime %s\n' "$model" "$runtime"
    "$work/venv/bin/python" "$swiftui/validation/$verification_script" \
        --idb "$work/venv/bin/idb" --companion "127.0.0.1:$port" --bundle "$bundle" --device "$device" \
        ${verification_args[@]+"${verification_args[@]}"}
} 2>&1 | tee "$output/verification.log" || verification_result=$?
exit "$(( system_dialog_result != 0 || verification_result != 0 ))"
