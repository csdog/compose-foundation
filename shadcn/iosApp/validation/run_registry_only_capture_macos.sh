#!/usr/bin/env bash
set -euo pipefail

output=${1:?Pass a directory for standalone iOS audit evidence}
mkdir -p "$output"
output=$(cd "$output" && pwd)
validation=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repository=$(git -C "$validation" rev-parse --show-toplevel)
swiftui="$repository/shadcn/iosApp"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
exec > >(tee -a "$output/runner.log") 2>&1
git -C "$repository" rev-parse HEAD > "$output/revision.txt"
xcodebuild -version > "$output/xcode.txt"

runtime=com.apple.CoreSimulator.SimRuntime.iOS-26-2
model=com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro
device=$(python3 "$validation/select_ready_simulator.py" "$model" "$runtime" "$output")
if [[ -z "$device" ]]; then
    echo "No preprovisioned iPhone 17 Pro with the iOS 26.2 runtime is available" >&2
    exit 1
fi
printf 'Preprovisioned simulator %s\n' "$device"
python3 - "$device" <<'PYTHON'
import subprocess
import sys

subprocess.run(["xcrun", "simctl", "bootstatus", sys.argv[1], "-b"], check=True, timeout=200)
PYTHON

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

python3 "$validation/verify_registry_only_capture.py" "$device" "$app" "$output"
