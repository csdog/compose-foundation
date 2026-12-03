#!/usr/bin/env bash
set -euo pipefail

case "${1:?Pass sheet or drawer}" in
  sheet)
    product=FoundationSheet
    fixture=sheet-trailing-nova
    dependencies=(Theme ButtonStyle Input PresentationHeader Drawer Dialog)
    reduced_pass='PASS: sheet-trailing-nova restores background hit testing after Reduce Motion dismissal'
    animated_pass='PASS: sheet-trailing-nova blocks the background during panel exit'
    baseline_failure='FAIL Nova Sheet taps reached the background or an underlying view during dismissal:'
    ;;
  drawer)
    product=FoundationDrawer
    fixture=drawer-nova
    dependencies=(Theme ButtonStyle PresentationHeader Dialog Sheet)
    reduced_pass='PASS: drawer-nova restores background hit testing with Reduce Motion'
    animated_pass='PASS: drawer-nova restores background hit testing after blocking both exit clicks'
    delivered='Nova Drawer delivered both pointer probes before its exit callback'
    baseline_failure='FAIL A pointer probe reached the background during Nova Drawer exit:'
    ;;
  *) echo 'Use sheet or drawer' >&2; exit 2 ;;
esac
shift

baseline="${1:?Pass the pre-fix commit}"
output="${2:?Pass the output directory}"
check_hosted_modes="${3:-}"
swiftui=shadcn/iosApp
sources="$swiftui/Sources/ComposeFoundationSwiftUI"
work="$(mktemp -d)"
reduce_motion_domain=com.apple.universalaccess
reduce_motion_key=reduceMotion
previous_reduce_motion=''
changed_reduce_motion=false
cleanup() {
  if [[ "$changed_reduce_motion" == true ]]; then
    case "$previous_reduce_motion" in
      1|true|YES) defaults write "$reduce_motion_domain" "$reduce_motion_key" -bool true ;;
      0|false|NO) defaults write "$reduce_motion_domain" "$reduce_motion_key" -bool false ;;
      *) defaults delete "$reduce_motion_domain" "$reduce_motion_key" ;;
    esac
  fi
  rm -rf -- "$work"
}
trap cleanup EXIT
mkdir -p -- "$output"

git show "$baseline:$sources/$product.swift" > "$work/$product.swift"
shared_sources=()
for dependency in "${dependencies[@]}"; do
  shared_sources+=("$sources/Foundation$dependency.swift")
done
{
  git rev-parse "$baseline" HEAD
  xcodebuild -version
  sw_vers
} > "$output/environment.txt"

build_case() {
  local variant=$1 product_source=$2 app plist
  app="$work/$variant/PresentationDismissalAudit.app"
  plist="$app/Contents/Info.plist"
  mkdir -p "$app/Contents/MacOS"
  plutil -create xml1 "$plist"
  plutil -insert CFBundleExecutable -string PresentationDismissalAudit "$plist"
  plutil -insert CFBundleIdentifier -string "com.composefoundation.$fixture-dismissal-audit.$variant" "$plist"
  plutil -insert CFBundlePackageType -string APPL "$plist"
  xcrun swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
    "${shared_sources[@]}" \
    "$product_source" "$swiftui/validation/MacPresentationFocusAudit.swift" \
    -o "$app/Contents/MacOS/PresentationDismissalAudit"
}

run_case() {
  local variant=$1 log_name=$2 app log
  local args=("$fixture")
  if [[ "$fixture" == sheet-trailing-nova ]]; then args+=(--sheet-hit-testing-only); fi
  app="$work/$variant/PresentationDismissalAudit.app"
  log="$output/$log_name.log"
  : > "$log"
  open -n -W --stdout "$log" --stderr "$log" "$app" --args "${args[@]}" || true
  cat "$log"
}

build_case before "$work/$product.swift"
build_case after "$sources/$product.swift"
run_case before before
run_case after after

before="$output/before.log"
after="$output/after.log"
reduced_failure=0
if [[ "$fixture" == sheet-trailing-nova && "$check_hosted_modes" == --check-hosted-modes && "${GITHUB_ACTIONS:-}" == true ]] ||
   { grep -Fqx 'macOS Reduce Motion system=true, SwiftUI=true' "$before" &&
     grep -Fqx 'macOS Reduce Motion system=true, SwiftUI=true' "$after"; }; then
  for log in "$before" "$after"; do
    if ! grep -Fqx 'macOS Reduce Motion system=true, SwiftUI=true' "$log" ||
       ! grep -Fqx -- "$reduced_pass" "$log" || grep -q '^FAIL' "$log"; then
      reduced_failure=1
    fi
  done
  if [[ "$check_hosted_modes" != --check-hosted-modes || "${GITHUB_ACTIONS:-}" != true ]]; then
    echo 'Animated presentation exit not measured. Run with system Reduce Motion off.' >&2
    exit 1
  fi
  previous_reduce_motion="$(defaults read "$reduce_motion_domain" "$reduce_motion_key" 2>/dev/null || true)"
  if ! defaults write "$reduce_motion_domain" "$reduce_motion_key" -bool false; then
    echo 'Animated presentation exit not measured. The runner could not change Reduce Motion.' >&2
    exit 1
  fi
  changed_reduce_motion=true
  run_case before before-animated
  run_case after after-animated
  before="$output/before-animated.log"
  after="$output/after-animated.log"
fi

for log in "$before" "$after"; do
  if ! grep -Fqx 'macOS Reduce Motion system=false, SwiftUI=false' "$log"; then
    echo 'Animated presentation exit not measured. System and SwiftUI Reduce Motion must both be off.' >&2
    exit 1
  fi
done

classify_sheet_log() {
  local log=$1
  if grep -q '^Nova Sheet accepted .*activated=true$' "$log" && grep -q "^$baseline_failure" "$log"; then
    echo 'observed leak'
  elif grep -q '^FAIL' "$log"; then
    echo 'audit failure'
  elif grep -q '^UNOBSERVED: sheet-trailing-nova' "$log"; then
    echo 'exit window unobserved'
  elif grep -q "^$animated_pass" "$log" &&
       grep -q '^Nova Sheet accepted host probe at .*activated=false$' "$log" &&
       grep -q '^Nova Sheet accepted underlying probe at .*activated=false$' "$log"; then
    echo 'blocked'
  else
    echo 'audit failure'
  fi
}

if [[ "$fixture" == sheet-trailing-nova ]]; then
  baseline_result=$(classify_sheet_log "$before")
  candidate_result=$(classify_sheet_log "$after")
  printf 'Sheet comparison: baseline=%s, candidate=%s\n' "$baseline_result" "$candidate_result"
  if [[ "$candidate_result" == 'observed leak' || "$candidate_result" == 'audit failure' || "$baseline_result" == 'audit failure' ]]; then
    exit 1
  fi
  if [[ "$candidate_result" == 'exit window unobserved' || "$baseline_result" == 'exit window unobserved' ]]; then
    echo 'Sheet comparison inconclusive: the probe did not reach both targets during a measured exit.' >&2
    exit 2
  fi
  exit "$reduced_failure"
fi

for log in "$before" "$after"; do grep -q "^$delivered" "$log"; done
grep -q "^$animated_pass" "$after"
if grep -q '^FAIL' "$after"; then exit 1; fi
grep -q "^$baseline_failure" "$before"
exit "$reduced_failure"
