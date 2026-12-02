#!/usr/bin/env bash
set -euo pipefail

audit="${1:?Select menu-iphone, menu-ipad, carousel-iphone, carousel-reverse-iphone or carousel-side-iphone}"
case "$audit" in
    menu-iphone|carousel-iphone|carousel-reverse-iphone|carousel-side-iphone) model=iPhone-17-Pro; size_class=compact ;;
    menu-ipad) model=iPad-mini-A17-Pro; size_class=regular ;;
    *) echo "Unknown simulator audit: $audit" >&2; exit 2 ;;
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
python3 -m venv "$work/venv"
"$work/venv/bin/pip" install "$release/fb_idb-1.7.8-py3-none-any.whl"

swiftui=shadcn/iosApp
app="$work/ComposeFoundationAudit.app"
bundle=com.toutiaoyan.compose.foundation.audit
runtime=com.apple.CoreSimulator.SimRuntime.iOS-26-2
device="$(xcrun simctl create 'SwiftUI simulator HID audit' "com.apple.CoreSimulator.SimDeviceType.$model" "$runtime")"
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
    printf 'Simulator %s, runtime %s, audit %s\n' "$model" "$runtime" "$audit"
    client=("$work/venv/bin/python")
    args=(--idb "$work/venv/bin/idb" --companion "127.0.0.1:$port" --bundle "$bundle" --device "$device")
    case "$audit" in
        menu-*)
            "${client[@]}" "$swiftui/validation/verify_menu_keyboard.py" "${args[@]}" \
                --size-class "$size_class" --trace-output "$output"
            ;;
        carousel-reverse-iphone)
            command -v ffmpeg
            command -v ffprobe
            "${client[@]}" "$swiftui/validation/verify_carousel_regrab.py" "${args[@]}" \
                --output "$output" --case reverse --attempts 4
            ;;
        carousel-iphone|carousel-side-iphone)
            status=0
            if [[ "$audit" == carousel-iphone ]]; then
                command -v ffmpeg
                command -v ffprobe
                "${client[@]}" "$swiftui/validation/verify_carousel_regrab.py" "${args[@]}" --output "$output" || status=1
                "${client[@]}" "$swiftui/validation/verify_carousel_regrab.py" "${args[@]}" --output "$output" --rtl || status=1
            fi
            directions=(ltr rtl)
            if [[ "${CAROUSEL_SIDE_LTR_ONLY:-false}" == true ]]; then directions=(ltr); fi
            for direction in "${directions[@]}"; do
                launch=()
                verify=()
                if [[ "$direction" == rtl ]]; then
                    launch+=(--carousel-rtl)
                    verify+=(--rtl)
                fi
                xcrun simctl launch --terminate-running-process "$device" "$bundle" \
                    --carousel-interaction --carousel-nova --carousel-sides ${launch[@]+"${launch[@]}"}
                "${client[@]}" "$swiftui/validation/verify_carousel.py" \
                    --idb "$work/venv/bin/idb" --companion "127.0.0.1:$port" --side-status \
                    --ax-output "$output" --settle-seconds 1.0 ${verify[@]+"${verify[@]}"} || status=1
            done
            exit "$status"
            ;;
    esac
} 2>&1 | tee "$output/verification.log"
