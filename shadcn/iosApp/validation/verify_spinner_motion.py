"""Verify the Nova Spinner in actual simulator screenshots."""

import argparse
import json
from pathlib import Path
import subprocess
import time

from PIL import Image


BUNDLE = "com.toutiaoyan.compose.foundation.audit"


def ring_mask(path):
    with Image.open(path) as source:
        width, height = source.size
        center = source.convert("RGB").crop((width // 4, height // 4, width * 3 // 4, height * 3 // 4))
        return frozenset(index for index, (r, g, b) in enumerate(center.getdata()) if min(r, b) - g > 89)


def check_frames(masks, expected):
    first = masks[0]
    distinct = len(set(masks))
    displacement = max(len(first ^ mask) for mask in masks)
    if expected == "hidden":
        if any(masks):
            raise ValueError("The Spinner was visible on the blank tab")
    elif min(map(len, masks)) < 20:
        raise ValueError("The Spinner ring was missing")
    elif expected == "rotating" and (distinct < 3 or displacement < len(first) / 3):
        raise ValueError("The rendered Spinner did not rotate")
    elif expected == "static" and distinct != 1:
        raise ValueError("The rendered Spinner changed with system Reduce Motion on")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("device")
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)

    def simctl(*command, **options):
        options.setdefault("timeout", 35)
        options.setdefault("check", True)
        return subprocess.run(["xcrun", "simctl", command[0], args.device, *command[1:]], **options)

    container = simctl("get_app_container", BUNDLE, "data", capture_output=True, text=True).stdout.strip()
    documents = Path(container) / "Documents"
    documents.mkdir(exist_ok=True)
    state_file = documents / "spinner-state.json"
    command_file = documents / "spinner-command"

    def wait_state(predicate):
        until = time.monotonic() + 25
        state = {}
        while time.monotonic() < until:
            if state_file.is_file():
                state = json.loads(state_file.read_text())
                if predicate(state):
                    return state
            time.sleep(0.1)
        raise RuntimeError(f"Timed out waiting for the Spinner lifecycle. Last state was {state}")

    def screenshot(path):
        simctl("io", "screenshot", str(path))

    def launch(mode, reduced):
        setting = "YES" if reduced else "NO"
        simctl("terminate", BUNDLE, check=False, capture_output=True)
        simctl("spawn", "defaults", "write", "com.apple.Accessibility", "ReduceMotionEnabled", "-bool", setting)
        for attempt in (1, 2):
            state_file.unlink(missing_ok=True)
            command_file.unlink(missing_ok=True)
            simctl("launch", "--terminate-running-process", BUNDLE)
            state = wait_state(lambda state: state["appearances"])
            (args.output / f"{mode}-settings-{attempt}.json").write_text(json.dumps(state, indent=2) + "\n")
            screenshot(args.output / f"{mode}-settings-{attempt}.png")
            if state["uiKitReduceMotion"] == state["swiftUIReduceMotion"] == reduced:
                print(f"System Reduce Motion observed in UIKit and SwiftUI: {setting}", flush=True)
                return state
            if attempt == 1:
                # Retry after a reboot in case the running simulator cached the preference.
                print(f"Rebooting the disposable simulator after setting mismatch: {state}", flush=True)
                simctl("shutdown", timeout=75)
                simctl("boot")
                simctl("bootstatus", "-b", timeout=180)
        raise RuntimeError(f"Requested Reduce Motion {setting}; UIKit and SwiftUI reported {state}")

    def tab(command, predicate):
        temporary = command_file.with_suffix(".tmp")
        temporary.write_text(command)
        temporary.replace(command_file)
        return wait_state(predicate)

    def observe(phase, state, expected, count=12):
        directory = args.output / phase
        directory.mkdir()
        (directory / "state.json").write_text(json.dumps(state, indent=2) + "\n")
        time.sleep(0.35)
        start = time.monotonic()
        times, masks = [], []
        for index in range(count):
            path = directory / f"{index:02d}.png"
            screenshot(path)
            times.append(round((time.monotonic() - start) * 1000, 3))
            masks.append(ring_mask(path))
            time.sleep(0.12)
        metrics = {
            "screenshot_completed_ms": times,
            "ring_pixels": list(map(len, masks)),
            "distinct_masks": len(set(masks)),
            "maximum_changed_pixels": max(len(masks[0] ^ mask) for mask in masks),
        }
        (directory / "metrics.json").write_text(json.dumps(metrics, indent=2) + "\n")
        try:
            check_frames(masks, expected)
        except ValueError as error:
            raise ValueError(f"{phase}: {error}. Sample metrics: {metrics}") from error
        print(f"PASS: {phase} Spinner is {expected}; {metrics['distinct_masks']} distinct masks", flush=True)

    initial = launch("normal", reduced=False)
    identity, = initial["appearances"]
    observe("initial", initial, "rotating")
    hidden = tab("hide", lambda state: state["disappearances"] == 1)
    observe("hidden", hidden, "hidden", count=2)
    reappeared = tab("show", lambda state: len(state["appearances"]) == 2)
    if reappeared["appearances"] != [identity, identity]:
        raise RuntimeError(f"The TabView recreated the Spinner view. Appearance identities: {reappeared['appearances']}")
    observe("reappeared", reappeared, "rotating")
    reduced = launch("reduced", reduced=True)
    observe("reduce-motion", reduced, "static")


if __name__ == "__main__":
    main()
