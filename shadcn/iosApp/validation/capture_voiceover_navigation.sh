#!/usr/bin/env bash
set -euo pipefail

if (( $# < 4 )); then
  echo 'Usage: capture_voiceover_navigation.sh DEVICE IDB_ENDPOINT OUTPUT_DIR STEP...' >&2
  echo 'Steps: snapshot, next, previous, activate. Enable VoiceOver and Caption Panel first.' >&2
  exit 2
fi

device=$1
companion=$2
output=$3
shift 3

for step in "$@"; do
  case "$step" in
    snapshot|next|previous|activate) ;;
    *) printf 'Unknown VoiceOver step: %s\n' "$step" >&2; exit 2 ;;
  esac
done

mkdir -p -- "$output"
index=0
for step in "$@"; do
  case "$step" in
    snapshot) key= ;;
    next) key=79 ;;      # Right arrow
    previous) key=80 ;;  # Left arrow
    activate) key=44 ;;  # Space
  esac
  if [[ -n "$key" ]]; then
    idb --companion "$companion" ui key "$key" --control --option --duration 0.12
    sleep 1
  fi
  index=$((index + 1))
  printf -v file '%s/%02d-%s.png' "$output" "$index" "$step"
  xcrun simctl io "$device" screenshot "$file"
done

echo 'Captured screenshots. Check the system caption and focus outline in each frame before recording a pass.'
