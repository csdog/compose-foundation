#!/usr/bin/env bash
set -euo pipefail

device=${1:?Pass the UDID of a booted simulator}
output=${2:?Pass a directory for HID logs}
driver=${3:?Pass the Python interaction driver}
bundle=${4:?Pass the installed audit bundle identifier or - if the driver needs none}
shift 4
mkdir -p "$output"

work=$(mktemp -d)
server=''
cleanup() {
  if [[ -n "$server" ]]; then kill "$server" || true; fi
  rm -rf "$work"
}
trap cleanup EXIT

# Use the same checked companion as the native Calendar and Slider diagnostics.
release=https://github.com/facebook/idb/releases/download/v1.7.8
curl --retry 3 -fsSL "$release/idb-companion.macos-arm64.tar.gz" -o "$work/companion.tar.gz"
printf '%s  %s\n' '44369a2df0b62e3a1764de61bd09280999c7e9b27ea8f20bff1ea3a9db0302a2' "$work/companion.tar.gz" | shasum -a 256 -c
mkdir "$work/companion"
tar -xzf "$work/companion.tar.gz" -C "$work/companion"
python3 -m venv "$work/venv"
"$work/venv/bin/pip" install "$release/fb_idb-1.7.8-py3-none-any.whl"
if [[ "${SIMULATOR_HID_PILLOW:-0}" == 1 ]]; then
  "$work/venv/bin/pip" install Pillow==11.3.0
fi

port=10882
"$work/companion/idb_companion" --udid "$device" --grpc-port "$port" > "$output/companion.log" 2>&1 &
server=$!
for _ in {1..30}; do
  if nc -z 127.0.0.1 "$port"; then break; fi
  kill -0 "$server"
  sleep 1
done
nc -z 127.0.0.1 "$port"

bundle_args=()
if [[ "$bundle" != - ]]; then bundle_args=(--bundle "$bundle"); fi
"$work/venv/bin/python" "$driver" --device "$device" ${bundle_args[@]+"${bundle_args[@]}"} \
  --idb "$work/venv/bin/idb" --companion "127.0.0.1:$port" "$@" 2>&1 | tee "$output/verification.log"
