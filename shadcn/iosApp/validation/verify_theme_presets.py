"""Exercise all eight SwiftUI style presets on an iOS simulator."""

import argparse
import json
import subprocess
import time


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    args = parser.parse_args()
    client = [args.idb, "--companion", args.companion, "ui"]
    styles = ("Vega", "Nova", "Maia", "Lyra", "Mira", "Luma", "Sera", "Rhea")
    field_label = "Display name"
    field_key = field_label.casefold()
    initial_name = "Taylor"

    def expect(*labels, preset=None, name=None, name_fragment=None):
        deadline = time.monotonic() + 4
        expected = {label.casefold() for label in labels}
        while True:
            payload = subprocess.check_output([*client, "describe-all", "--api", "ax"], timeout=10)
            rows = json.loads(payload)
            elements = {row["AXLabel"].casefold(): row for row in rows if row.get("AXLabel")}
            # The form has a separate label with the same name as the editable control.
            fields = [
                row for row in rows
                if (row.get("AXLabel") or "").casefold() == field_key
                and ((row.get("role") or "").casefold() == "axtextfield"
                     or (row.get("type") or "").casefold().replace(" ", "") == "textfield")
            ]
            if len(fields) == 1:
                elements[field_key] = fields[0]
            else:
                elements.pop(field_key, None)
            shown = elements.get("style preset", {}).get("AXValue")
            value = elements.get(field_key, {}).get("AXValue")
            fragment_matches = name_fragment is None or (isinstance(value, str) and name_fragment in value)
            if (expected <= elements.keys() and (preset is None or shown == preset)
                    and (name is None or name == value) and fragment_matches):
                return elements
            if time.monotonic() >= deadline:
                raise AssertionError(
                    f"Expected {labels}, preset {preset}, name {name!r}, fragment {name_fragment!r}; "
                    f"got {tuple(elements)}, preset {shown}, {len(fields)} text fields with name {value!r}"
                )
            time.sleep(0.12)

    def tap(label, *, from_bottom=None):
        frame = expect(label)[label.casefold()]["frame"]
        x = round(frame["x"] + frame["width"] / 2)
        y = round(frame["y"] + (frame["height"] / 2 if from_bottom is None else frame["height"] - from_bottom))
        subprocess.run([*client, "tap", str(x), str(y)], check=True, timeout=10)

    expect("Style preset", "Use dark appearance", "Saves: 0", field_label, preset="Nova", name=initial_name)
    tap("Style preset")
    expect(*styles)
    tap("Mira")
    field = expect(field_label, preset="Mira", name=initial_name)[field_key]["frame"]
    assert field["height"] >= 43.5, ("Mira", field)
    # At the default text size Mira paints a centered 28 pt input within the touch area.
    # Start editing near the lower touch edge before this field has ever acquired focus.
    tap(field_label, from_bottom=2)
    marker = "ParityProbe"
    subprocess.run([*client, "text", marker], check=True, timeout=10)
    edited_name = expect(field_label, name_fragment=marker)[field_key]["AXValue"]
    print("PASS: A tap outside the painted Mira field starts editing within its 44 pt touch area")

    saves = 0
    for appearance in ("light", "dark"):
        if appearance == "dark":
            tap("Use dark appearance")
            expect("Use light appearance", f"Saves: {saves}", name=edited_name)
        widths = {}
        for style in styles:
            tap("Style preset")
            expect(*styles)
            tap(style)
            rows = expect("Account", "Save changes", f"Saves: {saves}", preset=style, name=edited_name)
            field = rows[field_key]["frame"]
            assert field["height"] >= 43.5, (style, field)
            frame = rows["save changes"]["frame"]
            assert frame["height"] >= 43.5, (style, frame)
            widths[style] = frame["width"]
            tap("Save changes")
            saves += 1
            expect(f"Saves: {saves}", preset=style, name=edited_name)
        assert widths["Sera"] > widths["Nova"] + 20, widths
        assert widths["Mira"] < widths["Nova"], widths
        print(f"PASS: 8 {appearance} presets preserve edited input and save state")

    tap("Reset name")
    expect(f"Saves: {saves}", preset=styles[-1], name=initial_name)
    print("PASS: Reset name restores the original text and retains the save count")


if __name__ == "__main__":
    main()
