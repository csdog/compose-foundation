#!/usr/bin/env python3
"""Capture real grouped Choice overlays in the iPad simulator compositor."""

import argparse
import json
import math
import os
from pathlib import Path
import struct
import subprocess
import time

from simulator_audit_process import SimulatorAuditProcess


CASES = {
    "combobox": ("Select a timezone", ("Americas", "(GMT-5) New York", "(GMT-8) Los Angeles")),
    "select": ("Select a fruit", ("Fruits", "Apple", "Banana", "Blueberry",
                                  "Vegetables", "Carrot", "Broccoli", "Spinach")),
}


def matching_rows(rows, label):
    return [row for row in rows if row.get("AXLabel") == label]


def trigger_center(rows, label):
    candidates = matching_rows(rows, label)
    apps = [row for row in rows if row.get("type") == "Application"]
    if len(candidates) != 1 or len(apps) != 1 or not candidates[0].get("enabled", False):
        return None
    frame, screen = candidates[0].get("frame", {}), apps[0].get("frame", {})
    try:
        x, y, width, height = (frame[key] for key in ("x", "y", "width", "height"))
        left, top, screen_width, screen_height = (screen[key] for key in ("x", "y", "width", "height"))
        if (all(map(math.isfinite, (x, y, width, height, left, top, screen_width, screen_height)))
                and width > 0 and height > 0 and screen_height > screen_width >= 720
                and left <= x < x + width <= left + screen_width
                and top <= y < y + height <= top + screen_height):
            return round(x + width / 2), round(y + height / 2)
    except (KeyError, TypeError):
        pass
    return None


def wait_for_ax(client, log, predicate):
    errors = []
    for _ in range(4):
        try:
            raw = subprocess.check_output([*client, "ui", "describe-all", "--api", "ax"], timeout=10)
            log.write_bytes(raw)
            rows = json.loads(raw)
            if isinstance(rows, list) and predicate(rows):
                return rows
        except (subprocess.SubprocessError, ValueError) as error:
            errors.append(str(error))
        time.sleep(0.2)
    raise AssertionError(f"Required accessibility state absent in {log.name}; transport errors={errors}")


def capture(device, path):
    subprocess.run(["xcrun", "simctl", "io", device, "screenshot", str(path)], check=True, timeout=15)
    with path.open("rb") as image:
        header = image.read(24)
    if len(header) != 24 or header[:8] != b"\x89PNG\r\n\x1a\n" or header[12:16] != b"IHDR":
        raise AssertionError(f"Invalid compositor PNG: {path}")
    width, height = struct.unpack(">II", header[16:24])
    if not height > width >= 720:
        raise AssertionError(f"Expected uncropped portrait iPad screenshot, got {width}×{height}")


def verify(control, theme, args):
    title, labels = CASES[control]
    output = args.output / f"{control}-{theme}"
    process = SimulatorAuditProcess(args.device, args.bundle, output)
    client = [args.idb, "--companion", args.companion]

    def closed(rows):
        return trigger_center(rows, title) is not None and not any(matching_rows(rows, label) for label in labels)

    def opened(rows):
        if not all(len(matching_rows(rows, label)) == 1 for label in labels):
            return False
        if control == "combobox":
            return "Header" in matching_rows(rows, "Americas")[0].get("traits", ())
        return True

    try:
        subprocess.run(["xcrun", "simctl", "ui", args.device, "appearance", theme], check=True, timeout=10)
        process.launch(f"--choice-groups-visual={control}")
        rows = wait_for_ax(client, output / "closed.ax.json", closed)
        process.ready()
        before = output / f"native-{control}-groups-initial-{theme}.png"
        capture(args.device, before)

        x, y = trigger_center(rows, title)
        subprocess.run([*client, "ui", "tap", str(x), str(y)], check=True, timeout=10)
        wait_for_ax(client, output / "opened.ax.json", opened)
        time.sleep(0.35)  # Let the native presentation finish compositing after its AX appears.
        after = output / f"native-{control}-groups-open-{theme}.png"
        capture(args.device, after)
        wait_for_ax(client, output / "after-screenshot.ax.json", opened)
        process.require_running()
        if before.read_bytes() == after.read_bytes():
            raise AssertionError("Closed and open compositor screenshots are byte-identical")
        print(f"PASS: real {control} touch and open AX witnessed before and after {after.name}", flush=True)
    except (AssertionError, OSError, subprocess.SubprocessError) as error:
        print(f"FAIL: {control}/{theme}: {error}", flush=True)
        process.capture_failure()
        return False
    return True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--idb", default="idb")
    parser.add_argument("--companion", required=True)
    parser.add_argument("--output", type=Path, default=os.environ.get("CHOICE_OPEN_OUTPUT"))
    args = parser.parse_args()
    if args.output is None:
        parser.error("provide --output or CHOICE_OPEN_OUTPUT")
    # A fresh launch for each case resets selection and any native menu window. Keep one app and device.
    results = [verify(control, theme, args) for theme in ("light", "dark") for control in CASES]
    return 0 if all(results) else 1


if __name__ == "__main__":
    raise SystemExit(main())
