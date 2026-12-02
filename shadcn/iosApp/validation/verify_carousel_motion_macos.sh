#!/usr/bin/env bash
set -euo pipefail

output_dir=${1:?Pass a directory for native Carousel logs}
mode=${2:?Pass normal, reduced, or hosted-modes}
case "$mode" in
  normal|reduced) modes=("$mode") ;;
  hosted-modes)
    if [[ "${GITHUB_ACTIONS:-}" != true ]]; then
      echo 'Use normal or reduced with the matching system setting on a local Mac.' >&2
      exit 2
    fi
    modes=(normal reduced)
    ;;
  *) echo 'Use normal, reduced, or hosted-modes.' >&2; exit 2 ;;
esac

mkdir -p "$output_dir"
output_dir=$(cd "$output_dir" && pwd)
swiftui=$(cd "$(dirname "$0")/.." && pwd)
sources="$swiftui/Sources/ComposeFoundationSwiftUI"
build_dir=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/swiftui-carousel-motion.XXXXXX")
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

app="$build_dir/CarouselDragAudit.app"
plist="$app/Contents/Info.plist"
mkdir -p "$app/Contents/MacOS"
plutil -create xml1 "$plist"
plutil -insert CFBundleExecutable -string CarouselDragAudit "$plist"
plutil -insert CFBundleIdentifier -string com.composefoundation.carousel-motion-audit "$plist"
plutil -insert CFBundlePackageType -string APPL "$plist"
xcrun swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
  "$sources/FoundationTheme.swift" "$sources/FoundationCarousel.swift" \
  "$swiftui/validation/MacCarouselDragAudit.swift" -o "$app/Contents/MacOS/CarouselDragAudit"

{
  git -C "$swiftui" rev-parse HEAD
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
  reduced=false
  extra=(--constant-selection)
  if [[ "$motion" == reduced ]]; then
    reduced=true
    extra=(--reduced-motion)
  fi
  if [[ "$mode" == hosted-modes ]]; then
    defaults write "$domain" "$key" -bool "$reduced"
    changed=true
  fi
  for direction in ltr rtl; do
    log="$output_dir/$motion-$direction.log"
    layout_direction=$(printf '%s' "$direction" | tr '[:lower:]' '[:upper:]')
    if ! open -n -W --stdout "$log" --stderr "$log" "$app" --args "--$direction" --motion ${extra[@]+"${extra[@]}"}; then
      result=1
    fi
    if ! cat "$log"; then
      result=1
      continue
    fi
    if ! grep -Fxq "PASS: $layout_direction Carousel release trace with system Reduce Motion $reduced" "$log" ||
       grep -q '^FAIL:' "$log"; then
      result=1
    fi
    if [[ "$motion" == normal ]] &&
       ! grep -Fxq "PASS: $layout_direction Carousel returns to page one after a read-only selection rejects the drag" "$log"; then
      result=1
    fi
  done
done
exit "$result"
