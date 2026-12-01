#!/usr/bin/env bash
set -euo pipefail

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

git show "$baseline:$sources/FoundationSheet.swift" > "$work/FoundationSheet.swift"
{
  git rev-parse "$baseline" HEAD
  xcodebuild -version
  sw_vers
} > "$output/environment.txt"

build_case() {
  local variant=$1 sheet=$2 app plist
  app="$work/$variant/SheetDismissalAudit.app"
  plist="$app/Contents/Info.plist"
  mkdir -p "$app/Contents/MacOS"
  plutil -create xml1 "$plist"
  plutil -insert CFBundleExecutable -string SheetDismissalAudit "$plist"
  plutil -insert CFBundleIdentifier -string "com.composefoundation.sheet-dismissal-audit.$variant" "$plist"
  plutil -insert CFBundlePackageType -string APPL "$plist"
  xcrun swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
    "$sources"/Foundation{Theme,ButtonStyle,Input,PresentationHeader,Drawer,Dialog}.swift \
    "$sheet" "$swiftui/validation/MacPresentationFocusAudit.swift" \
    -o "$app/Contents/MacOS/SheetDismissalAudit"
}

run_case() {
  local variant=$1 log_name=$2 app log
  app="$work/$variant/SheetDismissalAudit.app"
  log="$output/$log_name.log"
  open -n -W --stdout "$log" --stderr "$log" "$app" --args sheet-trailing-nova || true
  cat "$log"
}

build_case before "$work/FoundationSheet.swift"
build_case after "$sources/FoundationSheet.swift"
run_case before before
run_case after after

before="$output/before.log"
after="$output/after.log"
if grep -Fqx 'macOS Reduce Motion system=true, SwiftUI=true' "$before" &&
   grep -Fqx 'macOS Reduce Motion system=true, SwiftUI=true' "$after"; then
  for log in "$before" "$after"; do
    grep -Fqx 'PASS: sheet-trailing-nova restores background hit testing after Reduce Motion dismissal' "$log"
    if grep -q '^FAIL' "$log"; then exit 1; fi
  done
  if [[ "$check_hosted_modes" != --check-hosted-modes || "${GITHUB_ACTIONS:-}" != true ]]; then
    echo 'Animated Sheet exit not measured. Run with system Reduce Motion off.' >&2
    exit 1
  fi
  previous_reduce_motion="$(defaults read "$reduce_motion_domain" "$reduce_motion_key" 2>/dev/null || true)"
  if ! defaults write "$reduce_motion_domain" "$reduce_motion_key" -bool false; then
    echo 'Animated Sheet exit not measured. The runner could not change Reduce Motion.' >&2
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
    echo 'Animated Sheet exit not measured. System and SwiftUI Reduce Motion must both be off.' >&2
    exit 1
  fi
  grep -q '^Nova Sheet click delivery in ms:' "$log"
done
if grep -q '^FAIL' "$before"; then
  grep -q '^FAIL Nova Sheet taps reached the background or an underlying view during dismissal:' "$before"
fi
grep -q '^PASS: sheet-trailing-nova blocks the background during panel exit' "$after"
if grep -q '^FAIL' "$after"; then exit 1; fi
