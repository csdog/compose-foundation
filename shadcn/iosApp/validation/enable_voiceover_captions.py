"""Enable the iOS system VoiceOver caption panel on a fresh Simulator."""

import argparse
import json
from pathlib import Path
import subprocess
import time


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--idb", default="idb")
    args = parser.parse_args()
    client = [args.idb, "--companion", args.companion, "ui"]
    sim = ["xcrun", "simctl"]
    args.output.mkdir(parents=True, exist_ok=True)

    def screenshot(name):
        subprocess.run([*sim, "io", args.device, "screenshot", str(args.output / f"{name}.png")],
                       check=True, timeout=15)

    def row(names, *, direction="down", toggle=False):
        for _ in range(12):
            try:
                entries = json.loads(subprocess.check_output([*client, "describe-all", "--api", "ax"], timeout=12))
            except (subprocess.SubprocessError, ValueError):
                time.sleep(0.4)
                continue
            (args.output / "settings-last-ax.json").write_text(json.dumps(entries, indent=2) + "\n")
            screen = next((item.get("frame") for item in entries if item.get("type") == "Application"), None)
            if not screen:
                time.sleep(0.4)
                continue
            for item in entries:
                frame = item.get("frame")
                if item.get("AXLabel") not in names or not frame or frame["height"] <= 0:
                    continue
                if toggle and item.get("type", "").lower() not in ("switch", "checkbox"):
                    continue
                if 70 < frame["y"] + frame["height"] / 2 < screen["height"] - 30:
                    return item
            x = round(screen["width"] / 2)
            top, bottom = round(screen["height"] * 0.3), round(screen["height"] * 0.8)
            start, end = (bottom, top) if direction == "down" else (top, bottom)
            subprocess.run([*client, "swipe", str(x), str(start), str(x), str(end), "--duration", "0.35"],
                           check=True, timeout=15)
            time.sleep(0.4)
        raise RuntimeError(f"Settings could not locate {names}")

    def tap(frame, *, trailing_offset=None):
        x = frame["width"] / 2 if trailing_offset is None else frame["width"] - trailing_offset
        y = frame["y"] + frame["height"] / 2
        subprocess.run([*client, "tap", str(round(frame["x"] + x)), str(round(y))], check=True, timeout=15)
        time.sleep(0.55)

    def on(toggle):
        return str(toggle.get("AXValue")).lower() in ("1", "on", "true")

    try:
        subprocess.run([*sim, "launch", args.device, "com.apple.Preferences", "-AppleLanguages", "(en)",
                        "-AppleLocale", "en_US"], check=True, timeout=60)
        tap(row(("Accessibility",))["frame"])
        tap(row(("VoiceOver", "VoiceOver, Off", "VoiceOver, On"), direction="up")["frame"])
        caption_names = ("Caption Panel", "Caption Panel, Off", "Caption Panel, On")
        caption = row(caption_names, toggle=True)
        if not on(caption):
            tap(caption["frame"], trailing_offset=20)
        if not on(row(caption_names, toggle=True)):
            raise RuntimeError("Settings did not enable Caption Panel")
        screenshot("caption-panel-enabled")
        voice = row(("VoiceOver", "VoiceOver, Off", "VoiceOver, On"), direction="up", toggle=True)
        if not on(voice):
            tap(voice["frame"], trailing_offset=20)
        screenshot("voiceover-toggle-result")
    except (RuntimeError, subprocess.SubprocessError):
        try:
            screenshot("settings-setup-failed")
        except subprocess.SubprocessError:
            pass
        raise


if __name__ == "__main__":
    main()
