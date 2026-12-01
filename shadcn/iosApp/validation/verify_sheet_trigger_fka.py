"""Compare an iPhone's Full Keyboard Access with a native control and SheetTrigger."""

import argparse
import json
from pathlib import Path
import subprocess
import time

from PIL import Image


def indicated_control(image, screen, elements):
    """Find the focused row interior first, then a unique control outline."""
    x_scale = image.width / screen["width"]
    y_scale = image.height / screen["height"]
    filled = []
    outlined = []
    for label in ("Target", "Neighbor"):
        frame = elements[label]["frame"]
        left = max(0, round((frame["x"] + frame["width"] / 4) * x_scale))
        right = min(image.width, round((frame["x"] + frame["width"] * 3 / 4) * x_scale))
        if right <= left:
            continue
        top = max(0, round((frame["y"] + 6) * y_scale))
        bottom = min(image.height, round((frame["y"] + 11) * y_scale))
        if bottom > top:
            interior = image.crop((left, top, right, bottom))
            pixels = tuple(interior.getdata())
            gray = sum(210 <= red <= 240 and max(red, green, blue) - min(red, green, blue) <= 2
                       for red, green, blue in pixels)
            blue_fill = sum(blue >= 240 and blue - red >= 24 and green - red >= 10
                            for red, green, blue in pixels)
            if max(gray, blue_fill) >= interior.width * interior.height * 0.6:
                filled.append(label)
        for edge in (frame["y"], frame["y"] + frame["height"]):
            top = max(0, round((edge - 8) * y_scale))
            bottom = min(image.height, round((edge + 8) * y_scale))
            if bottom <= top:
                continue
            strip = image.crop((left, top, right, bottom))
            blue_count = sum(red <= 105 and blue >= 190 and blue - green >= 45
                             for red, green, blue in strip.getdata())
            if blue_count >= strip.width * y_scale:
                outlined.append(label)
                break
    candidates = filled if len(filled) == 1 else outlined
    return candidates[0] if len(candidates) == 1 else None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    client = [args.idb, "--companion", args.companion, "ui"]
    sim = ["xcrun", "simctl"]
    language = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    output = args.output
    step = 0

    def rows():
        return json.loads(subprocess.check_output([*client, "describe-all", "--api", "ax"], timeout=10))

    def snapshot(name):
        nonlocal step
        step += 1
        path = output / f"{step:02d}-{name}"
        screenshot = path.with_suffix(".png")
        subprocess.run([*sim, "io", args.device, "screenshot", str(screenshot)], check=True, timeout=15)
        entries = rows()
        path.with_suffix(".json").write_text(json.dumps(entries, indent=2), encoding="utf-8")
        return screenshot, entries

    def wait_for(*labels, absent=(), timeout=8):
        deadline = time.monotonic() + timeout
        current = set()
        while time.monotonic() < deadline:
            try:
                current = {row.get("AXLabel") for row in rows()} - {None}
            except subprocess.SubprocessError:
                time.sleep(0.4)
                continue
            if set(labels) <= current and set(absent).isdisjoint(current):
                return
            time.sleep(0.4)
        raise AssertionError(f"Expected {labels}, absent {absent}, found {sorted(current)}")

    def tap(frame, *, right_offset=None):
        x = frame["x"] + (frame["width"] / 2 if right_offset is None else frame["width"] - right_offset)
        y = frame["y"] + frame["height"] / 2
        subprocess.run([*client, "tap", str(round(x)), str(round(y))], check=True, timeout=15)
        time.sleep(0.6)

    def settings_row(names, *, scroll=False, switch=False):
        for _ in range(10):
            try:
                entries = rows()
            except subprocess.SubprocessError:
                time.sleep(0.5)
                continue
            screen = next((row["frame"] for row in entries if row.get("type") == "Application"), None)
            if not screen:
                time.sleep(0.5)
                continue
            for row in entries:
                frame = row.get("frame")
                if row.get("AXLabel") not in names or not frame or frame["height"] <= 0:
                    continue
                if switch and row.get("type", "").lower() not in ("switch", "checkbox"):
                    continue
                center = frame["y"] + frame["height"] / 2
                if 65 < center < screen["height"] - 25:
                    return row
            if scroll:
                x = round(screen["width"] / 2)
                top = round(screen["height"] * 0.30)
                bottom = round(screen["height"] * 0.79)
                subprocess.run([*client, "swipe", str(x), str(bottom), str(x), str(top), "--duration", "0.35"],
                               check=True, timeout=15)
            time.sleep(0.5)
        raise AssertionError(f"Settings could not locate {names}")

    def enable_full_keyboard_access():
        subprocess.run([*sim, "launch", args.device, "com.apple.Preferences", *language], check=True, timeout=60)
        for names in (("Accessibility",), ("Keyboards & Typing", "Keyboards")):
            tap(settings_row(names, scroll=True)["frame"])
        title = ("Full Keyboard Access", "Full Keyboard Access, Off", "Full Keyboard Access, On")
        tap(settings_row(title, scroll=True)["frame"])

        def is_on(toggle):
            if str(toggle.get("AXValue")).lower() not in ("1", "on", "true"):
                return False
            snapshot("settings-fka-verified-on")
            print("PASS: Full Keyboard Access verified On in Settings", flush=True)
            return True

        for offset in (8, 16, 25, 32):
            toggle = settings_row(title, switch=True)
            if is_on(toggle):
                return
            tap(toggle["frame"], right_offset=offset)
        toggle = settings_row(title, switch=True)
        if is_on(toggle):
            return

        # Some iOS 26.2 runs only operate the switch when its thumb is dragged.
        frame = toggle["frame"]
        trailing = frame["x"] + frame["width"]
        y = round(frame["y"] + frame["height"] / 2)
        start, end = round(trailing - 29), round(trailing - 7)
        subprocess.run([*client, "swipe", str(start), str(y), str(end), str(y), "--duration", "0.35"],
                       check=True, timeout=15)
        snapshot("settings-drag-switch")
        for _ in range(6):
            toggle = settings_row(title, switch=True)
            if is_on(toggle):
                return
            time.sleep(0.5)
        raise AssertionError(f"Full Keyboard Access switch did not turn On: {toggle}")

    def launch(mode, *labels):
        mode_args = ["--sheet-trigger"] if mode == "sheet-trigger" else []
        subprocess.run([*sim, "launch", "--terminate-running-process", args.device, args.bundle,
                        "--sheet-trigger-fka", *mode_args, *language], check=True, timeout=60)
        wait_for("Target", "Neighbor", "Layout: compact", "Neighbor actions: 0", *labels, timeout=40)
        snapshot(f"{mode}-launch")

    def key(code, name):
        subprocess.run([*client, "key", str(code), "--duration", "0.14"], check=True, timeout=10)
        time.sleep(0.45)
        return snapshot(name)

    def focus_in(capture):
        screenshot, entries = capture
        screen = next((row["frame"] for row in entries if row.get("type") == "Application"), None)
        elements = {row["AXLabel"]: row for row in entries if row.get("AXLabel")}
        if screen is None or not {"Target", "Neighbor"} <= elements.keys():
            return None
        with Image.open(screenshot) as image:
            return indicated_control(image.convert("RGB"), screen, elements)

    def tab_to_target(mode):
        for count in range(1, 7):
            focused = focus_in(key(43, f"{mode}-tab-{count}"))
            print(f"FOCUS: {mode} Tab {count}: {focused or 'no unique highlight'}", flush=True)
            if focused == "Target":
                return
        raise AssertionError(f"Tab did not visibly select Target in {mode}")

    def native_control():
        launch("native", "Target actions: 0")
        tab_to_target("native")
        wait_for("Target actions: 0", "Neighbor actions: 0")
        key(44, "native-space")
        wait_for("Target actions: 1", "Neighbor actions: 0")
        snapshot("native-activation-confirmed")
        print("PASS: hardware Tab and Space activated the plain SwiftUI Button exactly once", flush=True)

    def sheet_trigger():
        launch("sheet-trigger", "Sheet dismissals: 0")
        tab_to_target("sheet-trigger")
        wait_for("Sheet dismissals: 0", "Neighbor actions: 0", absent=("Sheet focus audit",))
        key(44, "sheet-trigger-space")
        wait_for("Sheet focus audit", "Done", "Sheet audit content")
        print("PASS: hardware Tab and Space opened the Sheet through the public SheetTrigger", flush=True)

        key(41, "sheet-escape")
        method = "Escape"
        try:
            wait_for("Sheet dismissals: 1", "Neighbor actions: 0", absent=("Sheet focus audit",))
        except AssertionError:
            done = next((row for row in rows() if row.get("AXLabel") == "Done"), None)
            if done is None:
                raise
            tap(done["frame"])
            wait_for("Sheet dismissals: 1", "Neighbor actions: 0", absent=("Sheet focus audit",))
            method = "Done touch after Escape did not close"
        restored = focus_in(snapshot("sheet-dismissed"))
        print(f"FOCUS: after {method}: {restored or 'no unique highlight'}", flush=True)

        key(44, "sheet-reopen-space-without-tab")
        try:
            wait_for("Sheet focus audit", "Done")
        except AssertionError:
            print("OBSERVED: Space without Tab did not reopen after dismissal", flush=True)
        else:
            snapshot("sheet-reopened")
            print("PASS: Space without Tab reopened from the same SheetTrigger after dismissal", flush=True)

    output.mkdir(parents=True, exist_ok=True)
    try:
        enable_full_keyboard_access()
        native_control()
    except (AssertionError, KeyError, OSError, ValueError, subprocess.SubprocessError):
        print("INCONCLUSIVE: Settings or native control did not establish a positive FKA comparison", flush=True)
        raise
    sheet_trigger()


if __name__ == "__main__":
    main()
