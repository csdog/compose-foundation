#!/usr/bin/env bash
set -euo pipefail

device=${1:?Pass the UDID of a booted simulator}
output=${2:?Pass a directory for HID logs}
driver=${3:?Pass the Python interaction driver}
bundle=${4:?Pass the installed audit bundle identifier}
shift 4
mkdir -p "$output"

work=$(mktemp -d)
tools=${SIMULATOR_HID_TOOLS_DIR:-$work}
server=''
cleanup() {
  if [[ -n "$server" ]]; then
    kill "$server" || true
    wait "$server" || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT

# Use the same checked companion as the native Calendar and Slider diagnostics.
if [[ ! -x "$tools/companion/idb_companion" || ! -x "$tools/venv/bin/idb" ]]; then
  release=https://github.com/facebook/idb/releases/download/v1.7.8
  curl --retry 3 -fsSL "$release/idb-companion.macos-arm64.tar.gz" -o "$work/companion.tar.gz"
  printf '%s  %s\n' '44369a2df0b62e3a1764de61bd09280999c7e9b27ea8f20bff1ea3a9db0302a2' "$work/companion.tar.gz" | shasum -a 256 -c
  mkdir -p "$tools/companion"
  tar -xzf "$work/companion.tar.gz" -C "$tools/companion"
  python3 -m venv "$tools/venv"
  "$tools/venv/bin/pip" install "$release/fb_idb-1.7.8-py3-none-any.whl"
fi

port=10882
"$tools/companion/idb_companion" --udid "$device" --grpc-port "$port" > "$output/companion.log" 2>&1 &
server=$!
for _ in {1..30}; do
  if nc -z 127.0.0.1 "$port"; then break; fi
  kill -0 "$server"
  sleep 1
done
nc -z 127.0.0.1 "$port"

"$tools/venv/bin/python" "$driver" --device "$device" --bundle "$bundle" \
  --idb "$tools/venv/bin/idb" --companion "127.0.0.1:$port" "$@" 2>&1 | tee "$output/verification.log"
