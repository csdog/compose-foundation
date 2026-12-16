"""Exercise the numeric Nova Input OTP field on an iOS simulator."""

import argparse
import json
from pathlib import Path
import subprocess
import tempfile
import time

from PIL import Image, ImageChops


def ring_edges(image):
    red, green, blue = image.convert("RGB").split()
    mask = ImageChops.multiply(
        ImageChops.multiply(
            red.point(lambda level: 255 if level >= 180 else 0),
            blue.point(lambda level: 255 if level >= 180 else 0),
        ),
        green.point(lambda level: 255 if level < 100 else 0),
    )
    if (bounds := mask.getbbox()) is None:
        return None
    left, top, right, bottom = bounds
    height = bottom - top
    rows = [
        mask.crop((left, y, right, y + 1)).histogram()[255]
        for y in range(top, bottom)
    ]
    quarter = max(1, height // 4)
    return bounds, max(rows[:quarter]), max(rows[-quarter:])


def expect_ring(device, visible):
    deadline = time.monotonic() + 5
    with tempfile.TemporaryDirectory() as directory:
        screenshot = Path(directory) / "otp.png"
        while True:
            subprocess.run(["xcrun", "simctl", "io", device, "screenshot", str(screenshot)], check=True, timeout=15)
            with Image.open(screenshot) as image:
                edges = ring_edges(image)
            if not visible or edges is not None or time.monotonic() >= deadline:
                break
            time.sleep(0.12)
    if not visible:
        assert edges is None, f"An unfocused slot must not draw its focus ring: {edges}"
        return
    assert edges is not None, "The active slot did not draw its focus ring"
    bounds, top, bottom = edges
    height = bounds[3] - bounds[1]
    assert height > 0 and min(top, bottom) >= height / 3, (
        f"The group border obscures the active slot's horizontal edges: top={top}, bottom={bottom}, bounds={bounds}"
    )
    return bounds


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", default="com.toutiaoyan.compose.foundation.audit")
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    args = parser.parse_args()
    client = [args.idb, "--companion", args.companion, "ui"]

    def expect(value, *, preset=None):
        deadline = time.monotonic() + 5
        while True:
            rows = json.loads(subprocess.check_output([*client, "describe-all", "--api", "ax"], timeout=10))
            fields = [row for row in rows if row.get("AXLabel") == "Verification code"]
            labels = {row.get("AXLabel") for row in rows}
            has_preset = preset is None or f"Preset: {preset}" in labels
            if len(fields) == 1 and f"Accepted: {value}" in labels and has_preset:
                return fields[0]
            if time.monotonic() >= deadline:
                raise AssertionError(f"Expected one Verification code, Accepted: {value}, preset={preset}; got {fields} and {labels}")
            time.sleep(0.12)

    for fraction in (0.1, 0.9):
        subprocess.run(
            ["xcrun", "simctl", "launch", "--terminate-running-process", args.device, args.bundle,
             "--numeric-otp-interaction", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
            check=True,
            timeout=15,
        )
        field = expect("empty")
        assert field["enabled"], field
        frame = field["frame"]
        assert frame["width"] >= 128 and frame["height"] > 0, frame
        expect_ring(args.device, visible=False)
        x = round(frame["x"] + frame["width"] * fraction)
        y = round(frame["y"] + frame["height"] / 2)
        subprocess.run([*client, "tap", str(x), str(y)], check=True, timeout=10)
        first_ring = expect_ring(args.device, visible=True)
        subprocess.run([*client, "text", "12-34567"], check=True, timeout=10)
        expect("123456")
        last_ring = expect_ring(args.device, visible=True)
        assert first_ring[2] < last_ring[0], f"Focus did not advance to the last slot: {first_ring}, {last_ring}"

    subprocess.run(
        ["xcrun", "simctl", "launch", "--terminate-running-process", args.device, args.bundle,
         "--numeric-otp-interaction", "--otp-preset-switch", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
        check=True,
        timeout=15,
    )
    field = expect("empty", preset="nova")
    frame = field["frame"]
    x = round(frame["x"] + frame["width"] / 2)
    y = round(frame["y"] + frame["height"] / 2)
    subprocess.run([*client, "tap", str(x), str(y)], check=True, timeout=10)
    expect_ring(args.device, visible=True)
    for text, value, preset in (("12", "12", "vega"), ("34", "1234", "nova"), ("56", "123456", "nova")):
        subprocess.run([*client, "text", text], check=True, timeout=10)
        expect(value, preset=preset)
    expect_ring(args.device, visible=True)
    subprocess.run(
        ["xcrun", "simctl", "launch", "--terminate-running-process", args.device, args.bundle,
         "--numeric-otp-interaction", "--otp-accessibility-size", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
        check=True,
        timeout=15,
    )
    accessible_field = expect("empty")
    accessible_frame = accessible_field["frame"]
    assert accessible_frame["height"] > frame["height"], (accessible_frame, frame)
    x = round(accessible_frame["x"] + accessible_frame["width"] / 2)
    y = round(accessible_frame["y"] + accessible_frame["height"] / 2)
    subprocess.run([*client, "tap", str(x), str(y)], check=True, timeout=10)
    accessible_ring = expect_ring(args.device, visible=True)
    assert accessible_ring[3] - accessible_ring[1] > first_ring[3] - first_ring[1], (accessible_ring, first_ring)
    subprocess.run([*client, "text", "123456"], check=True, timeout=10)
    expect("123456")
    print("PASS: Accessibility text size grows the Nova slots and preserves numeric entry.")

    print("PASS: The OTP field continues accepting input after Nova → Vega → Nova without another tap.")
    print("PASS: One named numeric OTP field accepts touch and updates its binding from either group.")
    print("PASS: The first and last active slots show both horizontal focus edges above the group border.")


if __name__ == "__main__":
    main()
