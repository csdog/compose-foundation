"""Exercise Calendar on iPad using simulated USB keyboard events."""

import json
import os
from pathlib import Path
import subprocess
import sys
import time

client = [sys.argv[1], "--companion", "127.0.0.1:10882", "ui"]
device = sys.argv[2]
screenshots = Path(os.environ["RUNNER_TEMP"]) / "calendar-hid"
screenshots.mkdir(exist_ok=True)


def rows(attempts=3):
    for attempt in range(attempts):
        try:
            output = subprocess.check_output([*client, "describe-all", "--api", "ax"], timeout=25)
            return json.loads(output)
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
            if attempt + 1 == attempts:
                raise
            print(f"Retrying simulator accessibility read ({attempt + 2}/{attempts})", flush=True)
            time.sleep(1)


def labels(attempts=3):
    return {item["AXLabel"] for item in rows(attempts) if item.get("AXLabel")}


def choose(names, scroll=False, switch=False, x_fraction=0.72):
    for _ in range(7):
        elements = rows()
        for row in elements:
            if row.get("AXLabel") not in names or not row.get("frame"):
                continue
            if switch and str(row.get("type", "")).lower() not in {"switch", "checkbox"}:
                continue
            frame = row["frame"]
            if frame["width"] > 0 and frame["height"] > 0:
                return row
        if scroll:
            app = next(row["frame"] for row in elements if row.get("type") == "Application")
            x = round(app["width"] * x_fraction)
            subprocess.run([*client, "swipe", str(x), str(round(app["height"] * 0.74)),
                            str(x), str(round(app["height"] * 0.31)), "--duration", "0.45"],
                           check=True, timeout=15)
        time.sleep(0.7)
    raise AssertionError(f"Could not locate {names}: {[(x.get('AXLabel'), x.get('type'), x.get('AXValue')) for x in rows()]}")


def tap(row):
    frame = row["frame"]
    x = round(frame["x"] + frame["width"] / 2)
    y = round(frame["y"] + frame["height"] / 2)
    subprocess.run([*client, "tap", str(x), str(y)], check=True, timeout=15)
    time.sleep(0.6)


def enable_full_keyboard_access():
    subprocess.run(["xcrun", "simctl", "launch", device, "com.apple.Preferences"], check=True, timeout=50)
    assert wait_for("Sidebar", timeout=90) or "Accessibility" in labels(), labels()
    capture("settings-initial.png")
    if "Accessibility" in labels():
        tap(choose({"Accessibility"}))
    else:
        # The simulator AX tree exposes the detail pane but omits the visible sidebar rows.
        app = next(row["frame"] for row in rows() if row.get("type") == "Application")
        x = round(app["width"] * 0.16)
        # The first-run Apple Intelligence row shifts the sidebar entry below General.
        for fraction in (0.364, 0.314):
            y = round(app["height"] * fraction)
            subprocess.run([*client, "tap", str(x), str(y), "--duration", "0.15"], check=True, timeout=15)
            if wait_for("Accessibility", timeout=3):
                break
    if not wait_for("Accessibility", timeout=8):
        capture("settings-accessibility.png")
        raise AssertionError(f"Settings sidebar did not open Accessibility: {sorted(labels())}")
    tap(choose({"Keyboards & Typing", "Keyboards"}, scroll=True))
    tap(choose({"Full Keyboard Access", "Full Keyboard Access, Off", "Full Keyboard Access, On"}))
    capture("settings-full-keyboard-access.png")
    options = {"Full Keyboard Access", "Full Keyboard Access, Off", "Full Keyboard Access, On"}
    time.sleep(1.6)
    for offset in (32, 26, 36):
        toggle = choose(options, switch=True)
        if str(toggle.get("AXValue")).lower() in {"1", "on", "true"}:
            break
        frame = toggle["frame"]
        x = round(frame["x"] + frame["width"] - offset)
        y = round(frame["y"] + frame["height"] / 2)
        subprocess.run([*client, "tap", str(x), str(y), "--duration", "0.12"], check=True, timeout=15)
        time.sleep(2)
    enabled = choose(options, switch=True)
    capture("settings-after-toggle.png")
    assert str(enabled.get("AXValue")).lower() in {"1", "on", "true"}, enabled
    capture("settings-enabled.png")
    print("Enabled Full Keyboard Access in iPad Settings", flush=True)


def wait_for(label, timeout=6):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            if label in labels(attempts=1):
                return True
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
            pass
        time.sleep(0.35)
    return False


def key(code):
    subprocess.run([*client, "key", str(code), "--duration", "0.14"], check=True, timeout=30)
    time.sleep(0.35)


def capture(name):
    path = screenshots / name
    command = ["xcrun", "simctl", "io", device, "screenshot", str(path)]
    for attempt in range(2):
        try:
            subprocess.run(command, check=True, timeout=35)
            return
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
            path.unlink(missing_ok=True)
            message = f"{name}: screenshot attempt {attempt + 1}/2 failed: {error}"
            print(message, flush=True)
    with (screenshots / "missing-screenshots.txt").open("a", encoding="utf-8") as failures:
        failures.write(message + "\n")


def snapshot(name):
    capture(f"{name}.png")
    elements = rows()
    (screenshots / f"{name}.json").write_text(json.dumps(elements, indent=2) + "\n", encoding="utf-8")
    return {element["AXLabel"] for element in elements if element.get("AXLabel")}


def launch(label, *arguments):
    subprocess.run(["xcrun", "simctl", "launch", "--terminate-running-process", device,
                    "com.toutiaoyan.compose.foundation.audit", *arguments,
                    "-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
                   check=True, timeout=50)
    assert wait_for(label, timeout=90), labels()


def probe(name, initial, accepted, *arguments):
    launch(initial, *arguments)
    for tabs in range(8):
        snapshot(f"{name}-tab-{tabs:02}")
        key(44)  # Space performs the current Full Keyboard Access action.
        current = labels()
        destination = accepted(current)
        if destination is not None:
            print(f"INPUT {name}: activated after {tabs} Tab events: {destination}", flush=True)
            capture(f"{name}-activated.png")
            return True
        key(43)  # Tab moves Full Keyboard Access focus.
    print(f"INPUT {name}: no activation after eight attempts; labels={sorted(current)}", flush=True)
    capture(f"{name}-last.png")
    return False


def selected(prefix, current):
    return next((label for label in current if label.startswith(prefix) and label != f"{prefix}none"), None)


def calendar_routing(current):
    marker = next(label for label in current if label.startswith("Calendar routing: "))
    return dict(field.split("=", 1) for field in marker.removeprefix("Calendar routing: ").split())


def probe_calendar(name, *arguments, plain_control=False):
    for key_name, code in (("space", 44), ("return", 40), ("right", 79)):
        launch("Selected: 2025-01-31", "--fka-calendar-toggle-date", *arguments)
        snapshot(f"{name}-{key_name}-launch")
        for tabs in range(1, 4):
            key(43)  # The baseline roving cell received the FKA highlight on Tab 1.
            step = f"{name}-{key_name}-tab-{tabs:02}"
            before = calendar_routing(snapshot(step))
            key(code)
            current = snapshot(f"{step}-after")
            after = calendar_routing(current)
            print(f"INPUT {name} Tab {tabs:02}, {key_name}: before={before} after={after}", flush=True)
            if before != after or "February 1, 2025" in current:
                break

    # Positive touch controls establish that an unchanged keyboard count isn't broken telemetry.
    # Relaunch to restore January, because FKA might have activated the next-month header.
    launch("Selected: 2025-01-31", "--fka-calendar-toggle-date", *arguments)
    before = calendar_routing(labels())
    tap(choose({"January 21, 2025"}))
    touched = calendar_routing(snapshot(f"{name}-date-touch"))
    assert int(touched["date"]) == int(before["date"]) + 1 and touched["day"] == "2025-01-21", touched
    if plain_control:
        tap(choose({"Plain grid control, January 31, 2025"}))
        touched_plain = calendar_routing(snapshot(f"{name}-plain-touch"))
        assert int(touched_plain["plain"]) == int(before["plain"]) + 1, touched_plain
        assert touched_plain["selection"] == touched["selection"], touched_plain
    print(f"INPUT {name}: touch confirmed activation telemetry", flush=True)


launch("Selected: 2025-01-31", "--fka-calendar-no-preferred-focus")
key(79)
for _ in range(4):
    if wait_for("February 1, 2025", timeout=2):
        break
    key(43)
    key(79)
else:
    print("INPUT ordinary-no-preferred-focus: right did not enter February", flush=True)
if "February 1, 2025" in labels():
    assert "Selected: 2025-01-31" in labels()
    capture("calendar-ordinary-no-preference-arrow.png")
    key(40)
    assert wait_for("Selected: 2025-02-01")
    print("INPUT ordinary-no-preferred-focus: arrow moved independently; Return selected February 1", flush=True)

enable_full_keyboard_access()
assert probe("uikit", "UIKit result: none", lambda current: selected("UIKit result: ", current),
             "--fka-native-control"), "The UIKit control must receive focus and activation"
for name, arguments in (
    ("swiftui-plain", ("--fka-swiftui-control",)),
    ("swiftui-scroll", ("--fka-swiftui-control", "--fka-scroll")),
):
    probe(name, "SwiftUI result: none", lambda current: selected("SwiftUI result: ", current), *arguments)
probe_calendar("calendar-roving")
probe_calendar("calendar-roving-stock", "--fka-calendar-roving-stock-button", plain_control=True)
probe_calendar("calendar-roving-accessibility", "--fka-calendar-roving-accessibility-target")
