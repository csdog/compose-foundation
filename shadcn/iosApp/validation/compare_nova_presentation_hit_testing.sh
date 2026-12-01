#!/usr/bin/env bash
set -euo pipefail

case "${1:?Pass sheet or drawer}" in
  sheet)
    product=FoundationSheet
    fixture=sheet-trailing-nova
    dependencies=(Theme ButtonStyle Input PresentationHeader Drawer Dialog)
    reduced_pass='PASS: sheet-trailing-nova restores background hit testing after Reduce Motion dismissal'
    animated_pass='PASS: sheet-trailing-nova blocks the background during panel exit'
    delivered='Nova Sheet accepted'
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
  app="$work/$variant/PresentationDismissalAudit.app"
  log="$output/$log_name.log"
  open -n -W --stdout "$log" --stderr "$log" "$app" --args "$fixture" || true
  cat "$log"
}

build_case before "$work/$product.swift"
build_case after "$sources/$product.swift"
run_case before before
run_case after after

before="$output/before.log"
after="$output/after.log"
if grep -Fqx 'macOS Reduce Motion system=true, SwiftUI=true' "$before" &&
   grep -Fqx 'macOS Reduce Motion system=true, SwiftUI=true' "$after"; then
  for log in "$before" "$after"; do
    grep -Fqx -- "$reduced_pass" "$log"
    if grep -q '^FAIL' "$log"; then exit 1; fi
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
  grep -q "^$delivered" "$log"
  if [[ "$fixture" == sheet-trailing-nova ]]; then
    for control in host underlying; do
      grep -q "^Nova Sheet accepted $control probe at " "$log"
    done
  fi
done
grep -q "^$animated_pass" "$after"
if grep -q '^FAIL' "$after"; then exit 1; fi
if [[ "$fixture" == drawer-nova ]] || grep -q '^FAIL' "$before"; then
  grep -q "^$baseline_failure" "$before"
fi
if [[ "$fixture" == sheet-trailing-nova ]]; then
  if grep -q '^Nova Sheet accepted .*activated=true$' "$after"; then
    exit 1
  fi
  if grep -q '^Nova Sheet accepted .*activated=true$' "$before"; then
    grep -q "^$baseline_failure" "$before"
    echo 'Sheet comparison: reproduced an early click in the baseline and blocked both in the candidate.'
  else
    grep -q "^$animated_pass" "$before"
    echo 'Sheet comparison: both builds passed. The baseline did not reproduce the issue.'
  fi
fi
