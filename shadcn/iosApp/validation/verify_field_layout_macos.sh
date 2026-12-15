#!/usr/bin/env bash
set -euo pipefail

output=${1:?Pass a directory for the Field audit logs}
after=${2:?Pass the exact Field layout candidate commit SHA}
before=ab53a81e625149658dacb7ff251b38548320d717
if [[ ! "$after" =~ ^[0-9a-f]{40}$ || "$after" == "$before" ]]; then
  printf 'Expected a different 40-character candidate commit SHA\n' >&2
  exit 1
fi
mkdir -p "$output"
output=$(cd "$output" && pwd)
validation=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=$(git -C "$validation" rev-parse --show-toplevel)
source_path=shadcn/iosApp/Sources/ComposeFoundationSwiftUI
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
architecture=$(uname -m)
printf 'before %s\nafter %s\n' "$before" "$after" > "$output/revisions.txt"
: > "$output/results.tsv"

compile() {
  local mode=$1 revision=$2
  local sources="$scratch/$mode"
  local app="$sources/FieldLayoutAudit.app"
  local log="$output/$mode-compile.log"
  local plist="$app/Contents/Info.plist"
  local file
  : > "$log"
  mkdir -p "$app/Contents/MacOS" || return 1
  for file in Foundation{Theme,Label,Input,Field}.swift; do
    if ! git -C "$repo" show "$revision:$source_path/$file" > "$sources/$file" 2>> "$log"; then
      cat "$log"
      return 1
    fi
  done
  if ! xcrun swiftc -swift-version 6 -parse-as-library -target "$architecture-apple-macos14.0" \
    "$sources"/Foundation{Theme,Label,Input,Field}.swift "$validation/MacFieldLayoutAudit.swift" \
    -o "$app/Contents/MacOS/FieldLayoutAudit" > "$log" 2>&1; then
    cat "$log"
    return 1
  fi
  plutil -create xml1 "$plist" &&
    plutil -insert CFBundleExecutable -string FieldLayoutAudit "$plist" &&
    plutil -insert CFBundleIdentifier -string "com.composefoundation.field-layout-audit.$mode" "$plist" &&
    plutil -insert CFBundlePackageType -string APPL "$plist"
}

run_case() {
  local mode=$1 scenario=$2 expected=$3
  shift 3
  local log="$output/$mode-$scenario.log"
  local failed=0
  local app="$scratch/$mode/FieldLayoutAudit.app"
  : > "$log"
  if (( $# )); then
    open -n -W --stdout "$log" --stderr "$log" "$app" --args "$@" || failed=1
  else
    open -n -W --stdout "$log" --stderr "$log" "$app" || failed=1
  fi
  cat "$log"
  if grep -q '^FAIL:' "$log" || ! grep -Fq "$expected" "$log"; then failed=1; fi
  printf '%s\t%s\t%d\n' "$mode" "$scenario" "$failed" >> "$output/results.tsv"
  return "$failed"
}

failed=0
for mode in before after; do
  revision=$after
  witness=prevents
  expectation=()
  if [[ "$mode" == before ]]; then
    revision=$before
    witness=reproduces
    expectation=(--expect-starved)
  fi
  if ! compile "$mode" "$revision"; then
    printf '%s\tcompile\t1\n' "$mode" >> "$output/results.tsv"
    failed=1
    continue
  fi
  for orientation in horizontal responsive; do
    for placement in leading trailing; do
      positions=()
      if [[ "$orientation" == horizontal ]]; then positions+=(--horizontal); fi
      if [[ "$placement" == leading ]]; then positions+=(--leading); fi
      run_case "$mode" "$orientation-$placement-flexible" \
        "PASS: Field $witness flexible Input compression in $orientation $placement layout" \
        --flexible ${positions[@]+"${positions[@]}"} ${expectation[@]+"${expectation[@]}"} || failed=1
      if [[ "$mode" == after ]]; then
        run_case "$mode" "$orientation-$placement-fixed" "PASS: Field short label $orientation $placement control" \
          --short-label ${positions[@]+"${positions[@]}"} || failed=1
      fi
    done
  done
  if [[ "$mode" == after ]]; then
    run_case after horizontal-description 'PASS: Field horizontal' --horizontal || failed=1
    run_case after responsive-description 'PASS: Field responsive width, RTL and state identity' || failed=1
  fi
done

if [[ -f "$scratch/after/FoundationField.swift" ]]; then
  minimum_log="$output/minimum-targets.log"
  minimum_failed=0
  {
    if macos_sdk=$(xcrun --sdk macosx --show-sdk-path) &&
       xcrun swiftc -sdk "$macos_sdk" -swift-version 6 -typecheck -target "$architecture-apple-macos11.0" \
         "$scratch/after"/Foundation{Theme,Label,Input,Field}.swift; then
      echo 'PASS: macOS 11 deployment target type-checks'
    else
      minimum_failed=1
    fi
    if ios_sdk=$(xcrun --sdk iphonesimulator --show-sdk-path) &&
       xcrun swiftc -sdk "$ios_sdk" -swift-version 6 -typecheck -target "$architecture-apple-ios14.0-simulator" \
         "$scratch/after"/Foundation{Theme,Label,Input,Field}.swift; then
      echo 'PASS: iOS 14 simulator deployment target type-checks'
    else
      minimum_failed=1
    fi
  } > "$minimum_log" 2>&1
  cat "$minimum_log"
  printf 'after\tminimum-targets\t%d\n' "$minimum_failed" >> "$output/results.tsv"
  if (( minimum_failed )); then failed=1; fi
fi
exit "$failed"
