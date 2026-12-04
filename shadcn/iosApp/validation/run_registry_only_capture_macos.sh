#!/usr/bin/env bash
set -euo pipefail

output=${1:?Pass a directory for standalone iOS audit evidence}
mkdir -p "$output"
output=$(cd "$output" && pwd)
validation=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repository=$(git -C "$validation" rev-parse --show-toplevel)
swiftui="$repository/shadcn/iosApp"
work=$(mktemp -d)
device=''
cleanup() {
    if [[ -n "$device" ]]; then
        xcrun simctl delete "$device" || true
    fi
    rm -rf "$work"
}
trap cleanup EXIT
exec > >(tee -a "$output/runner.log") 2>&1
git -C "$repository" rev-parse HEAD > "$output/revision.txt"
xcodebuild -version > "$output/xcode.txt"

app="$work/ComposeFoundationAudit.app"
mkdir "$app"
cp "$validation/IOSAuditInfo.plist" "$app/Info.plist"
python3 - "$repository/shadcn/registry/build.py" "$work/registry" <<'PY'
from pathlib import Path
import runpy
import sys

build = runpy.run_path(sys.argv[1])
names = build["kotlin_entries"](build["load_sources"]())
build["write_registry"](Path(sys.argv[2]), "compose-foundation-swiftui", build["swiftui_items"](names))
PY
cp "$work/registry/registry.json" "$app/registry.json"
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
xcrun --sdk iphonesimulator swiftc -sdk "$sdk" -parse-as-library -swift-version 6 \
    -target "$(uname -m)-apple-ios14.0-simulator" "$swiftui"/Sources/ComposeFoundationSwiftUI/*.swift \
    "$validation"/{AuditFixtures,IOSAuditApp}.swift -o "$app/ComposeFoundationAudit"

device=$(xcrun simctl create 'SwiftUI standalone registry audit' \
    com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro com.apple.CoreSimulator.SimRuntime.iOS-26-2)
xcrun simctl bootstatus "$device" -b
python3 "$validation/verify_registry_only_capture.py" "$device" "$app" "$output"
