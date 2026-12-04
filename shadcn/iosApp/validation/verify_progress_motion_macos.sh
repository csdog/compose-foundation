#!/usr/bin/env bash
set -euo pipefail

output_dir=${1:?Pass a directory for native Progress logs}
mode=${2:?Pass normal, reduced, normal-trace, control-trace, hosted-modes, or hosted-trace}
case "$mode" in
  normal|reduced|normal-trace|control-trace) modes=("$mode") ;;
  hosted-modes|hosted-trace)
    if [[ "${GITHUB_ACTIONS:-}" != true ]]; then
      echo 'Use normal, reduced, normal-trace, or control-trace with the matching system setting on a local Mac.' >&2
      exit 2
    fi
    modes=(control normal reduced)
    if [[ "$mode" == hosted-trace ]]; then modes=(control normal-trace control-trace reduced); fi
    ;;
  *) echo 'Use normal, reduced, normal-trace, control-trace, hosted-modes, or hosted-trace.' >&2; exit 2 ;;
esac

mkdir -p "$output_dir"
output_dir=$(cd "$output_dir" && pwd)
swiftui=$(cd "$(dirname "$0")/.." && pwd)
sources="$swiftui/Sources/ComposeFoundationSwiftUI"
build_dir=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/swiftui-progress-motion.XXXXXX")
domain=com.apple.universalaccess
key=reduceMotion
saved=absent
changed=false

cleanup() {
  local status=$?
  if [[ "$changed" == true ]]; then
    if [[ "$saved" == absent ]]; then
      defaults delete "$domain" "$key" || status=1
    else
      defaults write "$domain" "$key" -bool "$saved" || status=1
    fi
  fi
  rm -rf "$build_dir" || status=1
  exit "$status"
}
trap cleanup EXIT

app="$build_dir/ProgressMotionAudit.app"
plist="$app/Contents/Info.plist"
mkdir -p "$app/Contents/MacOS"
plutil -create xml1 "$plist"
plutil -insert CFBundleExecutable -string ProgressMotionAudit "$plist"
plutil -insert CFBundleIdentifier -string com.composefoundation.progress-motion-audit "$plist"
plutil -insert CFBundlePackageType -string APPL "$plist"
xcrun swiftc -swift-version 6 -D PROGRESS_PRESENTATION_PROBE -parse-as-library -target "$(uname -m)-apple-macos14.0" \
  "$sources/FoundationTheme.swift" "$sources/FoundationProgress.swift" \
  "$swiftui/validation/MacProgressMotionAudit.swift" -o "$app/Contents/MacOS/ProgressMotionAudit"

{
  git -C "$swiftui" rev-parse HEAD
  xcodebuild -version
  sw_vers
} > "$output_dir/environment.txt"

if [[ "$mode" == hosted-* ]] && previous=$(defaults read "$domain" "$key" 2>/dev/null); then
  if [[ "$(defaults read-type "$domain" "$key")" != 'Type is boolean' ]]; then
    echo 'The runner has an unexpected Reduce Motion preference type.' >&2
    exit 1
  fi
  case "$previous" in
    1|true|YES) saved=true ;;
    0|false|NO) saved=false ;;
    *) echo 'The runner has an unreadable Reduce Motion preference.' >&2; exit 1 ;;
  esac
fi

result=0
for motion in "${modes[@]}"; do
  if [[ "$mode" == hosted-* ]]; then
    reduced=false
    if [[ "$motion" == reduced ]]; then reduced=true; fi
    defaults write "$domain" "$key" -bool "$reduced"
    changed=true
  fi
  log="$output_dir/$motion.log"
  if ! open -n -W --stdout "$log" --stderr "$log" "$app" --args "$motion"; then
    result=1
  fi
  if ! cat "$log"; then
    result=1
    continue
  fi
  expected="PASS: Nova Progress width, LTR and RTL anchoring, and $motion motion"
  if [[ "$motion" == control ]]; then
    expected='PASS: The presentation layer showed the plain SwiftUI width animation'
  elif [[ "$motion" == control-trace ]]; then
    expected='PASS: Plain SwiftUI timing-curve control reversed from its presented width'
  fi
  if ! grep -Fxq "$expected" "$log" ||
     grep -q '^FAIL:' "$log"; then
    result=1
  fi
done
exit "$result"
