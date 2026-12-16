#!/usr/bin/env bash
set -euo pipefail

output_dir=${1:?Pass a directory for native audit logs and frames}
mkdir -p "$output_dir"
output_dir=$(cd "$output_dir" && pwd)
swiftui=$(cd "$(dirname "$0")/.." && pwd)
build_dir=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/swiftui-status-motion.XXXXXX")
trap 'rm -rf "$build_dir"' EXIT
target="$(uname -m)-apple-macos14.0"

sources="$swiftui/Sources/ComposeFoundationSwiftUI"
xcrun swiftc -swift-version 6 -parse-as-library -target "$target" \
  "$sources/FoundationTheme.swift" "$sources/FoundationSpinner.swift" \
  "$swiftui/validation/MacSpinnerMotionAudit.swift" -o "$build_dir/spinner"
xcrun swiftc -swift-version 6 -parse-as-library -target "$target" \
  "$sources/FoundationTheme.swift" "$sources/FoundationSkeleton.swift" \
  "$swiftui/validation/MacSkeletonMotionAudit.swift" -o "$build_dir/skeleton"

# Preserve the full preference value, including the absence of a local override.
preferences="$build_dir/reduce-motion.plist"
"$build_dir/spinner" "$preferences" save-preference
cleanup() {
  local status=$?
  "$build_dir/spinner" "$preferences" restore-preference || status=1
  rm -rf "$build_dir" || status=1
  exit "$status"
}
trap cleanup EXIT

result=0
for mode in normal reduced; do
  reduced=false
  if [[ "$mode" == reduced ]]; then reduced=true; fi
  defaults write com.apple.universalaccess reduceMotion -bool "$reduced"
  if ! "$build_dir/spinner" "$output_dir/spinner/$mode" "$mode" 2>&1 | tee "$output_dir/spinner-$mode.log"; then
    result=1
  fi
  if [[ "$mode" == reduced ]]; then
    if ! "$build_dir/spinner" "$output_dir/spinner/reduced-legacy" reduced-legacy 2>&1 | tee "$output_dir/spinner-reduced-legacy.log"; then
      result=1
    fi
  fi
  if ! "$build_dir/skeleton" "$mode" 2>&1 | tee "$output_dir/skeleton-$mode.log"; then
    result=1
  fi
done
exit "$result"
