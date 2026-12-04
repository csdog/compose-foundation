#!/usr/bin/env bash
set -euo pipefail

output_dir=${1:?Pass a directory for native Sheet logs}
mode=${2:?Pass normal, reduced, caller-disabled, rtl-veto, or hosted-modes}
case "$mode" in
  normal|reduced|caller-disabled|rtl-veto) modes=("$mode") ;;
  hosted-modes)
    if [[ "${GITHUB_ACTIONS:-}" != true ]]; then
      echo 'Use normal, reduced or caller-disabled with the matching system setting on a local Mac.' >&2
      exit 2
    fi
    modes=(normal reduced)
    ;;
  *) echo 'Use normal, reduced, caller-disabled, rtl-veto, or hosted-modes.' >&2; exit 2 ;;
esac
for option in "${@:3}"; do
  case "$mode/$option" in
    normal/--include-caller-disabled|hosted-modes/--include-caller-disabled) modes+=(caller-disabled) ;;
    normal/--include-rtl-veto|hosted-modes/--include-rtl-veto) modes+=(rtl-veto) ;;
    *) echo 'Use --include-caller-disabled or --include-rtl-veto with normal or hosted-modes.' >&2; exit 2 ;;
  esac
done

mkdir -p "$output_dir"
output_dir=$(cd "$output_dir" && pwd)
swiftui=$(cd "$(dirname "$0")/.." && pwd)
sources="$swiftui/Sources/ComposeFoundationSwiftUI"
build_dir=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/swiftui-sheet-backdrop.XXXXXX")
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

app="$build_dir/PresentationFocusAudit.app"
plist="$app/Contents/Info.plist"
mkdir -p "$app/Contents/MacOS"
plutil -create xml1 "$plist"
plutil -insert CFBundleExecutable -string PresentationFocusAudit "$plist"
plutil -insert CFBundleIdentifier -string com.composefoundation.sheet-backdrop-audit "$plist"
plutil -insert CFBundlePackageType -string APPL "$plist"
xcrun swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
  "$sources"/Foundation{Theme,ButtonStyle,Input,PresentationHeader,Drawer,Dialog,Sheet}.swift \
  "$swiftui/validation/MacPresentationFocusAudit.swift" -o "$app/Contents/MacOS/PresentationFocusAudit"

{
  git -C "$swiftui" rev-parse HEAD
  git -C "$swiftui" ls-tree HEAD -- Sources/ComposeFoundationSwiftUI/Foundation{Theme,ButtonStyle,Input,PresentationHeader,Drawer,Dialog,Sheet}.swift
  xcodebuild -version
  sw_vers
} > "$output_dir/environment.txt"

if [[ "$mode" == hosted-modes ]] && previous=$(defaults read "$domain" "$key" 2>/dev/null); then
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
  if [[ "$mode" == hosted-modes ]]; then
    reduced=false
    if [[ "$motion" == reduced ]]; then reduced=true; fi
    defaults write "$domain" "$key" -bool "$reduced"
    changed=true
  fi
  kinds=(sheet-trailing sheet-rtl)
  if [[ "$motion" == rtl-veto ]]; then kinds=(sheet-rtl); fi
  for kind in "${kinds[@]}"; do
    log="$output_dir/$kind-$motion.log"
    : > "$log"
    if ! open -n -W --stdout "$log" --stderr "$log" "$app" --args "$kind" "$motion"; then
      result=1
    fi
    if ! cat "$log" || ! grep -q "^PASS: $kind $motion Sheet backdrop" "$log" || grep -q '^FAIL' "$log"; then
      result=1
    fi
  done
done
exit "$result"
