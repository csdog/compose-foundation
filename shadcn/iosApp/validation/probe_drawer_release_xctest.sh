#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../.."

output="$(mkdir -p "${1:?pass an artifact directory}" && cd "$1" && pwd)"
device="${2:?pass a booted iPhone 17 Pro UDID}"
mode="${3:-video}"
if [[ "$mode" != video && "$mode" != model ]]; then
  printf 'Expected video or model as the third argument.\n' >&2
  exit 1
fi
validation=shadcn/iosApp/validation
scratch="$(mktemp -d)"
recording=''
bundle=com.toutiaoyan.compose.foundation.audit
stop_recording() {
  if [[ -n "$recording" ]]; then
    kill -INT "$recording" 2>/dev/null || true
    wait "$recording" || true
    recording=''
  fi
}
cleanup() {
  stop_recording
  rm -rf "$scratch"
}
trap cleanup EXIT

fixture="$scratch/iosApp/validation"
mkdir -p "$fixture"
cp -R shadcn/iosApp/Sources "$scratch/iosApp/"
cp "$validation"/{DrawerReleaseUITests.yml,DrawerReleaseUITests.swift,IOSNovaDrawerMotionAudit.swift,IOSAuditInfo.plist} "$fixture/"
xcodegen generate --spec "$fixture/DrawerReleaseUITests.yml"
xcode=(xcodebuild -project "$fixture/ComposeFoundationAudit.xcodeproj"
       -scheme DrawerReleaseAudit -destination "platform=iOS Simulator,id=$device"
       -derivedDataPath "$scratch/build" -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO)
evidence_files=(drawer-touch-trace.json drawer-appearance.json)
if [[ "$mode" == model ]]; then
  source="$scratch/iosApp/Sources/ComposeFoundationSwiftUI/FoundationDrawer.swift"
  python3 "$validation/probe_nova_drawer_motion.py" "$source" --instrument-release-model >"$source.instrumented"
  mv "$source.instrumented" "$source"
  xcode+=(SWIFT_ACTIVE_COMPILATION_CONDITIONS=DRAWER_RELEASE_MODEL_TRACE)
  evidence_files+=(drawer-release-model.json)
fi
"${xcode[@]}" build-for-testing >"$output/build.log" 2>&1 || { tail -80 "$output/build.log"; exit 1; }
xcrun simctl ui "$device" appearance dark
{ git rev-parse HEAD; xcodebuild -version; xcrun simctl list devices booted; } >"$output/environment.txt"

capture_case() (
  local scenario="$1" method="$2" case_output="$output/$1" docs
  trap stop_recording EXIT
  if ! mkdir "$case_output"; then
    printf 'Choose a fresh artifact directory. Already exists: %s\n' "$case_output" >&2
    exit 1
  fi
  if docs="$(xcrun simctl get_app_container "$device" "$bundle" data 2>/dev/null)"; then
    for file in "${evidence_files[@]}"; do
      rm -f "$docs/Documents/$file" || exit 1
    done
  fi
  if [[ "$mode" == video ]]; then
    xcrun simctl io "$device" recordVideo --codec=h264 "$case_output/recording.mov" 2>"$case_output/recording.log" &
    recording=$!
    for _ in {1..80}; do
      if grep -Fq "Recording started" "$case_output/recording.log"; then break; fi
      kill -0 "$recording" || exit 1
      sleep 0.1
    done
    grep -Fq "Recording started" "$case_output/recording.log" || exit 1
  fi
  local test_status=0
  "${xcode[@]}" test-without-building -only-testing:"DrawerReleaseUITests/DrawerReleaseUITests/$method" \
    -resultBundlePath "$case_output/test.xcresult" >"$case_output/test.log" 2>&1 || test_status=$?
  stop_recording
  if docs="$(xcrun simctl get_app_container "$device" "$bundle" data)"; then
    for file in "${evidence_files[@]}"; do
      if [[ -f "$docs/Documents/$file" ]]; then cp "$docs/Documents/$file" "$case_output/$file" || exit 1; fi
    done
  fi
  if (( test_status != 0 )); then
    tail -60 "$case_output/test.log"
    exit "$test_status"
  fi
  for file in "${evidence_files[@]}"; do
    [[ -s "$case_output/$file" ]] || exit 1
  done
  if [[ "$mode" == video ]]; then
    python3 "$validation/probe_nova_drawer_motion.py" "$case_output" --case "$scenario"
  fi
)

failed=0
capture_case release-slow testSlowRelease || failed=1
capture_case release-fast testFastRelease || failed=1
(( failed == 0 )) || exit "$failed"
if [[ "$mode" == model ]]; then
  python3 "$validation/probe_nova_drawer_motion.py" "$output" --compare-release-model
else
  python3 "$validation/probe_nova_drawer_motion.py" "$output" --compare-releases
fi
