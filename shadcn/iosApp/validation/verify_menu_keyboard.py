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


def has_row_fill(image, frame, screen, *, gray=False):
    """Inspect the row interior so the outline around an entire group cannot match."""
    x_scale = image.width / screen["width"]
    y_scale = image.height / screen["height"]
    left = max(0, round((frame["x"] + frame["width"] / 4) * x_scale))
    right = min(image.width, round((frame["x"] + frame["width"] * 3 / 4) * x_scale))
    top = max(0, round((frame["y"] + 6) * y_scale))
    bottom = min(image.height, round((frame["y"] + 11) * y_scale))
    if right <= left or bottom <= top:
        return False
    pixels = image.crop((left, top, right, bottom)).getdata()
    if gray:
        filled = sum(210 <= red <= 240 and max(red, green, blue) - min(red, green, blue) <= 2
                     for red, green, blue in pixels)
    else:
        filled = sum(blue >= 240 and blue - red >= 24 and green - red >= 10 for red, green, blue in pixels)
    return filled >= (right - left) * (bottom - top) * 0.6


def has_gray_row_fill(image, frame, screen):
    return has_row_fill(image, frame, screen, gray=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    parser.add_argument("--size-class", choices=("compact", "regular"))
    parser.add_argument("--full-keyboard-access", action="store_true")
    parser.add_argument("--native-fka-controls", action="store_true")
    parser.add_argument("--focused-fka-menus", action="store_true")
    args = parser.parse_args()
    if args.full_keyboard_access and args.size_class != "compact":
        parser.error("--full-keyboard-access requires --size-class compact")
    if args.native_fka_controls and not args.full_keyboard_access:
        parser.error("--native-fka-controls requires --full-keyboard-access")
    if args.focused_fka_menus and (not args.full_keyboard_access or args.native_fka_controls):
        parser.error("--focused-fka-menus requires --full-keyboard-access and runs its own native control")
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
        if offset is not None:
            print(f"SETUP: Full Keyboard Access tap at ({round(x)}, {round(y)})", flush=True)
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
        # Accessibility exposes the whole row. Start on the visible toggle at its trailing edge.
        for offset in (8, 16, 25, 32, 0):
            toggle = settings_row(title, switch=True)
            if str(toggle.get("AXValue")).lower() in ("1", "on", "true"):
                trace("settings-fka-verified-on")
                print("SETUP: Full Keyboard Access verified On in Settings", flush=True)
                return
            if offset:
                tap_settings(toggle, offset=offset)
        frame = toggle["frame"]
        y = round(frame["y"] + frame["height"] / 2)
        trailing = frame["x"] + frame["width"]
        start, end = round(trailing - 29), round(trailing - 7)
        print(f"SETUP: drag the Full Keyboard Access switch thumb from ({start}, {y}) to ({end}, {y})", flush=True)
        subprocess.run([*client, "ui", "swipe", str(start), str(y), str(end), str(y), "--duration", "0.35"],
                       check=True, timeout=15)
        trace("settings-drag-switch")
        for _ in range(6):
            toggle = settings_row(title, switch=True)
            if str(toggle.get("AXValue")).lower() in ("1", "on", "true"):
                trace("settings-fka-verified-on")
                print("SETUP: Full Keyboard Access verified On in Settings", flush=True)
                return
            time.sleep(0.5)
        raise AssertionError(f"Full Keyboard Access switch did not turn On: {toggle}")

    def highlighted_labels(screenshot, labels, match=has_focus_highlight):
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
                and match(rgb, elements[label]["frame"], screen)
            ]

    def launch(trigger, direction, *, navigation_fit=False, native_control=None):
        modes = {
            "File": "--menus-menubar-only",
            "Project": "--menus-navigation-only",
            "USB input": "--menus-keyboard-control",
        }
        mode = f"--menus-native-control={native_control}" if native_control else modes[trigger]
        initial_results = {"USB input": "HID input: none", "Target": "Target actions: 0"}
        result = initial_results.get(trigger, "Result: No action")
        direction_args = ["--menus-rtl"] if direction == "RTL" else []
        fit_args = ["--menus-navigation-fit"] if navigation_fit else []
        subprocess.run(
            ["xcrun", "simctl", "launch", "--terminate-running-process", args.device, args.bundle,
             "--menus-interaction", mode, *direction_args, *fit_args, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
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

    def check_fka_entry(_layout, trigger, rows, activation, trigger_group=None):
        for _ in range(6):
            screenshot = press(43)
            if trigger_group is None:
                indicated = highlighted_labels(screenshot, (trigger,))
            else:
                fill = highlighted_labels(screenshot, trigger_group, has_row_fill)
                indicated = fill if len(fill) == 1 else highlighted_labels(screenshot, trigger_group)
            if indicated == [trigger]:
                break
        else:
            raise AssertionError(f"Tab did not visibly focus {trigger}")
        print(f"FOCUS: Tab highlighted {trigger}", flush=True)
        expect(trigger, "Result: No action", absent=rows)
        press(activation)
        expect(*rows)
        initial_focus = highlighted_labels(trace("menu-open"), rows, has_row_fill)
        assert initial_focus == [rows[0]], f"Expected only {rows[0]} highlighted on open, got {initial_focus}"
        print(f"FOCUS: on menu open {initial_focus}", flush=True)
        after_down = highlighted_labels(press(81), rows, has_row_fill)
        expect(*rows)
        print(
            f"FOCUS: after Down {after_down or 'not confirmed'}. System routing is not inferred from the screenshot.",
            flush=True,
        )
        assert after_down == [rows[-1]], f"Expected only {rows[-1]} highlighted after Down, got {after_down}"

    def check_navigation_indicator(_layout, activation, fit):
        labels = ("Project", "Docs", "Resources")
        restricted = "Locked" if fit else "Restricted link"
        elements = expect(*labels, restricted)
        frame = elements["Compose Foundation Audit"]["frame"]
        button_frames = [elements[label]["frame"] for label in (*labels, restricted)]
        left = min(item["x"] for item in button_frames)
        right = max(item["x"] + item["width"] for item in button_frames)
        fitting = left >= 15.5 and right <= frame["width"] - 15.5
        print(f"GEOMETRY: menu spans {left:.1f} to {right:.1f} pt, fits inset viewport={fitting}", flush=True)
        assert not fit or fitting, "Short-label control still overflows the compact viewport"

        before = highlighted_labels(trace("before-tab"), labels, has_gray_row_fill)
        screenshot = press(43)
        gray = highlighted_labels(screenshot, labels, has_gray_row_fill)
        blue = highlighted_labels(screenshot, labels)
        print(f"INDICATOR: before Tab gray={before}, after Tab gray={gray} blue={blue}", flush=True)
        observed = blue if len(blue) == 1 else gray
        assert len(observed) == 1, f"No single indicated trigger to activate: gray={gray}, blue={blue}"
        target = observed[0]
        press(activation)
        if target == "Project":
            expect("Overview", "Settings", absent=("User guide",))
        elif target == "Resources":
            expect("User guide", absent=("Overview", "Settings"))
        else:
            expect("Result: Docs 1", absent=("Overview", "Settings", "User guide"))
        print(f"ACTIVATION: input {activation} reached indicated item {target}", flush=True)

    native_geometry = {}

    def check_native_control(_layout, direction, activation):
        labels = ("Target", "Neighbor")
        elements = expect(*labels, "Target actions: 0", "Neighbor actions: 0")
        screen = elements["Compose Foundation Audit"]["frame"]
        frames = [elements[label]["frame"] for label in labels]
        geometry = tuple(
            frame[coordinate] for frame in frames for coordinate in ("x", "y", "width", "height")
        )
        baseline = native_geometry.setdefault(direction, geometry)
        left = min(frame["x"] for frame in frames)
        right = max(frame["x"] + frame["width"] for frame in frames)
        assert 0 <= left <= right <= screen["width"] and right - left < 320, f"Button row overflows: {frames}"
        assert all(abs(current - reference) <= 1 for current, reference in zip(geometry, baseline)), (
            f"Native controls do not match their HStack geometry: {geometry} vs {baseline}"
        )
        print(f"GEOMETRY: matching {direction} native button frames {frames}", flush=True)

        for _ in range(6):
            screenshot = press(43)
            outline = highlighted_labels(screenshot, labels)
            fill = highlighted_labels(screenshot, labels, has_row_fill)
            print(f"FOCUS: native control Tab outline={outline}, row fill={fill}", flush=True)
            indicated = fill if len(fill) == 1 else outline
            if len(indicated) == 1:
                break
        else:
            raise AssertionError("Tab did not visibly select a single native button")
        focused = indicated[0]
        expected = tuple(f"{label} actions: {int(label == focused)}" for label in labels)
        expect("Target actions: 0", "Neighbor actions: 0")
        press(activation)
        try:
            expect(*expected)
        except AssertionError:
            trace("keyboard-activation-missing")
            expect("Target actions: 0", "Neighbor actions: 0")
            tap(focused)
            expect(*expected)
            print(f"TOUCH CONTROL: native {focused} reacted once after no keyboard action", flush=True)
            raise
        trace("activation-confirmed")
        expect(*expected)
        print(f"ACTIVATION: native {focused} handled input {activation} exactly once", flush=True)

    if args.full_keyboard_access:
        trace_folder = trace_root / "fka-settings"
        trace_folder.mkdir(parents=True, exist_ok=True)
        try:
            enable_full_keyboard_access()
        except (AssertionError, KeyError, OSError, ValueError, subprocess.SubprocessError) as error:
            trace("settings-setup-failure")
            raise AssertionError("Full Keyboard Access setup could not be verified. Menu checks did not run.") from error

    failures = []

    def run_case(direction, label, trigger, check, keys, *, navigation_fit=False, native_control=None):
        nonlocal trace_folder, trace_step
        name = f"{direction.lower()}-{label}"
        trace_folder = trace_root / name
        trace_folder.mkdir(parents=True, exist_ok=True)
        trace_step = 0
        try:
            layout = launch(trigger, direction, navigation_fit=navigation_fit, native_control=native_control)
            check(layout, *keys)
        except (AssertionError, KeyError, OSError, ValueError, subprocess.SubprocessError) as error:
            trace("failure")
            failures.append(f"{name}: {error}")
            print(f"FAIL: {failures[-1]}", flush=True)
        else:
            print(f"PASS: {name} ({layout})", flush=True)

    for direction, forward, backward in (("LTR", 79, 80), ("RTL", 80, 79)):
        if args.focused_fka_menus:
            if direction == "LTR":
                run_case(direction, "fka-native-hstack-space", "Target", check_native_control,
                         (direction, 44), native_control="hstack")
            for trigger, rows, trigger_group in (
                ("File", ("New file", "Locked file", "Save file"), ("File", "Edit")),
                ("Project", ("Overview", "Settings"), ("Project", "Docs", "Resources")),
            ):
                run_case(direction, f"fka-{trigger.lower()}-space", trigger, check_fka_entry,
                         (trigger, rows, 44, trigger_group))
            continue
        if args.native_fka_controls:
            for container in ("hstack", "scroll", "contained"):
                for key_name, key in (("space", 44), ("return", 40)):
                    run_case(
                        direction, f"fka-native-{container}-{key_name}", "Target",
                        check_native_control, (direction, key), native_control=container,
                    )
            continue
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
            run_case(direction, label, trigger, check, keys)
        if args.full_keyboard_access:
            for fit, width in ((False, "original"), (True, "fit")):
                for key_name, key in (("space", 44), ("return", 40)):
                    run_case(direction, f"fka-navigation-{width}-{key_name}", "Project",
                             check_navigation_indicator, (key, fit), navigation_fit=fit)
    if failures:
        raise AssertionError("\n".join(failures))


if __name__ == "__main__":
    main()
