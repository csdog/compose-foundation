#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

output="$(mkdir -p "${1:?Pass an artifact directory}" && cd "$1" && pwd)"
work="$(mktemp -d)"
device=''
cleanup() {
    if [[ -n "$device" ]]; then
        local container
        if container="$(xcrun simctl get_app_container "$device" com.toutiaoyan.compose.foundation.audit data)" &&
            [[ -f "$container/Documents/choice-key-events.log" ]]; then
            cp "$container/Documents/choice-key-events.log" "$output/"
            cat "$output/choice-key-events.log"
        fi
        xcrun simctl delete "$device" || true
    fi
    rm -rf "$work"
}
trap cleanup EXIT

swiftui=shadcn/iosApp
fixture="$work/iosApp/validation"
mkdir -p "$fixture"
cp -R "$swiftui/Sources" "$work/iosApp/"
cp "$swiftui/validation/"{ChoiceGroupsUITests.yml,ChoiceGroupsUITests.swift,AuditFixtures.swift,IOSAuditApp.swift,IOSAuditInfo.plist} "$fixture/"
xcodegen generate --spec "$fixture/ChoiceGroupsUITests.yml"

device="$(xcrun simctl create 'SwiftUI grouped choice UI audit' \
    com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro com.apple.CoreSimulator.SimRuntime.iOS-26-2)"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
{ git rev-parse HEAD; xcodebuild -version; xcrun simctl list devices booted; } > "$output/environment.txt"
if [[ "${2:-}" == --direct-hid ]]; then
    bundle=com.toutiaoyan.compose.foundation.audit
    xcodebuild build -project "$fixture/ComposeFoundationAudit.xcodeproj" \
        -scheme ChoiceGroupsAudit -destination "platform=iOS Simulator,id=$device" \
        -derivedDataPath "$work/build" \
        'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) CHOICE_KEY_TRACE' \
        CODE_SIGNING_ALLOWED=NO 2>&1 | tee "$output/choice-build.log"
    xcrun simctl install "$device" "$work/build/Build/Products/Debug-iphonesimulator/ComposeFoundationAudit.app"
    xcrun simctl launch "$device" "$bundle" --choice-groups-interaction
    bash "$swiftui/validation/with_simulator_hid.sh" "$device" "$output" \
        "$swiftui/validation/verify_choice_direct_hid.py" "$bundle"
    exit 0
fi
xcodebuild test -project "$fixture/ComposeFoundationAudit.xcodeproj" \
    -scheme ChoiceGroupsAudit -destination "platform=iOS Simulator,id=$device" \
    -derivedDataPath "$work/build" \
    -only-testing:ChoiceGroupsUITests/ChoiceGroupsUITests/testGroupedComboboxKeysSkipDisabledAndEscapePreservesSelection \
    -parallel-testing-enabled NO -resultBundlePath "$output/choice-groups.xcresult" \
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) CHOICE_KEY_TRACE' \
    CODE_SIGNING_ALLOWED=NO 2>&1 | tee "$output/choice-groups-xctest.log"
