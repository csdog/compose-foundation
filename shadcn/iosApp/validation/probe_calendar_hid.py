"""Exercise Calendar on iPad using simulated USB keyboard events."""

import json
import os
from pathlib import Path
import subprocess
import sys
import time

from PIL import Image

client = [sys.argv[1], "--companion", "127.0.0.1:10882", "ui"]
device = sys.argv[2]
audit_bundle = "com.toutiaoyan.compose.foundation.audit"
combined_flags = ("--fka-calendar-combined-routing", "--fka-calendar-native-grid")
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
    set_full_keyboard_access(True)
    capture("settings-enabled.png")
    print("Enabled Full Keyboard Access in iPad Settings", flush=True)


def set_full_keyboard_access(enables):
    options = {"Full Keyboard Access", "Full Keyboard Access, Off", "Full Keyboard Access, On"}
    wanted = {"1", "on", "true"} if enables else {"0", "off", "false"}
    time.sleep(1.6)
    for offset in (32, 26, 36):
        toggle = choose(options, switch=True)
        if str(toggle.get("AXValue")).lower() in wanted:
            break
        frame = toggle["frame"]
        x = round(frame["x"] + frame["width"] - offset)
        y = round(frame["y"] + frame["height"] / 2)
        subprocess.run([*client, "tap", str(x), str(y), "--duration", "0.12"], check=True, timeout=15)
        time.sleep(2)
    toggle = choose(options, switch=True)
    capture("settings-after-toggle.png" if enables else "settings-disabled.png")
    assert str(toggle.get("AXValue")).lower() in wanted, toggle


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
    output = subprocess.check_output(["xcrun", "simctl", "launch", "--terminate-running-process", device,
                                     audit_bundle, *arguments,
                                     "-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
                                    timeout=50, text=True).strip()
    print(output, flush=True)
    assert wait_for(label, timeout=90), labels()
    return output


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


def focus_highlight(name, target):
    path = screenshots / f"{name}.png"
    if not path.exists():
        return None
    elements = json.loads(path.with_suffix(".json").read_text(encoding="utf-8"))
    frame = next((item.get("frame") for item in elements if item.get("AXLabel") == target), None)
    if not frame or min(frame["width"], frame["height"]) <= 0:
        return False
    app = next(item["frame"] for item in elements if item.get("type") == "Application")
    with Image.open(path) as screenshot:
        image = screenshot.convert("RGB")
        scale = image.width / app["width"]
        x, y, width, height = (round(frame[key] * scale) for key in ("x", "y", "width", "height"))
        inside = image.crop((x, y, x + width, y + height))
        if sum(pixel == (217, 237, 255) for pixel in inside.getdata()) >= 20:
            return True  # SwiftUI's FKA fill in the light simulator fixture.
        margin = round(5 * scale)
        for edge in (y, y + height):
            band = image.crop((x, edge - margin, x + width, edge + margin))
            pixels = list(band.getdata())
            if any(pixels[row:row + width].count((0, 136, 255)) > width / 2
                   for row in range(0, len(pixels), width)):
                return True  # UIKit has a blue border; button text alone cannot span this edge.
    return False


def probe_calendar(name, *arguments, plain_control=False, ui_kit_target=None):
    found_focus = False
    for key_name, code in (("space", 44), ("return", 40), ("right", 79)):
        launch("Selected: 2025-01-31", "--fka-calendar-toggle-date", *arguments)
        initial_step = f"{name}-{key_name}-launch"
        initial = snapshot(initial_step)
        focus_on_trial = False
        for tabs in range(0 if ui_kit_target is not None else 1, 4):
            if tabs:
                key(43)
                step = f"{name}-{key_name}-tab-{tabs:02}"
                before = calendar_routing(snapshot(step))
            else:
                step = initial_step
                before = calendar_routing(initial)
            if ui_kit_target is not None:
                highlighted = focus_highlight(step, ui_kit_target)
                print(f"INPUT {name} Tab {tabs:02} before {key_name}: UIKit ring={highlighted}", flush=True)
                if highlighted is False:
                    continue
                focus_on_trial |= highlighted is True
            key(code)
            current = snapshot(f"{step}-after")
            after = calendar_routing(current)
            print(f"INPUT {name} Tab {tabs:02}, {key_name}: before={before} after={after}", flush=True)
            if focus_on_trial or before != after or "February 1, 2025" in current:
                break
        found_focus |= focus_on_trial
        if ui_kit_target is not None and not found_focus:
            print(f"INPUT {name}: no verified UIKit focus at launch or after three Tab stops", flush=True)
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
    if ui_kit_target is not None:
        if ui_kit_target in labels():
            tap(choose({ui_kit_target}))
            touched_ui_kit = calendar_routing(snapshot(f"{name}-uikit-touch"))
            assert int(touched_ui_kit["touch"]) == int(touched["touch"]) + 1, touched_ui_kit
            assert touched_ui_kit["selection"] == touched["selection"], touched_ui_kit
        else:
            print(f"INPUT {name}: UIKit touch control not exposed in the accessibility tree", flush=True)
    print(f"INPUT {name}: touch confirmed activation telemetry", flush=True)
    return found_focus


def probe_combined_ordinary(name, previous, date_label, expected_date, *, ui_kit_day=False):
    before = calendar_routing(snapshot(f"{name}-before"))
    key(79)
    target = f"UIKit grid control, {date_label}" if ui_kit_day else date_label
    assert wait_for(target), labels()
    arrow = calendar_routing(snapshot(f"{name}-right"))
    assert arrow["cursor"] == expected_date and arrow["selection"] == previous, arrow
    assert int(arrow["keys"]) == int(before["keys"]) + 1 and arrow["key"] == "right", arrow
    assert arrow["date"] == before["date"], arrow
    key(40)
    assert wait_for(f"Selected: {expected_date}"), labels()
    commit = calendar_routing(snapshot(f"{name}-return"))
    assert int(commit["date"]) == int(before["date"]) + 1 and commit["day"] == expected_date, commit
    assert int(commit["keys"]) == int(arrow["keys"]) + 1 and commit["key"] == "return", commit
    assert commit["primary"] == before["primary"] and commit["uiax"] == before["uiax"], commit
    print(f"INPUT {name}: right moved cursor without selection; Return activated once: {commit}", flush=True)


def resume_combined(process, expected):
    try:
        output = subprocess.check_output(["xcrun", "simctl", "launch", device, audit_bundle],
                                         timeout=35, text=True).strip()
    except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
        print(f"INPUT combined routing: could not resume the existing app: {error}", flush=True)
        return False
    resumed = output == process and wait_for(expected, timeout=10)
    print(f"INPUT combined routing: same process and state restored={resumed}", flush=True)
    return resumed


def probe_combined_fka(month_day, date):
    target = f"UIKit grid control, {month_day}"
    for tabs in range(5):
        if tabs:
            key(43)
        step = f"combined-fka-tab-{tabs:02}"
        before = calendar_routing(snapshot(step))
        if focus_highlight(step, target) is not True:
            continue
        key(44)
        after = calendar_routing(snapshot(f"{step}-space"))
        for counter in ("date", "primary", "touch", "uiax"):
            assert int(after[counter]) == int(before[counter]) + 1, (counter, before, after)
        assert before["keys"] == after["keys"] and after["day"] == date, (before, after)
        assert date in before["selection"].split(",") and date not in after["selection"].split(","), after
        print(f"INPUT combined FKA: system-focused UIKit button activated the date once: {after}", flush=True)
        return
    raise AssertionError(f"Did not verify Full Keyboard Access focus on {target}")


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

mode = os.environ.get("CALENDAR_ROUTING_PROBE", "combined")
if mode == "combined":
    combined_process = launch("Selected: 2025-01-31", *combined_flags)
    probe_combined_ordinary("combined-ordinary", "2025-01-31", "February 1, 2025", "2025-02-01", ui_kit_day=True)

enable_full_keyboard_access()
if mode == "combined":
    same_process = resume_combined(combined_process, "Selected: 2025-02-01")
    if same_process:
        probe_combined_fka("February 1, 2025", "2025-02-01")
        try:
            subprocess.run(["xcrun", "simctl", "launch", device, "com.apple.Preferences"], check=True, timeout=35)
            set_full_keyboard_access(False)
        except (AssertionError, subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
            print(f"INPUT combined routing: could not verify switching FKA off again: {error}", flush=True)
        else:
            if resume_combined(combined_process, "Selected: 2025-01-31"):
                probe_combined_ordinary("combined-ordinary-restored", "2025-01-31", "February 2, 2025", "2025-02-02")
    else:
        print("INPUT combined routing: FKA trial uses an independent app launch", flush=True)
        launch("Selected: 2025-01-31", *combined_flags)
        probe_combined_fka("January 31, 2025", "2025-01-31")

if mode != "combined":
    assert probe("uikit", "UIKit result: none", lambda current: selected("UIKit result: ", current),
                 "--fka-native-control"), "The UIKit control must receive focus and activation"
    for name, arguments in (
        ("swiftui-plain", ("--fka-swiftui-control",)),
        ("swiftui-scroll", ("--fka-swiftui-control", "--fka-scroll")),
    ):
        probe(name, "SwiftUI result: none", lambda current: selected("SwiftUI result: ", current), *arguments)
if mode == "swiftui":
    probe_calendar("calendar-roving")
    probe_calendar("calendar-roving-stock", "--fka-calendar-roving-stock-button", plain_control=True)
    probe_calendar("calendar-roving-accessibility", "--fka-calendar-roving-accessibility-target")
elif mode == "uikit":
    grid_target = "UIKit grid control, January 31, 2025"
    native_focus = probe_calendar("calendar-uikit-native", "--fka-calendar-uikit-grid-button",
                                  "--fka-calendar-native-grid", ui_kit_target=grid_target)
    wrapped_focus = probe_calendar("calendar-uikit-roving", "--fka-calendar-uikit-grid-button",
                                   ui_kit_target=grid_target)
    if not (native_focus or wrapped_focus):
        probe_calendar("calendar-uikit-outside", "--fka-calendar-uikit-outside-grid", "--fka-calendar-native-grid",
                       ui_kit_target="UIKit control outside grid")
