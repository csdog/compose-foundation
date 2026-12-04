"""Verify SwiftUI Tooltip with coordinate HID touches on an installed iPhone audit app."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import subprocess
import time

from PIL import Image
from simulator_audit_process import SimulatorAuditProcess


TRIGGER = "Tooltip touch target"
HINT = "Native touch tooltip"


def dark_area(image_path, rows):
    """Measure only the gap between the trigger and the audit readouts."""
    screen = next(row["frame"] for row in rows.values() if row.get("type") == "Application")
    trigger = rows[TRIGGER]["frame"]
    status = rows["Tooltip hidden"]["frame"]
    with Image.open(image_path) as image:
        scale_x = image.width / screen["width"]
        scale_y = image.height / screen["height"]
        midpoint = trigger["x"] + trigger["width"] / 2 - screen["x"]
        bottom = trigger["y"] + trigger["height"] - screen["y"]
        usable_bottom = status["y"] - screen["y"] - 4
        region = (
            round(max(0, midpoint - 144) * scale_x), round((bottom + 3) * scale_y),
            round(min(screen["width"], midpoint + 144) * scale_x),
            round(min(bottom + 54, usable_bottom) * scale_y),
        )
        assert region[0] < region[2] and region[1] < region[3], f"No tooltip sampling region: {region}"
        gray = image.crop(region).convert("L").histogram()
    return sum(gray[:96]) / (scale_x * scale_y)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="Audit artifact directory")
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    args = parser.parse_args()
    client = [args.idb, "--companion", args.companion, "ui"]
    process = None

    def expect(stage, *labels, timeout=6):
        deadline = time.monotonic() + timeout
        while True:
            process.require_running()
            data = subprocess.check_output([*client, "describe-all", "--api", "ax"], timeout=8)
            rows = {row["AXLabel"]: row for row in json.loads(data) if row.get("AXLabel")}
            (process.output / f"{stage}.json").write_bytes(data)
            if TRIGGER in rows and set(labels) <= rows.keys():
                assert HINT not in rows, "The visible hint should not create a separate accessibility element"
                return rows
            if time.monotonic() >= deadline:
                raise AssertionError(f"{stage}: expected {labels}, found {tuple(rows)}")
            time.sleep(0.1)

    def capture(stage):
        process.require_running()
        image = process.output / f"{stage}.png"
        subprocess.run(["xcrun", "simctl", "io", args.device, "screenshot", str(image)], check=True, timeout=12)
        return image

    def press(rows, duration):
        frame = rows[TRIGGER]["frame"]
        point = [round(frame[axis] + frame[length] / 2) for axis, length in [("x", "width"), ("y", "height")]]
        started = time.monotonic()
        subprocess.run([*client, "tap", *map(str, point), "--api", "hid", "--duration", str(duration)],
                       check=True, timeout=10)
        elapsed = time.monotonic() - started
        print(f"TRACE: coordinate HID press at {point}, requested={duration}s, elapsed={elapsed:.3f}s", flush=True)

    try:
        process = SimulatorAuditProcess(args.device, args.bundle, args.output / "enabled")
        process.launch("--tooltip-touch")
        initial = expect("01-initial", "Tooltip hidden", "Tooltip shows: 0", "Tooltip taps: 0")
        assert initial[TRIGGER]["enabled"], initial[TRIGGER]
        process.ready()
        initial_dark = dark_area(capture("01-initial"), initial)

        press(initial, 0.06)
        short = expect("02-short-tap", "Tooltip hidden", "Tooltip shows: 0", "Tooltip taps: 1")
        short_dark = dark_area(capture("02-short-tap"), initial)
        assert abs(short_dark - initial_dark) <= 4, "A short tap drew tooltip ink"

        # HID and screenshot commands can take as long as the tooltip's viewing window.
        # Sample the screen while the actual long press runs and during its immediate aftermath.
        open_dark = initial_dark
        with ThreadPoolExecutor(max_workers=1) as executor:
            held = executor.submit(press, short, 0.75)
            deadline = time.monotonic() + 5
            sample = 0
            while time.monotonic() < deadline and open_dark < initial_dark + 100:
                sample += 1
                image = capture(f"03-long-press-{sample:02}")
                open_dark = max(open_dark, dark_area(image, initial))
                time.sleep(0.12)
            held.result()
        expect("03-long-press", "Tooltip shows: 1")
        assert open_dark >= initial_dark + 100, "Long press did not draw the inverse-color bubble below the trigger"

        settled = expect("04-timer-dismissal", "Tooltip hidden", "Tooltip shows: 1", "Tooltip hides: 1")
        lifetime = next(int(label.rsplit(" ", 1)[-1]) for label in settled if label.startswith("Tooltip lifetime ms: "))
        assert 1800 <= lifetime <= 3500, f"Unexpected tooltip lifetime: {lifetime} ms"
        closed_dark = dark_area(capture("04-timer-dismissal"), initial)
        assert abs(closed_dark - initial_dark) <= 4, "The tooltip ink remained after timer dismissal"
        print(f"TRACE: enabled ink in square points {initial_dark:.1f} → {open_dark:.1f} → {closed_dark:.1f}; "
              f"lifetime={lifetime}ms", flush=True)

        process = SimulatorAuditProcess(args.device, args.bundle, args.output / "disabled")
        process.launch("--tooltip-touch", "--tooltip-disabled")
        disabled = expect("01-disabled", "Tooltip hidden", "Tooltip shows: 0", "Tooltip taps: 0")
        assert not disabled[TRIGGER]["enabled"], disabled[TRIGGER]
        process.ready()
        disabled_dark = dark_area(capture("01-disabled"), disabled)
        press(disabled, 0.75)
        image = capture("02-disabled-long-press")
        expect("02-disabled-long-press", "Tooltip hidden", "Tooltip shows: 0", "Tooltip taps: 0")
        assert abs(dark_area(image, disabled) - disabled_dark) <= 4, "Disabled long press drew tooltip ink"
    except (AssertionError, KeyError, OSError, StopIteration, ValueError, subprocess.SubprocessError) as error:
        print(f"FAIL: Tooltip touch: {error}", flush=True)
        if process is not None:
            process.capture_failure()
        raise SystemExit(1) from None
    print("PASS: iPhone Tooltip short tap stays closed, long press shows and times out, disabled long press stays closed")


if __name__ == "__main__":
    main()
