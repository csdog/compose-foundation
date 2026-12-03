#!/usr/bin/env bash
set -euo pipefail

output="${1:?Pass an artifact directory}"
mode="${2:-ordinary}"
device_class="${3:-iphone}"
case "$mode" in
    ordinary|fka|slots|slots-ab) ;;
    *) echo "Select ordinary, fka, slots or slots-ab." >&2; exit 2 ;;
esac
case "$device_class" in
    iphone) model=iPhone-17-Pro ;;
    ipad) model=iPad-mini-A17-Pro ;;
    *) echo "Select iphone or ipad as the third argument." >&2; exit 2 ;;
esac
fka_component="${FKA_COMPONENT:-sheet}"
if [[ "$fka_component" == sheet-edge && ( "$mode" != fka || "$device_class" != ipad ) ]]; then
    echo "Use FKA_COMPONENT=sheet-edge with fka ipad." >&2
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
    fi
fi
swiftui=shadcn/iosApp
app="$work/ComposeFoundationAudit.app"
bundle=com.toutiaoyan.compose.foundation.audit
runtime=com.apple.CoreSimulator.SimRuntime.iOS-26-2
device="$(xcrun simctl create 'SwiftUI overlay focus audit' "com.apple.CoreSimulator.SimDeviceType.$model" "$runtime")"
xcrun simctl boot "$device"
bash "$swiftui/validation/build_ios_audit_app.sh" "$app" -D CHOICE_KEY_TRACE

if [[ "$mode" == slots-ab ]]; then
    # Keep the exact compiler flags and fixture. Only these two temporary source
    # copies gain the same concrete body result used by the Sheet metadata fix.
    source_dir="$work/erased-sources"
    mkdir "$source_dir"
    python3 - "$swiftui/Sources/ComposeFoundationSwiftUI" "$source_dir" <<'PYTHON'
from pathlib import Path
import sys

original, destination = map(Path, sys.argv[1:])
overrides = {"FoundationDialog.swift": "    @ViewBuilder\n", "FoundationDrawer.swift": ""}
signature = "    public func body(content: Content) -> some View {\n"
for source in original.glob("*.swift"):
    copy = destination / source.name
    if source.name not in overrides:
        copy.symlink_to(source.resolve())
        continue
    builder = overrides.pop(source.name)
    text = source.read_text()
    assert text.count(builder + signature) == 1, source
    replacement = (signature + "        AnyView(auditUnboxedBody(content: content))\n    }\n\n"
                   + builder + "    private func auditUnboxedBody(content: Content) -> some View {\n")
    copy.write_text(text.replace(builder + signature, replacement))
assert not overrides, overrides
PYTHON
    erased_app="$work/erased/ComposeFoundationAudit.app"
    SWIFTUI_AUDIT_SOURCES_DIR="$source_dir" bash "$swiftui/validation/build_ios_audit_app.sh" "$erased_app" -D CHOICE_KEY_TRACE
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

run_verification() {
    local evidence="$1" result=0
    shift
    local slot_arguments=()
    if [[ "$mode" == slots || "$mode" == slots-ab ]]; then
        slot_arguments=(--slots --output "$evidence" "$@")
    fi
    "$work/venv/bin/python" "$swiftui/validation/$verification_script" \
        --idb "$work/venv/bin/idb" --companion "127.0.0.1:$port" --bundle "$bundle" --device "$device" \
        ${verification_args[@]+"${verification_args[@]}"} ${slot_arguments[@]+"${slot_arguments[@]}"} || result=$?
    if [[ "$mode" == slots || "$mode" == slots-ab ]]; then
        "$work/venv/bin/python" "$swiftui/validation/verify_drawer_focus.py" \
            --idb "$work/venv/bin/idb" --companion "127.0.0.1:$port" --touch-slots \
            --device "$device" --bundle "$bundle" --output "$evidence" || result=1
    fi
    return "$result"
}

{
    printf 'Simulator %s, runtime %s\n' "$model" "$runtime"
    if [[ "$mode" == slots-ab ]]; then
        original_result=0
        erased_result=0
        printf '\nOriginal modifier bodies, with both Popover roots\n'
        run_verification "$output/original" --compare-popover-roots || original_result=$?
        xcrun simctl terminate "$device" "$bundle" 2>/dev/null || true
        xcrun simctl install "$device" "$erased_app"
        printf '\nErased Dialog and Drawer body results, with shared Dialog/Popover root\n'
        run_verification "$output/erased" || erased_result=$?
        printf 'Original exit: %s\nErased exit: %s\n' "$original_result" "$erased_result" >"$output/comparison.txt"
        exit "$erased_result"
    fi
    run_verification "$output"
} 2>&1 | tee "$output/verification.log"
