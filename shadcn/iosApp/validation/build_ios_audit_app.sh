#!/usr/bin/env bash
set -euo pipefail

app="${1:?Pass the simulator audit app path}"
shift
validation="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"

mkdir -p "$app"
cp "$validation/IOSAuditInfo.plist" "$app/Info.plist"
xcrun --sdk iphonesimulator swiftc -sdk "$sdk" -parse-as-library -swift-version 6 \
    -target "$(uname -m)-apple-ios14.0-simulator" "$@" \
    "$validation"/../Sources/ComposeFoundationSwiftUI/*.swift \
    "$validation"/{AuditFixtures,IOSAuditApp}.swift -o "$app/ComposeFoundationAudit"
