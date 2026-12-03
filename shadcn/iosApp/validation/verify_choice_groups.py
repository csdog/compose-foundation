"""Exercise grouped SwiftUI pickers on an iOS simulator."""

import argparse
import json
import subprocess
import sys
import time
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    parser.add_argument("--select-keyboard-artifacts", type=Path)
    parser.add_argument("--device", help="Simulator UDID for optional Select keyboard screenshots")
    parser.add_argument("--wait-for-frontmost", action="store_true", help="Retry the first grouped-choice AX read if the simulator has no frontmost app.")
    args = parser.parse_args()
    if args.select_keyboard_artifacts is not None and not args.device:
        parser.error("--select-keyboard-artifacts needs --device")
    client = [args.idb, "--companion", args.companion]

    def read_rows(*, wait_for_frontmost=False):
        command = [*client, "ui", "describe-all", "--api", "ax"]
        if not wait_for_frontmost:
            return json.loads(subprocess.check_output(command, timeout=10))

        attempts = 3
        no_frontmost = "The simulator's accessibility service named no frontmost application"
        for attempt in range(1, attempts + 1):
            print(f"CHOICE_GROUPS_STARTUP AX attempt {attempt}/{attempts}", flush=True)
            try:
                output = subprocess.check_output(command, stderr=subprocess.PIPE, text=True, timeout=10)
            except subprocess.CalledProcessError as error:
                message = error.stderr.strip()
                print(f"CHOICE_GROUPS_STARTUP AX attempt {attempt} failed ({error.returncode}): {message}", file=sys.stderr, flush=True)
                if message != no_frontmost or attempt == attempts:
                    raise
                time.sleep(0.5)
            else:
                rows = json.loads(output)
                print(f"CHOICE_GROUPS_STARTUP AX returned {len(rows)} elements", flush=True)
                return rows

    def expect(*present, absent=(), wait_for_frontmost=False):
        deadline = time.monotonic() + 4
        rows = read_rows(wait_for_frontmost=wait_for_frontmost)
        if wait_for_frontmost:
            deadline = time.monotonic() + 4
        while True:
            elements = {row["AXLabel"]: row for row in rows if row.get("AXLabel")}
            if set(present) <= elements.keys() and not elements.keys() & absent:
                return elements
            if time.monotonic() >= deadline:
                raise AssertionError(f"Expected {present}, absent {absent}, got {tuple(elements)}")
            time.sleep(0.12)
            rows = read_rows()

    def send(*command):
        subprocess.run([*client, "ui", *command], check=True, timeout=10)
        time.sleep(0.18)

    def tap(label, *, wait_for_frontmost=False):
        frame = expect(label, wait_for_frontmost=wait_for_frontmost)[label]["frame"]
        x = round(frame["x"] + frame["width"] / 2)
        y = round(frame["y"] + frame["height"] / 2)
        send("tap", str(x), str(y))

    select_rows = ("Fruit", "Vegetables", "Apple", "Apricot", "Carrot", "Celery")

    def verify_select_touch():
        tap("Grouped Select")
        rows = expect("Fruit", "Vegetables", "Apple", "Apricot", "Carrot", absent=("Empty group",))
        assert not rows["Apricot"]["enabled"], rows["Apricot"]
        tap("Apricot")
        expect("Fruit", "Vegetables", "Apple", "Apricot", "Carrot", absent=("Select: Apricot",))
        tap("Carrot")
        rows = expect("Grouped Select", "Select: Carrot")
        assert rows["Grouped Select"]["AXValue"] == "Carrot", rows["Grouped Select"]

    def verify_select_keyboard(output):
        output.mkdir(parents=True, exist_ok=True)

        def trace(step):
            print(f"SELECT_KEYBOARD {step}", flush=True)
            try:
                (output / f"{step}.json").write_text(json.dumps(read_rows(), indent=2), encoding="utf-8")
            except (OSError, ValueError, subprocess.SubprocessError) as error:
                print(f"Could not record Select accessibility tree: {error}", flush=True)
            try:
                subprocess.run(
                    ["xcrun", "simctl", "io", args.device, "screenshot", str(output / f"{step}.png")],
                    check=True, timeout=15,
                )
            except (OSError, subprocess.SubprocessError) as error:
                print(f"Could not record Select screenshot: {error}", flush=True)

        def assert_carrot():
            rows = expect("Grouped Select", "Select: Carrot", absent=select_rows)
            assert rows["Grouped Select"]["AXValue"] == "Carrot", rows["Grouped Select"]

        def open_menu():
            tap("Grouped Select")
            rows = expect(*select_rows, absent=("Empty group",))
            assert not rows["Apricot"]["enabled"], rows["Apricot"]

        def dismiss_with_escape(stage):
            send("key", "41", "--duration", "0.14")
            trace(f"{stage}-after-escape")
            try:
                assert_carrot()
            except AssertionError as error:
                raise AssertionError(
                    f"UNVERIFIED: native Select Escape did not close the menu and preserve Carrot ({stage})"
                ) from error

        verify_select_touch()
        open_menu()
        send("key", "81", "--duration", "0.14")
        trace("cancel-after-arrow")
        dismiss_with_escape("cancel")

        # The native Menu owns the initial highlight. Require a changed enabled value after Return.
        for attempt, arrow in enumerate(("81", "82"), 1):
            open_menu()
            send("key", arrow, "--duration", "0.14")
            trace(f"selection-{attempt}-after-arrow")
            send("key", "40", "--duration", "0.14")
            trace(f"selection-{attempt}-after-return")
            deadline = time.monotonic() + 4
            while time.monotonic() < deadline:
                labels = {row["AXLabel"]: row for row in read_rows() if row.get("AXLabel")}
                for value in ("Apple", "Celery"):
                    if (f"Select: {value}" in labels and "Grouped Select" in labels
                            and not labels.keys() & set(select_rows)):
                        assert labels["Grouped Select"]["AXValue"] == value, labels["Grouped Select"]
                        print(f"PASS: Select Escape preserved Carrot and hardware Return selected {value}")
                        return
                assert "Select: Apricot" not in labels, "Hardware selection committed the disabled Apricot"
                time.sleep(0.12)
            if attempt == 1:
                if any(row.get("AXLabel") in select_rows for row in read_rows()):
                    dismiss_with_escape("retry")
                else:
                    assert_carrot()
        raise AssertionError("UNVERIFIED: native Select arrow and Return did not commit a different enabled value")

    if args.select_keyboard_artifacts is not None:
        verify_select_keyboard(args.select_keyboard_artifacts)
        return

    tap("Grouped Combobox", wait_for_frontmost=args.wait_for_frontmost)
    rows = expect("Fruit", "Vegetables", "Apple", "Apricot", "Carrot", absent=("Empty group",))
    assert "Header" in rows["Fruit"]["traits"], rows["Fruit"]
    assert not rows["Apricot"]["enabled"], rows["Apricot"]
    send("key", "81")  # Apple
    send("key", "81")  # Skip disabled Apricot and the group headings to reach Carrot.
    send("key", "40")  # Return
    expect("Combobox: Carrot")

    tap("Grouped Combobox")
    expect("Fruit", "Vegetables")
    send("text", "Cel")
    expect("Vegetables", "Celery", absent=("Fruit", "Apple", "Apricot", "Carrot"))
    send("key", "40")
    expect("Combobox: Celery")
    tap("Grouped Combobox")
    expect("Fruit", "Vegetables")
    send("text", "ZZZZ")
    expect("No results", absent=("Fruit", "Vegetables"))
    send("key", "41")  # Escape
    expect("Combobox: Celery")

    tap("Grouped multi-select")
    expect("Fruit", "Vegetables", "Done")
    tap("Apple")
    tap("Carrot")
    tap("Done")
    expect("Remove Apple", "Remove Carrot")
    tap("Remove Apple")
    expect("Remove Carrot", absent=("Remove Apple",))

    verify_select_touch()
    print("PASS: named groups, filtering, cross-group keys, multi-select, and native Select")


if __name__ == "__main__":
    main()
