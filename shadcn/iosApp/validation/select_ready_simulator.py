#!/usr/bin/env python3
"""Wait for a readable CoreSimulator inventory and prefer a matching booted device."""

import argparse
import json
from pathlib import Path
import subprocess
import sys
from uuid import UUID


def inventory(output):
    command = ["xcrun", "simctl", "list", "devices", "available", "--json"]
    for attempt, timeout in enumerate((20, 60), start=1):
        log = output / f"simulator-inventory-{attempt}.log"
        try:
            response = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout)
        except subprocess.TimeoutExpired as error:
            log.write_bytes(error.stdout or b"")
            print(f"Simulator inventory attempt {attempt} timed out after {timeout}s", file=sys.stderr)
            continue
        log.write_bytes(response.stdout)
        try:
            response.check_returncode()
            devices = json.loads(response.stdout)["devices"]
            if not isinstance(devices, dict) or not all(
                isinstance(rows, list) and all(isinstance(row, dict) for row in rows)
                for rows in devices.values()
            ):
                raise ValueError("Invalid device inventory")
        except (KeyError, TypeError, ValueError, subprocess.CalledProcessError) as error:
            print(f"Simulator inventory attempt {attempt} failed: {error}", file=sys.stderr)
            continue
        return devices
    raise RuntimeError("CoreSimulator did not provide a readable inventory after two attempts")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("model")
    parser.add_argument("runtime")
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    devices = inventory(args.output).get(args.runtime, [])
    candidates = [
        device for device in devices
        if device.get("isAvailable") and device.get("deviceTypeIdentifier") == args.model
        and device.get("state") in {"Booted", "Shutdown"}
    ]
    if candidates:
        preferred = min(candidates, key=lambda device: (device["state"] != "Booted", device["udid"]))
        UUID(preferred["udid"])
        print(preferred["udid"])


if __name__ == "__main__":
    main()
