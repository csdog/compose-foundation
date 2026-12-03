"""Capture real Tab and Return states of the default Nova Sheet on an FKA-enabled iPad simulator."""

import argparse
import json
from pathlib import Path
from shutil import copyfile
import subprocess
import tempfile
import time

from PIL import Image


def screen_frame(rows):
    return next((row["frame"] for row in rows if row.get("frame")
                 and (row.get("type") == "Application" or row.get("role") == "AXApplication")), None)


def observed_focus(screenshot, rows, labels):
    candidates = [row for row in rows if row.get("AXLabel") in labels and row.get("frame")]
    focused = [row for row in candidates if str(row.get("AXFocused")).lower() in {"1", "true"}]
    if len(focused) == 1:
        return focused[0], "AXFocused"

    screen = screen_frame(rows)
    if not screen or screen["width"] <= 0 or screen["height"] <= 0:
        return None, None
    highlighted = []
    with Image.open(screenshot) as source:
        image = source.convert("RGB")
        sx, sy = image.width / screen["width"], image.height / screen["height"]
        for row in candidates:
            x, y, width, height = (row["frame"][key] for key in ("x", "y", "width", "height"))
            x -= screen["x"]
            y -= screen["y"]
            # Use the two horizontal edges of the real AX frame, away from text and rounded corners.
            left = max(0, round((x + width * 0.25) * sx))
            right = min(image.width, round((x + width * 0.75) * sx))
            if right <= left or height <= 0:
                continue
            for edge in (y, y + height):
                top = max(0, round((edge - 8) * sy))
                bottom = min(image.height, round((edge + 8) * sy))
                if bottom <= top:
                    continue
                band = image.crop((left, top, right, bottom))
                blue = sum(red <= 130 and blue >= 185 and blue - red >= 45 and blue - green >= 18
                           for red, green, blue in band.getdata())
                if blue >= band.width * sy:
                    highlighted.append(row)
                    break
    if len(highlighted) == 1:
        return highlighted[0], "visible blue Full Keyboard Access highlight"
    return None, None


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
    args.output.mkdir(parents=True, exist_ok=True)
    if any(args.output.glob("sheet-default-keyboard-*.json")):
        parser.error("--output must not contain evidence from a previous Sheet keyboard capture")

    def rows():
        return json.loads(subprocess.check_output([*client, "describe-all", "--api", "ax"], timeout=10))

    def wait_for(*wanted, absent=()):
        deadline = time.monotonic() + 20
        actual = set()
        while time.monotonic() < deadline:
            try:
                actual = {row["AXLabel"] for row in rows() if row.get("AXLabel")}
            except subprocess.SubprocessError:
                time.sleep(0.25)
                continue
            if "Sheet keyboard capture fonts unavailable" in actual:
                raise AssertionError("The audit bundle must include Geist Regular and Medium")
            if set(wanted) <= actual and set(absent).isdisjoint(actual):
                return
            time.sleep(0.25)
        raise AssertionError(f"Expected {wanted}, absent {absent}, found {sorted(actual)}")

    def key(code):
        subprocess.run([*client, "key", str(code), "--duration", "0.14"], check=True, timeout=10)
        time.sleep(0.45)

    def snapshot(path, labels, attempts=1):
        for _ in range(attempts):
            subprocess.run([*sim, "io", args.device, "screenshot", str(path)],
                           stdout=subprocess.DEVNULL, check=True, timeout=15)
            entries = rows()
            control, method = observed_focus(path, entries, labels)
            if control is not None:
                break
            time.sleep(0.25)
        return entries, control, method

    def save(path, theme, state, keys, observation):
        entries, control, method = observation
        stem = args.output / f"sheet-default-{state}-{theme}"
        copyfile(path, stem.with_suffix(".png"))
        evidence = {"theme": theme, "state": state, "hidKeys": keys,
                    "focusEvidence": method, "focusedAXElement": control, "accessibility": entries}
        stem.with_suffix(".json").write_text(json.dumps(evidence, ensure_ascii=False, indent=2), encoding="utf-8")

    def capture(theme, path):
        subprocess.run([*sim, "ui", args.device, "appearance", theme], check=True, timeout=15)
        subprocess.run([*sim, "launch", "--terminate-running-process", args.device, args.bundle,
                        "--sheet-keyboard-capture", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
                       check=True, timeout=30)
        wait_for("Open", absent=("Edit profile",))
        cold = snapshot(path, {"Open"})
        save(path, theme, "keyboard-cold-start", [], cold)
        screen = screen_frame(cold[0])
        if not screen or screen["width"] < 720 or screen["height"] < 520:
            raise AssertionError("The iPad simulator must fit the 720 × 520 point Sheet fixture")

        keys = []
        for _ in range(4):
            key(43)  # USB HID Tab
            keys.append("Tab")
            observation = snapshot(path, {"Open"}, attempts=3)
            if observation[1] is not None:
                break
        else:
            save(path, theme, "keyboard-focus-unresolved", keys, observation)
            raise AssertionError("Tab did not produce observable Open focus. Verify FKA and its highlight in Settings.")
        save(path, theme, "keyboard-focused", keys, observation)

        key(40)  # USB HID Return
        keys.append("Return")
        try:
            wait_for("Edit profile", "Name", "Close", absent=("Open",))
        except AssertionError:
            save(path, theme, "keyboard-activation-unresolved", keys, snapshot(path, {"Open"}))
            raise
        observation = snapshot(path, {"Name", "Username", "Save changes", "Close"}, attempts=5)
        save(path, theme, "keyboard-activated", keys, observation)
        control = observation[1]
        if control is None:
            raise AssertionError("Return opened the Sheet. The capture did not identify the focused panel control.")
        print(f"{theme}: Return moved focus to {control['AXLabel']} at {control['frame']} via {observation[2]}", flush=True)

    failures = []
    with tempfile.TemporaryDirectory(prefix="sheet-keyboard.") as temporary:
        path = Path(temporary) / "screen.png"
        for theme in ("light", "dark"):
            try:
                capture(theme, path)
            except (AssertionError, OSError, subprocess.SubprocessError) as error:
                failures.append(f"{theme}: {error}")
                print(f"INCONCLUSIVE {failures[-1]}", flush=True)
    if failures:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
