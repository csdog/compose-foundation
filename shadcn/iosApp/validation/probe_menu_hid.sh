#!/usr/bin/env bash
set -euo pipefail

device="${1:?Select iphone or ipad}"
output="${2:?Pass an artifact directory}"
exec bash "$(dirname "$0")/probe_simulator_hid.sh" "menu-$device" "$output"
