"""Exercise touch entry and keyboard entry separately with USB HID on an iOS simulator."""

import argparse
import json
from pathlib import Path
import subprocess
import time


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    parser.add_argument("--size-class", choices=("compact", "regular"))
    parser.add_argument("--trace-output", type=Path, default=Path("build/shadcn-audit/menu-hid"))
    parser.add_argument("--compact-overflow-only", action="store_true")
    args = parser.parse_args()
    if args.compact_overflow_only and args.size_class == "regular":
        parser.error("--compact-overflow-only requires a compact size class")
    client = [args.idb, "--companion", args.companion]
    trace_root = args.trace_output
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
        print(f"TRACE {trace_folder.name}/{name}", flush=True)
        try:
            subprocess.run(
                ["xcrun", "simctl", "io", args.device, "screenshot", str(trace_folder / f"{name}.png")],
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
        trace(f"hid-{key}")

    def launch(trigger, direction, outside_input=False):
        mode = "--menus-menubar-only" if trigger == "File" and not args.compact_overflow_only else "--menus-navigation-only"
        direction_args = ["--menus-rtl"] if direction == "RTL" else []
        outside_args = ["--menus-outside-input"] if outside_input else []
        overflow_args = ["--menus-navigation-overflow"] if args.compact_overflow_only else []
        subprocess.run(
            ["xcrun", "simctl", "launch", "--terminate-running-process", args.device, args.bundle,
             "--menus-interaction", mode, *direction_args, *outside_args, *overflow_args,
             "-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
            check=True,
            timeout=60,
        )
        layouts = ("compact",) if args.compact_overflow_only else (
            (args.size_class,) if args.size_class else ("compact", "regular")
        )
        deadline = time.monotonic() + 60
        readiness = "accessibility service unavailable"
        while time.monotonic() < deadline:
            try:
                elements = read_elements()
                if {trigger, "Result: No action"} <= elements.keys():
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

    def check_keyboard_menubar(layout, forward, backward):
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
        if layout == "regular":
            press(backward)  # A fresh horizontal input must reach File and stay there.
            press(81)
            expect("New file", absent=("Copy", "Paste"))
            press(41)
            expect("Result: Copy", "File", absent=("New file", "Save file"))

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

    def check_backward_to_link(_layout, backward):
        press(43)  # Tab enters the navigation bar.
        press(77)  # End chooses Resources, the last enabled trigger.
        expect("Resources", "Result: No action", absent=("User guide",))
        press(40)
        expect("User guide")
        press(backward)  # Close Resources and hand keyboard focus to Docs.
        expect("Docs", "Result: No action", absent=("User guide", "Overview", "Settings"))
        press(40)
        expect("Result: Docs 1", absent=("User guide", "Overview", "Settings"))

    def check_outside_input(_layout, forward):
        tap("File")
        expect_file_panel()
        press(81)  # Enter the regular popover from touch before moving between groups.
        press(forward)
        expect("Copy", "Paste")
        press(41)
        expect("Edit", "Outside input", "Outside focus: inactive", absent=("Copy", "Paste"))
        route = "keyboard-tab"
        for _ in range(3):  # File, Edit and the text field are the only enabled focus stops.
            press(43)
            if "Outside focus: active" in read_elements():
                break
        else:
            print(f"NOT REACHED: {trace_folder.name} did not reach Outside input with Tab", flush=True)
            tap("Outside input")
            route = "touch-takeover"
        expect("Outside focus: active", "Result: No action", absent=("New file", "Copy"))
        press(30)  # The outside text field must receive 1.
        expect("Outside focus: active", "Outside value: 1", "Result: No action", absent=("New file", "Copy"))
        press(31)  # A subsequent input still belongs to the field.
        expect("Outside focus: active", "Outside value: 12", "Result: No action", absent=("New file", "Copy"))
        return route

    def check_navigation_overflow(_layout, forward):
        initial = expect("File", "Result: No action")
        viewport = next((label for label in initial if label.startswith("Viewport: ")), None)
        assert viewport, "The overflow fixture must export its viewport coordinates"
        left, right = map(int, viewport.removeprefix("Viewport: ").split())
        assert 249 <= right - left <= 251, viewport

        def visible(elements, label):
            if label not in elements:
                return False
            frame = elements[label]["frame"]
            return frame["width"] > 0 and left <= frame["x"] + frame["width"] / 2 <= right

        assert visible(initial, "File"), "The first trigger must be visible for touch entry"
        assert not visible(initial, "Edit"), "Edit must start outside the compact viewport"
        tap("File")
        expect("New file")
        press(forward)
        locked = expect("Inspect", "Locked action", absent=("New file", "Copy"))
        assert not locked["Locked action"]["enabled"], "Locked action must remain disabled"
        press(forward)
        expect("Copy", absent=("Inspect", "New file"))
        press(41)  # Escape must return to Edit and reveal it after the sheet dismisses.
        for _ in range(12):
            elements = read_elements()
            if "Result: No action" in elements and "Copy" not in elements and visible(elements, "Edit"):
                break
            time.sleep(0.2)
        else:
            raise AssertionError("Escape did not reveal the focused Edit trigger in the compact viewport")
        trace("edit-revealed")
        press(40)
        expect("Copy", absent=("Inspect", "New file"))
        press(40)
        expect("Edit", "Result: Copy", absent=("Copy",))

    failures = []
    for direction, forward, backward in (("LTR", 79, 80), ("RTL", 80, 79)):
        cases = (
            ("menubar-touch-entry", "File", check_touch_entry, ()),
            ("menubar-keyboard-entry", "File", check_keyboard_entry, ()),
            ("menubar-keyboard-navigation", "File", check_keyboard_menubar, (forward, backward)),
            ("navigation-keyboard-entry", "Project", check_navigation_entry, ()),
            ("navigation-keyboard-mixed", "Project", check_mixed_navigation, (forward, backward)),
            ("navigation-backward-to-link", "Project", check_backward_to_link, (backward,)),
        )
        if args.size_class == "regular":
            cases += (("menubar-outside-input", "File", check_outside_input, (forward,)),)
        if args.compact_overflow_only:
            cases = (("navigation-compact-overflow", "File", check_navigation_overflow, (forward,)),)
        for label, trigger, check, keys in cases:
            name = f"{direction.lower()}-{label}"
            trace_folder = trace_root / name
            trace_folder.mkdir(parents=True, exist_ok=True)
            trace_step = 0
            try:
                layout = launch(trigger, direction, outside_input=check is check_outside_input)
                route = check(layout, *keys)
            except (AssertionError, KeyError, OSError, ValueError, subprocess.SubprocessError) as error:
                trace("failure")
                failures.append(f"{name}: {error}")
                print(f"FAIL: {failures[-1]}", flush=True)
            else:
                exercised = f"{name}-{route}" if route else name
                print(f"PASS: {exercised} ({layout})", flush=True)
    if failures:
        raise AssertionError("\n".join(failures))


if __name__ == "__main__":
    main()
