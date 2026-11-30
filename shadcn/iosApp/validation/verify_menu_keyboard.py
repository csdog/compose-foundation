"""Exercise Menubar and Navigation Menu with USB HID events on an iOS simulator."""

import argparse
import json
import os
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
    args = parser.parse_args()
    client = [args.idb, "--companion", args.companion]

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

    def tap(label):
        frame = expect(label)[label]["frame"]
        x = round(frame["x"] + frame["width"] / 2)
        y = round(frame["y"] + frame["height"] / 2)
        subprocess.run([*client, "ui", "tap", str(x), str(y)], check=True, timeout=10)
        time.sleep(0.45)

    def press(key):
        subprocess.run([*client, "ui", "key", str(key), "--duration", "0.14"], check=True, timeout=10)
        time.sleep(0.3)

    def launch(*modes):
        subprocess.run(
            ["xcrun", "simctl", "launch", "--terminate-running-process", args.device, args.bundle,
             "--menus-interaction", *modes, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
            check=True,
            timeout=60,
        )
        entry_labels = {"File", "Result: No action"}
        if args.size_class:
            entry_labels.add(f"Layout: {args.size_class}")
        deadline = time.monotonic() + 60
        readiness = "accessibility service unavailable"
        while time.monotonic() < deadline:
            try:
                elements = read_elements()
                if entry_labels <= elements.keys():
                    return
                readiness = tuple(elements)
            except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
                readiness = type(error).__name__
            time.sleep(0.5)
        raise AssertionError(f"Menu audit did not become accessible: {readiness}")

    def diagnose_regular_menubar(modes):
        direction = "rtl" if "--menus-rtl" in modes else "ltr"
        output = Path(os.environ.get("RUNNER_TEMP", ".")) / "menu-hid" / f"menubar-{direction}"
        output.mkdir(parents=True, exist_ok=True)
        key_names = {40: "return", 77: "end", 81: "down"}

        def record(name):
            screenshot = output / f"{name}.png"
            logical_view = output / f"{name}.json"
            subprocess.run(
                ["xcrun", "simctl", "io", args.device, "screenshot", str(screenshot)],
                check=True,
                timeout=15,
            )
            rows = read_rows()
            logical_view.write_text(json.dumps(rows, indent=2), encoding="utf-8")
            print(f"TRACE {name}: {[row['AXLabel'] for row in rows if row.get('AXLabel')]}", flush=True)

        record("original-failure")
        for name, keys in (
            ("return-only", (40,)),
            ("one-down", (81, 40)),
            ("two-downs", (81, 81, 40)),
            ("end", (77, 40)),
        ):
            try:
                launch(*modes)
                expect("File", "Layout: regular", "Result: No action")
                tap("File")
                expect("New file", "Locked file", "Save file")
                record(f"{name}-0-open")
                for index, key in enumerate(keys, start=1):
                    press(key)
                    record(f"{name}-{index}-{key_names[key]}")
            except (AssertionError, OSError, ValueError, subprocess.SubprocessError) as error:
                print(f"TRACE {name} could not complete: {error}", flush=True)

    def verify_menubar(forward, modes):
        assert not expect("File", "Restricted menu", "Result: No action")["Restricted menu"]["enabled"]
        tap("File")
        assert not expect("New file", "Locked file")["Locked file"]["enabled"]
        press(81)  # Down skips Locked file.
        press(40)  # Return
        try:
            expect("Result: Save file")
        except AssertionError:
            if args.size_class == "regular":
                try:
                    diagnose_regular_menubar(modes)
                except (AssertionError, OSError, ValueError, subprocess.SubprocessError) as error:
                    print(f"TRACE could not complete: {error}", flush=True)
            raise

        tap("File")
        expect("New file")
        press(forward)  # Skip Restricted menu in either layout direction.
        expect("Copy", "Paste")
        press(41)  # Escape
        expect("Result: Save file", "Edit", absent=("Copy", "Paste"))
        press(81)  # Down must reopen Edit from its restored trigger.
        expect("Copy", "Paste", absent=("New file",))
        press(40)
        expect("Result: Copy", "Edit", absent=("Copy", "Paste"))

    for direction, modes, forward, backward in (
        ("LTR", (), 79, 80),
        ("RTL", ("--menus-rtl",), 80, 79),
    ):
        launch(*modes)
        if args.size_class:
            expect(f"Layout: {args.size_class}")
        verify_menubar(forward, modes)
        print(f"PASS: Menubar {direction} disabled action and group skipping, action execution and focus return")
        assert not expect("Restricted link", "Result: Copy")["Restricted link"]["enabled"]
        tap("Project")
        expect("Overview", "Settings")
        press(forward)  # Move from the open group past the disabled link to Docs.
        expect("Docs", "Result: Copy", absent=("Overview", "Settings"))
        for key in (82, 81, 44):  # Up, Down, Space must leave Docs focused without activating it.
            press(key)
            expect("Docs", "Result: Copy", absent=("Overview", "Settings", "User guide"))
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
        print(f"PASS: Navigation Menu {direction} mixed-item navigation, link activation and focus return")
        if args.size_class == "regular":
            launch(*modes)
            expect("File", "Layout: regular", "Result: No action")
            tap("File")
            expect("New file", "Locked file", "Save file")
            press(40)
            expect("Result: New file", absent=("Save file",))
            print(f"PASS: regular-layout Menubar {direction} gives the first item focus on open")


if __name__ == "__main__":
    main()
