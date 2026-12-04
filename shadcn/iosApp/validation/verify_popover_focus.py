"""Exercise Popover focus across windows on the iOS simulator."""

import argparse
import json
from pathlib import Path
import subprocess
import time


def outlined_controls(image, screen, rows, labels):
    """Check item-specific border rails outside blue text, using native AX geometry."""
    scale_x = image.width / screen["width"]
    scale_y = image.height / screen["height"]

    def blue(pixel):
        red, green, blue_channel = pixel
        return red <= 105 and blue_channel >= 190 and blue_channel - green >= 45

    def outlined(frame):
        x = frame["x"] - screen["x"]
        y = frame["y"] - screen["y"]
        width, height = frame["width"], frame["height"]
        middle_y = range(max(0, round((y + height * 0.2) * scale_y)),
                         min(image.height, round((y + height * 0.8) * scale_y)))
        middle_x = range(max(0, round((x + width * 0.25) * scale_x)),
                         min(image.width, round((x + width * 0.75) * scale_x)))

        def vertical_rail(edge):
            start = max(0, round((edge - 9) * scale_x))
            end = min(image.width, round((edge + 9) * scale_x))
            return any(sum(blue(image.getpixel((column, row))) for row in middle_y) > len(middle_y) / 2
                       for column in range(start, end))

        def horizontal_rail(edge):
            start = max(0, round((edge - 9) * scale_y))
            end = min(image.height, round((edge + 9) * scale_y))
            return any(sum(blue(image.getpixel((column, row))) for column in middle_x) > len(middle_x) / 2
                       for row in range(start, end))

        return (bool(middle_x) and bool(middle_y) and vertical_rail(x) and vertical_rail(x + width)
                and horizontal_rail(y) and horizontal_rail(y + height))

    return tuple(label for label in labels if any(
        row.get("AXLabel") == label and row.get("enabled") and row.get("type") == "Button"
        and row.get("frame") and outlined(row["frame"]) for row in rows
    ))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    parser.add_argument("--device")
    parser.add_argument("--bundle")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--trigger-touch", action="store_true", help="Exercise the public trigger with touch and Escape.")
    mode.add_argument("--trigger-space", action="store_true", help="Use a simulator with Full Keyboard Access enabled.")
    parser.add_argument("--focus-evidence", type=Path, help="Verify native focus before Space and record AX/screenshots.")
    args = parser.parse_args()
    if (args.trigger_touch or args.trigger_space) and not (args.device and args.bundle):
        parser.error("Public trigger checks require --device and --bundle")
    if args.focus_evidence is not None and not args.trigger_space:
        parser.error("--focus-evidence requires --trigger-space")
    client = [args.idb, "--companion", args.companion, "ui"]

    def expect(*present, absent=()):
        deadline = time.monotonic() + 4
        while True:
            result = subprocess.check_output([*client, "describe-all", "--api", "ax"], timeout=10)
            rows = {row["AXLabel"]: row for row in json.loads(result) if row.get("AXLabel")}
            if set(present) <= rows.keys() and not rows.keys() & absent:
                return rows
            if time.monotonic() >= deadline:
                raise AssertionError(f"Expected {present} and absent {absent}, got {tuple(rows)}")
            time.sleep(0.12)

    def send(*command):
        subprocess.run([*client, *map(str, command)], check=True, timeout=10)
        time.sleep(0.30)

    def tap(label):
        frame = expect(label)[label]["frame"]
        x = round(frame["x"] + frame["width"] / 2)
        y = round(frame["y"] + frame["height"] / 2)
        send("tap", x, y)

    def key(code):
        send("key", code, "--duration", 0.14)

    def opened():
        expect("Popover content", "Close popover", "Panel focused", absent=("Open popover",))

    def closed(count):
        expect("Open popover", f"Popover dismissals: {count}", "Trigger focused", absent=("Popover content",))

    def reopen():
        key(19)  # P is handled only by the focused fixture trigger.
        opened()

    def launch_trigger(flag, *ready):
        subprocess.run([
            "xcrun", "simctl", "launch", "--terminate-running-process", args.device, args.bundle,
            "--popover-focus", flag, "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ], check=True, timeout=30)
        deadline = time.monotonic() + 20
        while True:
            try:
                return expect(*ready)
            except (AssertionError, subprocess.CalledProcessError):
                if time.monotonic() >= deadline:
                    raise
                time.sleep(0.3)

    def slot_closed(count):
        rows = expect("Open popover", f"Popover dismissals: {count}", absent=("Popover content", "Close popover"))
        assert rows["Open popover"].get("AXValue") == "Collapsed", "The native trigger must report its state"

    def capture_focus(stage, labels):
        from PIL import Image

        evidence = args.focus_evidence
        evidence.mkdir(parents=True, exist_ok=True)
        shot = evidence / f"{stage}.png"
        subprocess.run(["xcrun", "simctl", "io", args.device, "screenshot", str(shot)], check=True, timeout=15)
        payload = subprocess.check_output([*client, "describe-all", "--api", "ax"], timeout=10)
        (evidence / f"{stage}.json").write_bytes(payload)
        rows = json.loads(payload)
        screen = next((row["frame"] for row in rows
                       if row.get("type") == "Application" and row.get("AXLabel") == "Compose Foundation Audit"), None)
        if screen:
            with Image.open(shot) as image:
                outlined = outlined_controls(image.convert("RGB"), screen, rows, labels)
        else:
            outlined = ()
        print(f"FOCUS {stage}: {outlined!r}", flush=True)
        return outlined

    def tab_to_control(stage, labels, target):
        for attempt in range(1, 7):
            key(43)
            if capture_focus(f"{stage}-tab-{attempt}", labels) == (target,):
                return
        raise AssertionError(f"INCONCLUSIVE: physical Tab did not visibly focus {target!r} in {stage}")

    def calibrate_plain_button():
        controls = ("Target", "Neighbor")
        counters = ("Target actions: 0", "Neighbor actions: 0")
        launch_trigger("--popover-fka-plain", *controls, *counters, "Layout: compact")
        initial = capture_focus("plain-launch", controls)
        if initial != ("Target",):
            tab_to_control("plain-entry", controls, "Target")
        tab_to_control("plain-neighbor", controls, "Neighbor")
        tab_to_control("plain-return", controls, "Target")
        expect(*counters)
        assert capture_focus("plain-before-space", controls) == ("Target",), "Stock Target lost focus"
        key(44)
        expect("Target actions: 1", "Neighbor actions: 0")
        capture_focus("plain-space", controls)
        print("PASS: stock Target gained focus after a round trip through Neighbor and activated once")

    def open_trigger(stage):
        target = ("Open popover",)
        if args.focus_evidence is None:
            key(43)
        else:
            capture_focus(f"{stage}-launch", target)
            tab_to_control(stage, target, "Open popover")
            assert capture_focus(f"{stage}-before-space", target) == target, "Popover trigger lost focus before Space"
        key(44)
        opened()
        if args.focus_evidence is not None:
            capture_focus(f"{stage}-space", target)

    if args.trigger_touch or args.trigger_space:
        if args.trigger_space:
            if args.focus_evidence is not None:
                calibrate_plain_button()
            launch_trigger("--popover-stock-trigger", "Open popover", "Popover dismissals: 0")
            open_trigger("stock-overlay")
            key(41)
            expect("Open popover", "Popover dismissals: 1", absent=("Popover content",))
            print("PASS: stock Button activated the same Popover with hardware Tab and Space")

        launch_trigger("--popover-trigger", "Open popover", "Popover dismissals: 0")
        slot_closed(0)
        if args.trigger_space:
            open_trigger("slot")
        else:
            tap("Open popover")
            opened()
        key(41)
        slot_closed(1)
        if args.trigger_space:
            if args.focus_evidence is not None:
                capture_focus("slot-after-escape", ("Open popover",))
            key(44)  # Prove restoration to the trigger without tabbing or tapping.
        else:
            tap("Open popover")
        opened()
        if args.focus_evidence is not None:
            capture_focus("slot-reopen-space", ("Open popover",))
        tap("Close popover")
        slot_closed(2)
        print(f"PASS: PopoverTrigger opens and reopens by {'hardware Space' if args.trigger_space else 'touch'}, "
              "closes on Escape and button touch, and reports the collapsed state")
        return

    expect("Open popover", "Popover dismissals: 0")
    tap("Open popover")
    opened()
    key(40)  # Return reaches the focused control in the overlay window.
    closed(1)
    reopen()
    key(41)  # Escape
    closed(2)
    reopen()
    send("tap", 12, 650)  # Outside the anchored panel.
    closed(3)
    reopen()
    tap("Close popover")
    closed(4)
    print("PASS: panel focus, Return, Escape, outside touch, button touch, and trigger focus")


if __name__ == "__main__":
    main()
