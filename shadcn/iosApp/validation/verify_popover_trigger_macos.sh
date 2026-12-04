#!/usr/bin/env bash
set -euo pipefail

output=${1:?Pass a directory for the PopoverTrigger audit logs}
after=${2:?Pass the exact fixed product commit SHA}
before=e6a125c55e1cc9885a57cb9fa8c301d112bd4a42
keyboard_setup=0370b23e7857ff8dd83ca216dd92690e957077bf
if [[ ! "$after" =~ ^[0-9a-f]{40}$ || "$after" == "$before" ]]; then
  printf 'Expected a different 40-character fixed product commit SHA\n' >&2
  exit 1
fi
mkdir -p "$output"
output=$(cd "$output" && pwd)
validation=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo=$(git -C "$validation" rev-parse --show-toplevel)
source_path=shadcn/iosApp/Sources/ComposeFoundationSwiftUI
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
build_flags=()
if [[ "${CAPTURE_POPOVER_PRODUCT_TRACKING:-0}" == 1 ]]; then
  build_flags+=(-D POPOVER_TRACKING_AUDIT)
fi
printf 'before %s\nafter %s\nfallback-keyboard-setup %s\nproduct-tracking %s\n' \
  "$before" "$after" "$keyboard_setup" "${CAPTURE_POPOVER_PRODUCT_TRACKING:-0}" > "$output/revisions.txt"

build_audit() {
  local mode=$1 revision=$2
  local sources="$scratch/$mode"
  local app="$sources/PopoverTriggerAudit.app"
  local plist="$app/Contents/Info.plist"
  local compile_log="$output/$mode-compile.log"
  local file
  mkdir -p "$app/Contents/MacOS" || return 1
  : > "$compile_log"
  for file in Foundation{Theme,Popover}.swift; do
    if ! git -C "$repo" show "$revision:$source_path/$file" > "$sources/$file" 2>> "$compile_log"; then
      cat "$compile_log"
      return 1
    fi
  done
  if ! xcrun swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
    ${build_flags[@]+"${build_flags[@]}"} \
    "$sources"/Foundation{Theme,Popover}.swift "$validation/MacPopoverTriggerAudit.swift" \
    -o "$app/Contents/MacOS/PopoverTriggerAudit" > "$compile_log" 2>&1; then
    cat "$compile_log"
    return 1
  fi
  plutil -create xml1 "$plist" &&
    plutil -insert CFBundleExecutable -string PopoverTriggerAudit "$plist" &&
    plutil -insert CFBundleIdentifier -string "com.composefoundation.popover-trigger-audit.$mode" "$plist" &&
    plutil -insert CFBundlePackageType -string APPL "$plist"
}

run_audit() {
  local lane=$1 mode=$2 expected=$3
  shift 3
  local app="$scratch/$mode/PopoverTriggerAudit.app"
  local log="$output/$lane.log"
  local setup_log="$output/$lane-launch.log"
  local command=(open -n -W --stdout "$log" --stderr "$log" "$app" "$@")
  : > "$log"
  : > "$setup_log"
  if [[ "$lane" == *-keyboard && "${GITHUB_ACTIONS:-}" == true ]]; then
    local setup="$validation/with_macos_keyboard_navigation.sh"
    if [[ ! -f "$setup" ]]; then
      setup="$scratch/with_macos_keyboard_navigation.sh"
      if ! git -C "$repo" show "$keyboard_setup:shadcn/iosApp/validation/with_macos_keyboard_navigation.sh" \
        > "$setup" 2> "$setup_log"; then
        cat "$setup_log"
        echo 'INCONCLUSIVE: The GitHub-hosted keyboard navigation helper is unavailable.' | tee "$log"
        return 2
      fi
    fi
    command=(bash "$setup" "${command[@]}")
  fi
  local status=0
  "${command[@]}" > "$setup_log" 2>&1 || status=$?
  cat "$setup_log" "$log"
  if grep -q '^INCONCLUSIVE:' "$setup_log" "$log"; then return 2; fi
  [[ "$status" == 0 ]] && ! grep -q '^FAIL:' "$log" && grep -Fxq "$expected" "$log"
}

run_deactivation_audit() (
  local app="$scratch/PopoverActivationTarget.app"
  local plist="$app/Contents/Info.plist"
  local executable="$app/Contents/MacOS/PopoverActivationTarget"
  local channel="$scratch/activation"
  local compile_log="$output/activation-target-compile.log"
  local launch_log="$output/activation-target-launch.log"
  local helper_log="$output/activation-target.log"
  local helper_pid launcher_pid='' launcher_status=0
  mkdir -p "$app/Contents/MacOS" "$channel" || return 1
  if ! xcrun swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
    "$validation/MacPopoverActivationTarget.swift" -o "$executable" > "$compile_log" 2>&1; then
    cat "$compile_log"
    return 1
  fi
  plutil -create xml1 "$plist" &&
    plutil -insert CFBundleExecutable -string PopoverActivationTarget "$plist" &&
    plutil -insert CFBundleIdentifier -string com.composefoundation.popover-activation-target "$plist" &&
    plutil -insert CFBundlePackageType -string APPL "$plist" || return 1

  stop_activation_target() {
    touch "$channel/stop"
    if [[ -s "$channel/ready" ]]; then
      for _ in {1..40}; do
        [[ ! -f "$channel/stopped" ]] || break
        sleep 0.05
      done
      if [[ ! -f "$channel/stopped" ]]; then
        printf 'TRACE: helper did not acknowledge stop within 2s\n' >> "$launch_log"
      fi
    fi
    if [[ -n "$launcher_pid" ]]; then
      kill "$launcher_pid" 2>/dev/null || true
      wait "$launcher_pid" 2>/dev/null || true
    fi
  }
  trap stop_activation_target EXIT
  # Use the same LaunchServices launch and wait mode as the audit app. The
  # audit itself must then become active and see this helper in the background.
  open -n -W --stdout "$helper_log" --stderr "$helper_log" "$app" --args --activation-channel "$channel" > "$launch_log" 2>&1 &
  launcher_pid=$!
  for _ in {1..60}; do
    [[ ! -s "$channel/ready" ]] || break
    if ! kill -0 "$launcher_pid" 2>/dev/null; then
      wait "$launcher_pid" || launcher_status=$?
      launcher_pid=''
      printf 'TRACE: LaunchServices wait ended before the handshake, status=%s\n' "$launcher_status" >> "$launch_log"
      break
    fi
    sleep 0.2
  done
  if [[ -s "$channel/entered" ]]; then
    printf 'TRACE: activation target entered Swift main, pid=%s\n' "$(cat "$channel/entered")" >> "$launch_log"
  else
    printf 'TRACE: no activation target process-entry marker\n' >> "$launch_log"
  fi
  if [[ ! -s "$channel/ready" ]] || ! read -r helper_pid < "$channel/ready" || [[ ! "$helper_pid" =~ ^[1-9][0-9]*$ ]]; then
    echo 'INCONCLUSIVE: The activation target did not publish its own AppKit launch handshake.' | tee "$output/after-deactivation.log"
    return 2
  fi
  printf 'TRACE: LaunchServices target declared AppKit-ready pid=%s\n' "$helper_pid" >> "$launch_log"
  run_audit after-deactivation after 'PASS: activation loss closes the tracked Popover before the balancing release' \
    --args --pointer-scenario deactivation --activation-helper-pid "$helper_pid" --activation-request "$channel/request"
)

if [[ "${CAPTURE_POPOVER_DEACTIVATION_ONLY:-0}" == 1 ]]; then
  if [[ "${GITHUB_ACTIONS:-}" != true || "${RUNNER_ENVIRONMENT:-}" != github-hosted ]]; then
    echo 'INCONCLUSIVE: App deactivation requires an ephemeral GitHub-hosted desktop.' | tee "$output/after-deactivation.log"
    printf 'after-deactivation\t2\n' > "$output/results.tsv"
    exit 2
  fi
  status=1
  if build_audit after "$after"; then
    status=0
    run_deactivation_audit || status=$?
  fi
  printf 'after-deactivation\t%s\n' "$status" > "$output/results.tsv"
  exit "$status"
fi

before_status=1
if build_audit before "$before"; then
  before_status=0
  run_audit before-pointer before 'PASS: before attempts dismissal on the trigger mouse down before button release' \
    --args --expect-early-dismissal || before_status=$?
fi

pointer_status=1
drag_status=1
veto_status=1
outside_status=1
stock_status=1
keyboard_status=1
deactivation_status=skipped
passive_stock_status=1
passive_keyboard_status=1
if build_audit after "$after"; then
  pointer_status=0
  run_audit after-pointer after 'PASS: second trigger click closes exactly once on release' || pointer_status=$?
  drag_status=0
  run_audit after-drag-off after 'PASS: drag-off cancels activation and keeps the same key panel' \
    --args --pointer-scenario drag-off || drag_status=$?
  veto_status=0
  run_audit after-veto after 'PASS: a controlled veto rejects one trigger activation and keeps the same key panel' \
    --args --pointer-scenario veto || veto_status=$?
  outside_status=0
  run_audit after-outside after 'PASS: distinct outside sibling click closes once' \
    --args --pointer-scenario outside || outside_status=$?
  stock_status=0
  run_audit stock-keyboard after 'PASS: stock Button receives restored native Space after Escape' \
    --args --keyboard --stock-trigger || stock_status=$?
  if (( stock_status == 0 )); then
    keyboard_status=0
    run_audit after-keyboard after 'PASS: PopoverTrigger receives restored native Space after second click and Escape' \
      --args --keyboard || keyboard_status=$?
  else
    keyboard_status=2
    echo 'INCONCLUSIVE: The stock keyboard control did not prove restored native Space activation.' | tee "$output/after-keyboard.log"
  fi
  if [[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]]; then
    deactivation_status=0
    run_deactivation_audit || deactivation_status=$?
  else
    echo 'SKIP: App deactivation is only exercised on an ephemeral GitHub-hosted desktop.' | tee "$output/after-deactivation.log"
  fi
  passive_stock_status=0
  run_audit stock-passive-keyboard after 'PASS: stock Button reopens with Space after Escape without a focus callback' \
    --args --keyboard --stock-trigger --passive-focus || passive_stock_status=$?
  if (( passive_stock_status == 0 )); then
    passive_keyboard_status=0
    run_audit after-passive-keyboard after 'PASS: PopoverTrigger reopens with Space after Escape and second click without a focus callback' \
      --args --keyboard --passive-focus || passive_keyboard_status=$?
  else
    passive_keyboard_status=2
    echo 'INCONCLUSIVE: The passive stock Button did not prove Tab and Space without a focus callback.' | tee "$output/after-passive-keyboard.log"
  fi
fi
printf '%s\t%s\n' before-pointer "$before_status" after-pointer "$pointer_status" after-drag-off "$drag_status" \
  after-veto "$veto_status" after-outside "$outside_status" stock-keyboard "$stock_status" after-keyboard "$keyboard_status" \
  after-deactivation "$deactivation_status" stock-passive-keyboard "$passive_stock_status" \
  after-passive-keyboard "$passive_keyboard_status" > "$output/results.tsv"
if grep -q $'\t1$' "$output/results.tsv"; then exit 1; fi
if grep -q $'\t2$' "$output/results.tsv"; then exit 2; fi
