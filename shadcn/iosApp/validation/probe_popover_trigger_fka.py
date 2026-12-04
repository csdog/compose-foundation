"""Enable Full Keyboard Access through Settings before running the PopoverTrigger audit."""

import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import time


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--idb", required=True)
    parser.add_argument("--companion", required=True)
    args = parser.parse_args()
    output = Path(os.environ["POPOVER_FKA_OUTPUT"])
    client = [args.idb, "--companion", args.companion, "ui"]
    sim = ["xcrun", "simctl"]

    def read_ax(timeout=8):
        return subprocess.check_output([*client, "describe-all", "--api", "ax"], timeout=timeout)

    def evidence(label, payload=None):
        if payload is None:
            payload = read_ax()
        (output / f"{label}.json").write_bytes(payload)
        subprocess.run([*sim, "io", args.device, "screenshot", str(output / f"{label}.png")], check=True, timeout=15)

    def settings_rows():
        payload = read_ax()
        entries = json.loads(payload)
        app = next((row for row in entries if row.get("type") == "Application"), {})
        return (payload, entries, app.get("frame")) if app.get("AXLabel") == "Settings" else (payload, (), None)

    def send(*command):
        subprocess.run([*client, *map(str, command)], check=True, timeout=15)
        time.sleep(0.6)

    def settings_row(labels, *, scroll=False, switch=False, backtrack=False):
        attempts = 21 if backtrack else 10
        for attempt in range(attempts):
            try:
                payload, entries, screen = settings_rows()
            except (ValueError, subprocess.SubprocessError):
                time.sleep(0.5)
                continue
            if not screen:
                time.sleep(0.5)
                continue
            for row in entries:
                frame = row.get("frame")
                if row.get("AXLabel") not in labels or not frame or frame["height"] <= 0:
                    continue
                kind = row.get("type", "").lower()
                if kind in {"heading", "header", "navigationbar"}:
                    continue
                if switch and kind not in {"switch", "checkbox"}:
                    continue
                center = frame["y"] + frame["height"] / 2
                if screen["y"] + 65 < center < screen["y"] + screen["height"] - 25:
                    return row, payload
            if scroll and attempt + 1 < attempts:
                x = round(screen["x"] + screen["width"] / 2)
                top = round(screen["y"] + screen["height"] * 0.30)
                bottom = round(screen["y"] + screen["height"] * 0.79)
                start, end = (top, bottom) if backtrack and attempt >= attempts // 2 else (bottom, top)
                send("swipe", x, start, x, end, "--duration", "0.35")
            else:
                time.sleep(0.5)
        raise AssertionError(f"Settings could not locate {labels}")

    def tap(row, *, right_offset=None):
        frame = row["frame"]
        x = frame["x"] + (frame["width"] / 2 if right_offset is None else frame["width"] - right_offset)
        y = frame["y"] + frame["height"] / 2
        send("tap", round(x), round(y))

    def enable_full_keyboard_access():
        subprocess.run([*sim, "launch", args.device, "com.apple.Preferences", "-AppleLanguages", "(en)",
                        "-AppleLocale", "en_US"], check=True, timeout=60)
        tap(settings_row(("Accessibility",), scroll=True, backtrack=True)[0])
        tap(settings_row(("Keyboards & Typing", "Keyboards"), scroll=True)[0])
        title = ("Full Keyboard Access", "Full Keyboard Access, Off", "Full Keyboard Access, On")
        tap(settings_row(title, scroll=True)[0])

        def confirmed_on(row, payload):
            if str(row.get("AXValue")).lower() not in {"1", "on", "true"}:
                return False
            evidence("settings-fka-verified-on", payload)
            print("PASS: Full Keyboard Access switch verified On in Settings", flush=True)
            return True

        for offset in (8, 16, 25, 32):
            toggle, payload = settings_row(title, switch=True)
            if confirmed_on(toggle, payload):
                return
            tap(toggle, right_offset=offset)
        toggle, payload = settings_row(title, switch=True)
        if confirmed_on(toggle, payload):
            return

        # Match the Settings control used by the native Sheet and compact menu audits.
        frame = toggle["frame"]
        trailing = frame["x"] + frame["width"]
        y = round(frame["y"] + frame["height"] / 2)
        send("swipe", round(trailing - 29), y, round(trailing - 7), y, "--duration", "0.35")
        for _ in range(6):
            if confirmed_on(*settings_row(title, switch=True)):
                return
            time.sleep(0.5)
        raise AssertionError("Settings did not confirm Full Keyboard Access On")

    stage = "settings"
    try:
        enable_full_keyboard_access()
        stage = "popover-trigger-space"
        driver = Path(__file__).with_name("verify_popover_focus.py")
        subprocess.run([sys.executable, str(driver), "--trigger-space", "--device", args.device,
                        "--bundle", args.bundle, "--idb", args.idb, "--companion", args.companion,
                        "--focus-evidence", str(output / "focus")],
                       check=True, timeout=180)
    except (AssertionError, OSError, ValueError, subprocess.SubprocessError):
        try:
            evidence(f"{stage}-failure")
        except (OSError, subprocess.SubprocessError) as capture_error:
            print(f"Failure snapshot unavailable: {capture_error}", flush=True)
        raise


if __name__ == "__main__":
    main()
