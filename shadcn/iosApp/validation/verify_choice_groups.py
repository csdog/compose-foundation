"""Exercise grouped SwiftUI pickers on an iOS simulator."""

import argparse
import json
from pathlib import Path
from statistics import median
import subprocess
import time


def highlighted_option(image, screen, options):
    """Read the native Menu keyboard highlight in the row's trailing blank area."""
    scale_x = image.width / screen["width"]
    scale_y = image.height / screen["height"]
    tones = {}
    for title, frame in options.items():
        x = frame["x"] - screen["x"]
        y = frame["y"] - screen["y"]
        width, height = frame["width"], frame["height"]
        region = (
            round((x + width * 0.68) * scale_x),
            round((y + height * 0.38) * scale_y),
            round((x + width * 0.84) * scale_x),
            round((y + height * 0.62) * scale_y),
        )
        tones[title] = median(image.crop(region).convert("L").getdata())
    ordered = sorted(tones, key=tones.get)
    # The observed iOS light menu uses a darker hover pill for the keyboard row.
    # Compare against its siblings on the same screenshot to avoid fixed colors.
    brightest_unfocused = median(tones[title] for title in ordered[1:])
    darkest = ordered[0]
    if brightest_unfocused - tones[darkest] < 8 or tones[ordered[1]] - tones[darkest] < 6:
        return None, tones
    return darkest, tones


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    parser.add_argument("--select-keyboard-output", type=Path)
    parser.add_argument("--select-open-with-space", action="store_true",
                        help="Open with Space after the caller verifies trigger focus under Full Keyboard Access")
    parser.add_argument("--device", help="Simulator UDID for the Select keyboard audit (light appearance)")
    args = parser.parse_args()
    if args.select_keyboard_output is not None and not args.device:
        parser.error("--select-keyboard-output needs --device")
    if args.select_open_with_space and args.select_keyboard_output is None:
        parser.error("--select-open-with-space needs --select-keyboard-output")
    client = [args.idb, "--companion", args.companion]

    def expect(*present, absent=()):
        deadline = time.monotonic() + 4
        while True:
            rows = subprocess.check_output([*client, "ui", "describe-all", "--api", "ax"], timeout=10)
            elements = {row["AXLabel"]: row for row in json.loads(rows) if row.get("AXLabel")}
            if set(present) <= elements.keys() and not elements.keys() & absent:
                return elements
            if time.monotonic() >= deadline:
                raise AssertionError(f"Expected {present}, absent {absent}, got {tuple(elements)}")
            time.sleep(0.12)

    def send(*command):
        subprocess.run([*client, "ui", *command], check=True, timeout=10)
        time.sleep(0.18)

    def tap(label):
        frame = expect(label)[label]["frame"]
        x = round(frame["x"] + frame["width"] / 2)
        y = round(frame["y"] + frame["height"] / 2)
        send("tap", str(x), str(y))

    def verify_select_keyboard():
        from PIL import Image

        output = args.select_keyboard_output
        output.mkdir(parents=True, exist_ok=True)
        options = ("Apple", "Apricot", "Carrot", "Celery")
        menu_labels = ("Fruit", "Vegetables", *options)

        def record(stage, rows):
            image = output / f"{stage}.png"
            (output / f"{stage}.json").write_text(json.dumps(rows, indent=2), encoding="utf-8")
            subprocess.run(
                ["xcrun", "simctl", "io", args.device, "screenshot", str(image)],
                check=True, timeout=15,
            )
            return image

        def menu_focus(stage):
            rows = expect(*menu_labels, absent=("Empty group",))
            assert not rows["Apricot"]["enabled"], rows["Apricot"]
            assert all("Selected" not in rows[title]["traits"] for title in options), rows
            image_path = record(stage, rows)
            screen = next(row["frame"] for row in rows.values() if row["type"] == "Application")
            with Image.open(image_path) as image:
                title, tones = highlighted_option(image, screen, {key: rows[key]["frame"] for key in options})
            print(f"Select keyboard {stage}: focused={title}, row brightness={tones}", flush=True)
            return title

        expect("Select: none")
        if args.select_open_with_space:
            send("key", "44", "--duration", "0.14")
            initial_focus = menu_focus("space-open")
        else:
            tap("Grouped Select")
            initial_focus = menu_focus("tap-open")
        if initial_focus is None:
            send("key", "81", "--duration", "0.14")  # Down to the first enabled option.
            initial_focus = menu_focus("first-down")
        assert initial_focus == "Apple", f"Expected keyboard focus on Apple, found {initial_focus!r}"

        send("key", "81", "--duration", "0.14")  # Down across groups, skipping disabled Apricot.
        destination = menu_focus("cross-group-down")
        assert destination == "Carrot", f"Down from Apple must skip Apricot and reach Carrot, found {destination!r}"
        send("key", "40", "--duration", "0.14")  # Return commits the focused item.
        closed = expect("Grouped Select", "Select: Carrot", absent=(*menu_labels, "Dismiss context menu"))
        record("return-commits-carrot", closed)
        assert closed["Grouped Select"]["AXValue"] == "Carrot", closed["Grouped Select"]
        print("PASS: Select hardware Down crossed groups past disabled Apricot, and Return selected Carrot", flush=True)

        # Do not Tab or tap again: Space can reopen only if keyboard activation returned to the trigger.
        send("key", "44", "--duration", "0.14")
        reopened = expect(*menu_labels, absent=("Empty group",))
        record("space-reopens-select", reopened)
        assert "Selected" in reopened["Carrot"]["traits"], reopened["Carrot"]
        send("key", "41", "--duration", "0.14")
        closed = expect("Grouped Select", "Select: Carrot", absent=(*menu_labels, "Dismiss context menu"))
        record("escape-preserves-carrot", closed)
        assert closed["Grouped Select"]["AXValue"] == "Carrot", closed["Grouped Select"]
        print("PASS: Select keyboard focus returned to the trigger and Space reopened it", flush=True)

    if args.select_keyboard_output is not None:
        verify_select_keyboard()
        return

    tap("Grouped Combobox")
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

    tap("Grouped Select")
    rows = expect("Fruit", "Vegetables", "Apple", "Apricot", "Carrot", absent=("Empty group",))
    assert not rows["Apricot"]["enabled"], rows["Apricot"]
    tap("Carrot")
    rows = expect("Grouped Select", "Select: Carrot")
    assert rows["Grouped Select"]["AXValue"] == "Carrot", rows["Grouped Select"]
    print("PASS: named groups, filtering, cross-group keys, multi-select, and native Select")


if __name__ == "__main__":
    main()
