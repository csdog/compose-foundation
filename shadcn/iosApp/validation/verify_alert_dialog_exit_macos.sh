#!/usr/bin/env bash
set -euo pipefail

output_dir=${1:?Pass a directory for native Alert Dialog logs}
mode=${2:?Pass normal, reduced, hosted-modes, or hosted-transaction}
case "$mode" in
  normal|reduced) modes=("$mode") ;;
  hosted-modes|hosted-transaction)
    if [[ "${GITHUB_ACTIONS:-}" != true ]]; then
      echo 'Use normal or reduced with the matching system setting on a local Mac.' >&2
      exit 2
    fi
    modes=(normal)
    if [[ "$mode" == hosted-modes ]]; then modes+=(reduced); fi
    ;;
  *) echo 'Use normal, reduced, hosted-modes, or hosted-transaction.' >&2; exit 2 ;;
esac

mkdir -p "$output_dir"
output_dir=$(cd "$output_dir" && pwd)
swiftui=$(cd "$(dirname "$0")/.." && pwd)
sources="$swiftui/Sources/ComposeFoundationSwiftUI"
build_dir=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/swiftui-alert-dialog-exit.XXXXXX")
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

app="$build_dir/AlertDialogExitAudit.app"
plist="$app/Contents/Info.plist"
mkdir -p "$app/Contents/MacOS"
plutil -create xml1 "$plist"
plutil -insert CFBundleExecutable -string AlertDialogExitAudit "$plist"
plutil -insert CFBundleIdentifier -string com.composefoundation.alert-dialog-exit-audit "$plist"
plutil -insert CFBundlePackageType -string APPL "$plist"
xcrun swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
  "$sources"/Foundation{Theme,ButtonStyle,AlertDialog}.swift \
  "$swiftui/validation/MacAlertDialogExitAudit.swift" -o "$app/Contents/MacOS/AlertDialogExitAudit"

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
run_case() {
  local name=$1
  shift
  local log="$output_dir/$name.log"
  if ! open -n -W --stdout "$log" --stderr "$log" "$app" --args "$@"; then
    result=1
  fi
  if ! cat "$log" || ! grep -q '^PASS: Alert Dialog' "$log" || grep -q '^FAIL:' "$log"; then
    result=1
  fi
}

for motion in "${modes[@]}"; do
  if [[ "$mode" == hosted-* ]]; then
    reduced=false
    if [[ "$motion" == reduced ]]; then reduced=true; fi
    defaults write "$domain" "$key" -bool "$reduced"
    changed=true
  fi
  if [[ "$mode" == hosted-transaction ]]; then
    run_case caller-disabled-animations-sync --disable-animations --synchronous-pointer
  elif [[ "$motion" == normal ]]; then
    run_case exit-pointer --exit-pointer
    run_case preset-change --preset
    run_case reopen-focus --reopen-focus
    run_case caller-disabled-animations --disable-animations
  else
    run_case reduced-motion --reduced
  fi
done
exit "$result"
