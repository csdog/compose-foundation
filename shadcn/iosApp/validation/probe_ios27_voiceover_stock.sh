#!/usr/bin/env bash
set -euo pipefail

output=${1:?Pass an artifact directory for the iOS 27.2 VoiceOver stock control}
mkdir -p "$output"
output=$(cd "$output" && pwd)
validation=$(cd "$(dirname "$0")" && pwd)
scratch=$(mktemp -d)
device=''
cleanup() {
    if [[ -n "$device" ]]; then xcrun simctl delete "$device" || true; fi
    rm -rf "$scratch"
}
trap cleanup EXIT

{
    git -C "$validation" rev-parse HEAD
    xcodebuild -version
    xcrun simctl list runtimes
} | tee "$output/environment.txt"
grep -q '^Xcode 27\.2$' "$output/environment.txt"

cp "$validation"/IOSVoiceOverStock{Audit.swift,UITests.swift,UITests.yml} "$scratch/"
xcodegen generate --spec "$scratch/IOSVoiceOverStockUITests.yml" 2>&1 | tee "$output/project.log"
device=$(xcrun simctl create 'SwiftUI stock VoiceOver control' \
    com.apple.CoreSimulator.SimDeviceType.iPhone-17 com.apple.CoreSimulator.SimRuntime.iOS-27-2)
xcrun simctl bootstatus "$device" -b 2>&1 | tee "$output/boot.log"
printf 'device=%s\n' "$device" >> "$output/environment.txt"
xcodebuild test -project "$scratch/IOSVoiceOverStockAudit.xcodeproj" -scheme IOSVoiceOverStockAudit \
    -destination "platform=iOS Simulator,id=$device" -derivedDataPath "$scratch/build" \
    -only-testing:IOSVoiceOverStockUITests/IOSVoiceOverStockUITests/testVoiceOverSpeechFocusAndActivation \
    -parallel-testing-enabled NO -resultBundlePath "$output/voiceover-stock-ios27.xcresult" \
    CODE_SIGNING_ALLOWED=NO 2>&1 | tee "$output/voiceover-stock-ios27.log"
grep -Fq 'PASS: Native VoiceOver spoke Amber, Cobalt, Amber, moved focus, and activated only Amber once.' \
    "$output/voiceover-stock-ios27.log"
