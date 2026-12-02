#!/usr/bin/env bash
# Reuse the booted simulator and installed screenshot audit app.
set -euo pipefail
device="${1:?pass the simulator UDID}"
bundle="${2:?pass the installed app bundle ID}"
output="${3:?pass the evidence directory}"
validation="$(dirname "$0")"
work="$(mktemp -d)"
companion_pid=
cleanup() {
  if [[ -n "$companion_pid" ]]; then
    kill "$companion_pid" 2>/dev/null || true
    wait "$companion_pid" || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT

{
  git rev-parse HEAD
  xcodebuild -version
  printf 'Simulator UDID %s\n' "$device"
} > "$output/environment.txt"

# Match the pinned companion and client used by the simulator HID audit.
release=https://github.com/facebook/idb/releases/download/v1.7.8
companion=idb-companion.macos-arm64.tar.gz
wheel=fb_idb-1.7.8-py3-none-any.whl
for archive in "$companion" "$wheel"; do
  curl --retry 3 --retry-all-errors --max-time 60 -fsSL \
    "$release/$archive?download=${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-1}" -o "$work/$archive"
done
(
  cd "$work"
  printf '%s  %s\n' \
    44369a2df0b62e3a1764de61bd09280999c7e9b27ea8f20bff1ea3a9db0302a2 "$companion" \
    ed8557a4c54ffee53006c1fe63f070cda567949312ab24be56faf987c5a3d04b "$wheel" | shasum -a 256 -c
)
mkdir "$work/companion"
tar -xzf "$work/$companion" -C "$work/companion"
python3 -m venv "$work/venv"
"$work/venv/bin/pip" install "$work/$wheel"

port=10882
if nc -z 127.0.0.1 "$port"; then
  echo "Cannot probe Progress accessibility: idb port $port is already in use." >&2
  exit 1
fi
"$work/companion/idb_companion" --udid "$device" --grpc-port "$port" > "$output/companion.log" 2>&1 &
companion_pid=$!
for attempt in {1..30}; do
  if nc -z 127.0.0.1 "$port"; then break; fi
  kill -0 "$companion_pid"
  sleep 1
done
nc -z 127.0.0.1 "$port"
xcrun simctl launch --terminate-running-process "$device" "$bundle" \
  -AppleLanguages '(en)' -AppleLocale en_US --progress-accessibility

python3 - "$work/venv/bin/idb" "127.0.0.1:$port" "$output/ax.json" <<'PYTHON'
import json
from pathlib import Path
import subprocess
import sys
import time

idb, companion, output = sys.argv[1:]
command = [idb, "--companion", companion, "ui", "describe-all", "--api", "ax"]
deadline = time.monotonic() + 30
while time.monotonic() < deadline:
    try:
        result = subprocess.run(command, check=True, capture_output=True, timeout=10)
        Path(output).write_bytes(result.stdout)
        rows = json.loads(result.stdout)
        if isinstance(rows, list) and any(
            row.get("AXLabel") == "Progress accessibility audit" for row in rows
        ):
            break
    except (subprocess.SubprocessError, ValueError) as error:
        print(f"Could not read the simulator AX tree: {error}", file=sys.stderr)
    time.sleep(1)
else:
    raise SystemExit("Progress accessibility fixture did not appear before the deadline")
PYTHON
python3 "$validation/verify_progress_accessibility.py" "$output/ax.json"
