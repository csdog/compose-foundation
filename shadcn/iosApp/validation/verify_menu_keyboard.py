"""Exercise touch entry and keyboard entry separately with USB HID on an iOS simulator."""

import argparse
import json
import os
from pathlib import Path
import subprocess
import time


def has_focus_highlight(image, frame, screen):
    """Find the default blue system outline at the AX frame edges."""
    x_scale = image.width / screen["width"]
    y_scale = image.height / screen["height"]
    left = round((frame["x"] + frame["width"] / 4) * x_scale)
    right = round((frame["x"] + frame["width"] * 3 / 4) * x_scale)
    if right <= left:
        return False
    for edge in (frame["y"], frame["y"] + frame["height"]):
        top = max(0, round((edge - 8) * y_scale))
        bottom = min(image.height, round((edge + 8) * y_scale))
        if top >= bottom:
            continue
        pixels = image.crop((left, top, right, bottom)).getdata()
        blue_pixels = sum(red <= 105 and blue >= 190 and blue - green >= 45 for red, green, blue in pixels)
        if blue_pixels >= (right - left) * y_scale:
            return True
    return False


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    parser.add_argument("--size-class", choices=("compact", "regular"))
    parser.add_argument("--full-keyboard-access", action="store_true")
    args = parser.parse_args()
    if args.full_keyboard_access and args.size_class != "compact":
        parser.error("--full-keyboard-access requires --size-class compact")
    client = [args.idb, "--companion", args.companion]
    trace_root = Path(os.environ.get("RUNNER_TEMP", "build/shadcn-audit")) / "menu-hid"
    trace_folder = trace_root
    trace_step = 0

    def read_rows():
        return json.loads(
            subprocess.check_output([*client, "ui", "describe-all", "--api", "ax"], timeout=10)
        )

    def read_elements():
        return {row["AXLabel"]: row for row in read_rows() if row.get("AXLabel")}

    def expect(*labels, absent=()):
        for _ in range(12):
            elements = read_elements()
            if set(labels) <= elements.keys() and set(absent).isdisjoint(elements):
                return elements
            time.sleep(0.2)
        raise AssertionError(f"Expected {labels} with {absent} absent, got {tuple(elements)}")

    def trace(action):
        nonlocal trace_step
        trace_step += 1
        name = f"{trace_step:02d}-{action}"
        screenshot = trace_folder / f"{name}.png"
        print(f"TRACE {trace_folder.name}/{name}", flush=True)
        try:
            subprocess.run(
                ["xcrun", "simctl", "io", args.device, "screenshot", str(screenshot)],
                check=True,
                timeout=15,
            )
        except (OSError, subprocess.SubprocessError) as error:
            print(f"Could not record screenshot: {error}", flush=True)
        try:
            rows = read_rows()
            (trace_folder / f"{name}.json").write_text(json.dumps(rows, indent=2), encoding="utf-8")
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            print(f"Could not record accessibility tree: {error}", flush=True)
        return screenshot

    def tap(label):
        frame = expect(label)[label]["frame"]
        x = round(frame["x"] + frame["width"] / 2)
        y = round(frame["y"] + frame["height"] / 2)
        subprocess.run([*client, "ui", "tap", str(x), str(y)], check=True, timeout=10)
        time.sleep(0.45)
        trace(f"tap-{label.lower()}")

    def press(key):
        subprocess.run([*client, "ui", "key", str(key), "--duration", "0.14"], check=True, timeout=10)
        time.sleep(0.3)
        return trace(f"hid-{key}")

    def settings_row(names, *, scroll=False, switch=False):
        for _ in range(10):
            try:
                rows = read_rows()
            except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
                time.sleep(0.5)
                continue
            screen = next((row["frame"] for row in rows if row.get("type") == "Application"), None)
            if not screen:
                time.sleep(0.5)
                continue
            for row in rows:
                frame = row.get("frame")
                if row.get("AXLabel") not in names or not frame or frame["height"] <= 0:
                    continue
                if switch and row.get("type", "").lower() not in ("switch", "checkbox"):
                    continue
                center_y = frame["y"] + frame["height"] / 2
                if 65 < center_y < screen["height"] - 25:
                    return row
            if scroll:
                x = round(screen["width"] / 2)
                top = round(screen["height"] * 0.30)
                bottom = round(screen["height"] * 0.79)
                subprocess.run(
                    [*client, "ui", "swipe", str(x), str(bottom), str(x), str(top), "--duration", "0.35"],
                    check=True, timeout=15,
                )
                trace("settings-scroll")
            time.sleep(0.5)
        raise AssertionError(f"Settings could not locate {names}")

    def tap_settings(row, *, offset=None):
        frame = row["frame"]
        x = frame["x"] + (frame["width"] / 2 if offset is None else frame["width"] - offset)
        y = frame["y"] + frame["height"] / 2
        subprocess.run([*client, "ui", "tap", str(round(x)), str(round(y))], check=True, timeout=15)
        time.sleep(0.6)
        trace("settings-tap")

    def enable_full_keyboard_access():
        subprocess.run(
            ["xcrun", "simctl", "launch", args.device, "com.apple.Preferences",
             "-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
            check=True, timeout=60,
        )
        tap_settings(settings_row(("Accessibility",), scroll=True))
        tap_settings(settings_row(("Keyboards & Typing", "Keyboards"), scroll=True))
        title = ("Full Keyboard Access", "Full Keyboard Access, Off", "Full Keyboard Access, On")
        tap_settings(settings_row(title, scroll=True))
        for offset in (32, 25, 0):
            toggle = settings_row(title, switch=True)
            if str(toggle.get("AXValue")).lower() in ("1", "on", "true"):
                trace("settings-fka-verified-on")
                print("SETUP: Full Keyboard Access verified On in Settings", flush=True)
                return
            if offset:
                tap_settings(toggle, offset=offset)
        raise AssertionError(f"Full Keyboard Access switch did not turn On: {toggle}")

    def highlighted_labels(screenshot, labels):
        from PIL import Image

        elements = read_elements()
        screen = next((row["frame"] for row in elements.values() if row.get("type") == "Application"), None)
        if not screen:
            raise AssertionError("Screen dimensions unavailable in the accessibility trace")
        with Image.open(screenshot) as image:
            rgb = image.convert("RGB")
            return [
                label for label in labels
                if label in elements and elements[label].get("frame")
                and has_focus_highlight(rgb, elements[label]["frame"], screen)
            ]

    def launch(trigger, direction):
        mode = {
            "File": "--menus-menubar-only",
            "Project": "--menus-navigation-only",
            "USB input": "--menus-keyboard-control",
        }[trigger]
        result = "HID input: none" if trigger == "USB input" else "Result: No action"
        direction_args = ["--menus-rtl"] if direction == "RTL" else []
        subprocess.run(
            ["xcrun", "simctl", "launch", "--terminate-running-process", args.device, args.bundle,
             "--menus-interaction", mode, *direction_args, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
            check=True,
            timeout=60,
        )
        layouts = (args.size_class,) if args.size_class else ("compact", "regular")
        deadline = time.monotonic() + 60
        readiness = "accessibility service unavailable"
        while time.monotonic() < deadline:
            try:
                elements = read_elements()
                if {trigger, result} <= elements.keys():
                    for layout in layouts:
                        if f"Layout: {layout}" in elements:
                            trace("launch")
                            return layout
                readiness = tuple(elements)
            except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
                readiness = type(error).__name__
            time.sleep(0.5)
        raise AssertionError(f"Menu audit did not become accessible: {readiness}")

    def open_with_keyboard(trigger, *rows):
        press(43)  # Tab enters the only trigger bar in this fixture.
        press(74)  # Home chooses its first enabled trigger.
        expect(trigger, "Result: No action", absent=rows)
        press(40)  # Return proves which trigger had keyboard focus.
        expect(*rows)

    def expect_file_panel():
        rows = expect("New file", "Locked file", "Save file")
        assert not rows["Locked file"]["enabled"], "Locked file must remain disabled"

    def check_touch_entry(layout):
        tap("File")
        expect_file_panel()
        press(81)  # One Down enters the regular popover or moves past entry in the compact sheet.
        press(40)
        result = "New file" if layout == "regular" else "Save file"
        expect(f"Result: {result}", absent=("New file", "Locked file", "Save file"))

    def check_keyboard_entry(_layout):
        open_with_keyboard("File", "New file", "Locked file", "Save file")
        expect_file_panel()
        press(40)  # Activate immediately, proving the first item already has focus.
        expect("Result: New file", absent=("New file", "Save file"))

    def check_keyboard_menubar(_layout, forward):
        assert not expect("Restricted menu")["Restricted menu"]["enabled"], "Restricted menu must remain disabled"
        open_with_keyboard("File", "New file", "Locked file", "Save file")
        expect_file_panel()
        # Base UI can focus disabled items in this menu. The SwiftUI contract skips them.
        press(81)
        press(40)
        expect("Result: Save file", absent=("New file", "Locked file", "Save file"))

        press(40)  # Reopen File from the trigger restored by activation.
        expect("New file")
        press(forward)  # Skip the disabled Restricted menu group.
        expect("Copy", "Paste")
        press(41)
        expect("Result: Save file", "Edit", absent=("Copy", "Paste"))
        press(81)  # Down must reopen Edit from the trigger restored by Escape.
        expect("Copy", "Paste", absent=("New file",))
        press(40)
        expect("Result: Copy", "Edit", absent=("Copy", "Paste"))

    def check_navigation_entry(_layout):
        open_with_keyboard("Project", "Overview", "Settings")
        press(40)
        expect("Result: Overview", "Project", absent=("Overview", "Settings"))

    def check_mixed_navigation(_layout, forward, backward):
        assert not expect("Restricted link")["Restricted link"]["enabled"], "Restricted link must remain disabled"
        open_with_keyboard("Project", "Overview", "Settings")
        press(forward)  # Move from the open group past the disabled link to Docs.
        expect("Docs", "Result: No action", absent=("Overview", "Settings"))
        for key in (82, 81, 44):  # Up, Down and Space keep Docs focused without activating it.
            press(key)
            expect("Docs", "Result: No action", absent=("Overview", "Settings", "User guide"))
        press(40)
        expect("Result: Docs 1")
        press(forward)
        press(81)
        expect("User guide")
        press(41)
        expect("Result: Docs 1", "Resources", absent=("User guide",))
        press(81)  # Down must reopen Resources from its restored trigger.
        expect("User guide", absent=("Overview",))
        press(40)
        expect("Result: User guide", "Resources", absent=("User guide",))
        press(backward)  # Selection also returns focus to Resources.
        press(40)
        expect("Result: Docs 2")
        tap("Docs")
        expect("Result: Docs 3")

    def check_arrow_entry(_layout, first_item, *other_items):
        press(81)  # No touch, Tab, or Home before the first directional key.
        rows = (first_item, *other_items)
        opened_by_down = first_item in read_elements()
        print(f"Cold Down {'opened the menu' if opened_by_down else 'left the menu closed'}", flush=True)
        press(40)
        if opened_by_down:
            expect(f"Result: {first_item}", absent=rows)
        else:
            expect(*rows)

    def check_hid_delivery(_layout):
        tap("USB input")
        press(30)  # USB HID Keyboard 1. A digit avoids platform capitalization rules.
        expect("HID input: 1")

    def check_fka_entry(_layout, trigger, rows, activation):
        for _ in range(6):
            if highlighted_labels(press(43), (trigger,)):
                break
        else:
            raise AssertionError(f"Tab did not visibly focus {trigger}")
        print(f"FOCUS: Tab highlighted {trigger}", flush=True)
        expect(trigger, "Result: No action", absent=rows)
        press(activation)
        expect(*rows)
        initial_focus = highlighted_labels(trace("menu-open"), rows)
        print(f"FOCUS: on menu open {initial_focus or 'not confirmed'}", flush=True)
        if not initial_focus:
            initial_focus = highlighted_labels(press(43), rows)
            print(f"FOCUS: after one panel Tab {initial_focus or 'not confirmed'}", flush=True)
        assert initial_focus, "No visible focus on a menu action after opening and one Tab"
        after_down = highlighted_labels(press(81), rows)
        expect(*rows)
        print(
            f"FOCUS: after Down {after_down or 'not confirmed'}. System routing is not inferred from the screenshot.",
            flush=True,
        )

    if args.full_keyboard_access:
        trace_folder = trace_root / "fka-settings"
        trace_folder.mkdir(parents=True, exist_ok=True)
        try:
            enable_full_keyboard_access()
        except (AssertionError, KeyError, OSError, ValueError, subprocess.SubprocessError) as error:
            trace("settings-setup-failure")
            raise AssertionError("Full Keyboard Access setup could not be verified. Menu checks did not run.") from error

    failures = []
    for direction, forward, backward in (("LTR", 79, 80), ("RTL", 80, 79)):
        cases = (
            ("menubar-touch-entry", "File", check_touch_entry, ()),
            ("menubar-keyboard-entry", "File", check_keyboard_entry, ()),
            ("menubar-keyboard-navigation", "File", check_keyboard_menubar, (forward,)),
            ("navigation-keyboard-entry", "Project", check_navigation_entry, ()),
            ("navigation-keyboard-mixed", "Project", check_mixed_navigation, (forward, backward)),
            ("menubar-cold-down", "File", check_arrow_entry, ("New file", "Locked file", "Save file")),
            ("navigation-cold-down", "Project", check_arrow_entry, ("Overview", "Settings")),
        )
        if direction == "RTL":
            cases += (("hid-text-control", "USB input", check_hid_delivery, ()),)
        if args.full_keyboard_access:
            cases = tuple(
                (f"fka-{trigger.lower()}-{key_name}", trigger, check_fka_entry, (trigger, rows, key))
                for trigger, rows in (
                    ("File", ("New file", "Locked file", "Save file")),
                    ("Project", ("Overview", "Settings")),
                )
                for key_name, key in (("space", 44), ("return", 40))
            )
        for label, trigger, check, keys in cases:
            name = f"{direction.lower()}-{label}"
            trace_folder = trace_root / name
            trace_folder.mkdir(parents=True, exist_ok=True)
            trace_step = 0
            try:
                layout = launch(trigger, direction)
                check(layout, *keys)
            except (AssertionError, KeyError, OSError, ValueError, subprocess.SubprocessError) as error:
                trace("failure")
                failures.append(f"{name}: {error}")
                print(f"FAIL: {failures[-1]}", flush=True)
            else:
                print(f"PASS: {name} ({layout})", flush=True)
    if failures:
        raise AssertionError("\n".join(failures))


if __name__ == "__main__":
    main()
