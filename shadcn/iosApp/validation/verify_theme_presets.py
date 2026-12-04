"""Exercise all eight SwiftUI style presets on an iOS simulator."""

import argparse
import json
from pathlib import Path
import subprocess
import time


INPUT_HEIGHTS = {
    "Vega": 36, "Nova": 32, "Maia": 36, "Lyra": 32,
    "Mira": 28, "Luma": 36, "Sera": 40, "Rhea": 32,
}


def xctest_elements(nodes):
    """Normalize actual native AX fields from idb's complete XCTest response."""
    for node in nodes:
        yield {**node, "AXLabel": node.get("label"), "AXValue": node.get("value")}
        yield from xctest_elements(node.get("children") or ())


def input_pixel_geometry(image, field, screen):
    """Measure the probe’s red border and green fill in a blank band of the live editor."""
    scale_x = image.width / screen["width"]
    scale_y = image.height / screen["height"]
    x = field["x"] - screen["x"]
    y = field["y"] - screen["y"]
    left = round((x + field["width"] * 0.66) * scale_x)
    right = round((x + field["width"] * 0.84) * scale_x)
    top = round(y * scale_y)
    bottom = round((y + field["height"]) * scale_y)
    assert 0 <= left < right <= image.width and 0 <= top < bottom <= image.height, (field, screen)
    rgb = image.crop((left, top, right, bottom)).convert("RGB")
    border, fill = [], []
    for row in range(rgb.height):
        colors = list(rgb.crop((0, row, rgb.width, row + 1)).getdata())
        if sum(red - max(green, blue) > 80 for red, green, blue in colors) * 2 > rgb.width:
            border.append(row)
        if sum(green - max(red, blue) > 80 for red, green, blue in colors) * 2 > rgb.width:
            fill.append(row)
    assert border, "Red Input outline is absent. Check the diagnostic launch arguments."
    return {
        "borderTop": (top + border[0]) / scale_y - y,
        "borderBottom": (top + border[-1] + 1) / scale_y - y,
        "strokeRowsPoints": len(border) / scale_y,
        "fillPoints": len(fill) / scale_y,
        "fieldHeight": field["height"],
    }


def assert_input_geometry(measurement, style, large_text_reference=None):
    top, bottom = measurement["borderTop"], measurement["borderBottom"]
    field_height = measurement["fieldHeight"]
    expected = INPUT_HEIGHTS[style]
    rendered_height = bottom - top
    assert field_height >= 43.5, measurement
    if style == "Sera":
        assert abs(bottom - (field_height + expected) / 2) <= 1.25, measurement
        assert 0.5 <= measurement["strokeRowsPoints"] <= 2.5, measurement
        assert measurement["fillPoints"] == 0, measurement
        return
    assert abs((top + bottom) / 2 - field_height / 2) <= 1.25, measurement
    assert measurement["fillPoints"] >= rendered_height - 5, measurement
    if large_text_reference is None:
        assert abs(rendered_height - expected) <= 1.25, measurement
    else:
        baseline_height = large_text_reference["borderBottom"] - large_text_reference["borderTop"]
        assert rendered_height > baseline_height + 3, (large_text_reference, measurement)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    parser.add_argument("--device", help="Simulator UDID for geometry screenshots")
    parser.add_argument("--bundle", help="Installed bundle identifier for the caller focus fixture")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--input-geometry", type=Path, help="Measure an audit app launched with --theme-input-geometry")
    mode.add_argument("--input-caller-focus", type=Path, help="Verify a public .focused modifier and native editing")
    mode.add_argument("--input-live-focus", type=Path, help="Verify the same native editor survives live theme changes")
    parser.add_argument("--input-large-text", action="store_true",
                        help="Verify the separate accessibility text launch against the saved standard Nova sample")
    parser.add_argument("--input-standard-reference", type=Path,
                        help="Use the standard Nova measurement from a separate geometry output directory")
    args = parser.parse_args()
    if args.input_geometry is not None and args.device is None:
        parser.error("--input-geometry requires --device")
    if args.input_large_text and args.input_geometry is None:
        parser.error("--input-large-text requires --input-geometry")
    if args.input_standard_reference is not None and not args.input_large_text:
        parser.error("--input-standard-reference requires --input-large-text")
    if args.input_caller_focus is not None and not (args.device and args.bundle):
        parser.error("--input-caller-focus requires --device and --bundle")
    if args.input_live_focus is not None and not (args.device and args.bundle):
        parser.error("--input-live-focus requires --device and --bundle")
    client = [args.idb, "--companion", args.companion, "ui"]
    styles = tuple(INPUT_HEIGHTS)
    field_label = "Display name"
    field_key = field_label.casefold()
    initial_name = "Taylor"
    describe = [*client, "describe-all", "--api", "ax"]
    readers = {"legacy": describe, "xctest": [*describe, "--client-type", "xctest", "--format", "complete"]}
    selected_reader = "legacy"
    startup_output = None
    if args.input_geometry is not None:
        size = "accessibility" if args.input_large_text else "standard"
        startup_output = args.input_geometry / f"startup-{size}"
    elif args.input_caller_focus is not None:
        startup_output = args.input_caller_focus / "startup"
    elif args.input_live_focus is not None:
        startup_output = args.input_live_focus / "startup"
    if startup_output is not None:
        startup_output.mkdir(parents=True, exist_ok=True)

    def capture_startup_screen():
        try:
            subprocess.run(["xcrun", "simctl", "io", args.device, "screenshot", str(startup_output / "screen.png")],
                           check=True, timeout=8)
        except (OSError, subprocess.SubprocessError) as error:
            print(f"Theme startup screenshot unavailable: {error}", flush=True)

    def save_startup_readers(payloads):
        for reader, payload in payloads.items():
            (startup_output / f"last-{reader}.json").write_bytes(payload)

    def expect(*labels, preset=None, name=None, name_fragment=None, startup=False):
        nonlocal selected_reader
        deadline = time.monotonic() + (45 if startup else 4)
        expected = {label.casefold() for label in labels}
        compare_readers = startup and startup_output is not None
        attempts = readers if compare_readers else (selected_reader,)
        last_readable = {}
        observed = {}
        errors = {}
        captured_screen = False
        while time.monotonic() < deadline:
            match = None
            for reader in attempts:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    break
                try:
                    query_timeout = min(10 if compare_readers else 18, remaining) if startup else 10
                    payload = subprocess.check_output(
                        readers[reader], timeout=query_timeout, stderr=subprocess.PIPE if startup else None,
                    )
                    decoded = json.loads(payload)
                    rows = list(xctest_elements(decoded["elements"])) if reader == "xctest" else decoded
                except (KeyError, ValueError, subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
                    if not startup:
                        raise
                    if not compare_readers and isinstance(error, subprocess.CalledProcessError) and not any(
                        reason in (error.stderr or b"").lower()
                        for reason in (b"no frontmost application", b"cancellationerror", b"deadline exceeded")
                    ):
                        raise
                    if reader not in errors:
                        print(f"Theme startup AX ({reader}): {error}", flush=True)
                    errors[reader] = str(error)
                    continue
                if compare_readers and reader not in last_readable:
                    (startup_output / f"first-{reader}.json").write_bytes(payload)
                last_readable[reader] = payload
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
                observed[reader] = (
                    f"labels={tuple(elements)}, preset={shown!r}, native Display name fields={len(fields)}, value={value!r}"
                )
                fragment_matches = name_fragment is None or (isinstance(value, str) and name_fragment in value)
                if (expected <= elements.keys() and (preset is None or shown == preset)
                        and (name is None or name == value) and fragment_matches):
                    if args.input_geometry is not None:
                        screen = next((row for row in rows if row.get("type") == "Application" and row.get("frame")), None)
                        if screen is None:
                            continue
                        elements["__screen"] = screen
                    if match is None:
                        match = reader, elements
            if compare_readers and last_readable and not captured_screen:
                capture_startup_screen()
                captured_screen = True
            if match is not None:
                selected_reader, elements = match
                if compare_readers:
                    save_startup_readers(last_readable)
                    print(f"Theme startup selected {selected_reader} AX after exact fixture validation", flush=True)
                return elements
            time.sleep(0.35 if startup else 0.12)
        if compare_readers:
            save_startup_readers(last_readable)
            if not captured_screen:
                capture_startup_screen()
        elif args.input_live_focus is not None:
            for reader, payload in last_readable.items():
                (args.input_live_focus / f"failure-{reader}.json").write_bytes(payload)
        raise AssertionError(
            f"Expected {labels}, preset {preset}, name {name!r}, fragment {name_fragment!r}; "
            f"last readable AX: {observed}; AX errors: {errors}"
        )

    def tap(label, *, from_bottom=None):
        frame = expect(label)[label.casefold()]["frame"]
        x = round(frame["x"] + frame["width"] / 2)
        y = round(frame["y"] + (frame["height"] / 2 if from_bottom is None else frame["height"] - from_bottom))
        tap_point(x, y)

    def tap_point(x, y):
        subprocess.run([*client, "tap", str(x), str(y)], check=True, timeout=10)

    def verify_caller_focus():
        subprocess.run([
            "xcrun", "simctl", "launch", "--terminate-running-process", args.device, args.bundle,
            "--theme-input-caller-focus", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ], check=True, timeout=60)

        def check(stage, phase, starts, ends, focused, *, name=None, fragment=None, startup=False):
            rows = expect(
                field_label, "Focus from caller", f"Caller focus phase: {phase}",
                f"Caller focus binding: {'focused' if focused else 'clear'}",
                f"Native editor: {'active' if focused else 'inactive'}",
                f"Editor lifecycle: {starts} starts, {ends} ends",
                name=name, name_fragment=fragment, startup=startup,
            )
            (args.input_caller_focus / f"{stage}.json").write_text(json.dumps(rows, indent=2), encoding="utf-8")
            print(f"PASS PHASE: {stage} caller focused={focused}; native editing starts={starts}, ends={ends}", flush=True)

        check("ready", "ready", 0, 0, False, name=initial_name, startup=True)
        tap("Focus from caller")
        check("programmatic-focus", "programmatic", 1, 0, True, name=initial_name)
        subprocess.run([*client, "text", "CallerFocusProbe"], check=True, timeout=10)
        check("programmatic-blur", "center", 1, 1, False, fragment="CallerFocusProbe")

        tap(field_label)
        check("center-focus", "center", 2, 1, True, fragment="CallerFocusProbe")
        subprocess.run([*client, "text", "CenterInputProbe"], check=True, timeout=10)
        check("center-blur", "finished", 2, 2, False, fragment="CenterInputProbe")
        print("PASS: caller .focused starts and ends native Input editing, including after one center tap", flush=True)

    def verify_live_theme_focus():
        nonlocal startup_output
        output = args.input_live_focus.resolve()

        def launch_probe(mode, trace):
            trace.write_text("", encoding="utf-8")
            try:
                subprocess.run([
                    "xcrun", "simctl", "launch", "--terminate-running-process", f"--stderr={trace}",
                    args.device, args.bundle, mode, "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                ], check=True, timeout=60)
            except subprocess.TimeoutExpired:
                print(f"Theme {mode} launch timed out; checking the exact native fixture before sending input", flush=True)
                return True
            return False

        def type_marker(marker):
            print(f"Sending paced hardware keys for {marker!r}", flush=True)
            for character in marker:
                usage = ord(character.lower()) - ord("a") + 4
                modifiers = ["--shift"] if character.isupper() else []
                subprocess.run([*client, "key", str(usage), "--duration", "0.14", *modifiers], check=True, timeout=10)

        def native_receipt(trace, route, marker, *, focused=False):
            prefix = f"THEME UIKIT TEXT {route} original=true "
            if focused:
                prefix += "focused=true "
            return any(line.startswith(prefix) and marker in line for line in trace.read_text(encoding="utf-8").splitlines())

        live_startup = startup_output
        startup_output = output / "stock-startup"
        startup_output.mkdir(parents=True, exist_ok=True)
        stock_trace = output / "stock-uikit-text.log"
        stock_labels = (field_label, "Focus stock editor", f"Theme keyboard control app bundle: {args.bundle}")
        try:
            stock_timeout = launch_probe("--theme-input-keyboard-control", stock_trace)
            expect(*stock_labels, "Stock editor: idle", name=initial_name, startup=True)
            if stock_timeout:
                print("Stock launch recovery verified the exact ready fixture and bundle through native AX", flush=True)
            tap("Focus stock editor")
            expect(*stock_labels, "Stock editor: focused", name=initial_name)
            calibration = "HiD"
            type_marker(calibration)
            rows = expect(*stock_labels, "Stock editor: focused", name_fragment=calibration)
            value = rows[field_key]["AXValue"]
            assert len(value) == len(initial_name) + len(calibration) and initial_name in value, value
            assert native_receipt(stock_trace, "stock", calibration, focused=True), "Missing original UIKit stock text receipt"
            (output / "stock-calibrated.json").write_text(json.dumps(rows, indent=2), encoding="utf-8")
            print("CONTROL: paced hardware keys produced mixed-case SwiftUI stock text in the original native editor", flush=True)
        except (AssertionError, OSError, subprocess.SubprocessError) as error:
            raise AssertionError(f"INCONCLUSIVE: the stock keyboard control did not establish native text delivery: {error}") from error
        finally:
            startup_output = live_startup

        live_trace = output / "live-uikit-text.log"
        launch_timed_out = launch_probe("--theme-input-live-focus", live_trace)

        def check(phase, theme, focused, starts, ends, tokens, *, startup=False):
            rows = expect(
                field_label, "Focus default Input", f"Live theme phase: {phase}, app bundle: {args.bundle}",
                f"Input theme: {theme}",
                f"Caller focus binding: {'focused' if focused else 'clear'}",
                f"Native first responder: {'original' if focused else 'none'}",
                f"Editor lifecycle: {starts} starts, {ends} ends", name_fragment=tokens[-1], startup=startup,
            )
            (args.input_live_focus / f"{phase}.json").write_text(json.dumps(rows, indent=2), encoding="utf-8")
            value = rows[field_key]["AXValue"]
            assert len(value) == sum(map(len, tokens)) and all(value.count(token) == 1 for token in tokens), (
                f"Native editor must retain all typed markers; {phase}, expected {tokens}, value={value!r}"
            )
            print(f"PASS PHASE: {phase}, {theme}, caller focused={focused}, starts={starts}, ends={ends}", flush=True)

        tokens = [initial_name]
        check("ready", "default", False, 0, 0, tokens, startup=True)
        if launch_timed_out:
            print("Theme launch recovery verified the exact ready fixture and bundle through native AX", flush=True)
        tap("Focus default Input")
        check("defaultEditing", "default", True, 1, 0, tokens)
        for marker, phase, theme, focused, ends in (
            ("BeforePresetTheme", "presetEditing", "Mira", True, 0),
            ("WhilePresetTheme", "defaultRestored", "default", True, 0),
            ("AfterDefaultTheme", "defaultContinued", "default", True, 0),
            ("ClearDefaultFocus", "finished", "default", False, 1),
        ):
            type_marker(marker)
            tokens.append(marker)
            try:
                check(phase, theme, focused, 1, ends, tokens)
            except AssertionError:
                if native_receipt(live_trace, "live", marker):
                    print(f"UIKit accepted {marker!r} in the original Input; the required theme/focus state did not follow", flush=True)
                else:
                    print(f"INCONCLUSIVE for the theme transition: no original UIKit text receipt for {marker!r}", flush=True)
                raise
            assert native_receipt(live_trace, "live", marker), f"Missing original UIKit Input text receipt for {marker!r}"
        print("PASS: default and preset changes preserve the caller's focus and original native editor", flush=True)

    def measure_input(rows, name, style, reference=None):
        from PIL import Image

        args.input_geometry.mkdir(parents=True, exist_ok=True)
        path = args.input_geometry / f"input-{name}"
        time.sleep(0.15)
        subprocess.run(["xcrun", "simctl", "io", args.device, "screenshot", str(path.with_suffix(".png"))],
                       check=True, timeout=15)
        with Image.open(path.with_suffix(".png")) as image:
            measurement = input_pixel_geometry(image, rows[field_key]["frame"], rows["__screen"]["frame"])
        path.with_suffix(".json").write_text(json.dumps(measurement, indent=2), encoding="utf-8")
        assert_input_geometry(measurement, style, reference)
        print(f"PASS: rendered Input {name} {measurement}")
        return measurement, path.with_suffix(".png")

    def mira_hit_point(rows):
        from PIL import Image

        measurement, image_path = measure_input(rows, "mira-before-edit", "Mira")
        field = rows[field_key]["frame"]
        screen = rows["__screen"]["frame"]
        x = round(field["x"] + field["width"] / 2)
        y = round(field["y"] + field["height"] - 2)
        assert field["y"] + measurement["borderBottom"] < y < field["y"] + field["height"], (
            f"The audit tap must be below the measured paint and inside the 44 pt input: {measurement}, {field}, {y}"
        )
        with Image.open(image_path) as image:
            pixel = image.convert("RGB").getpixel((round((x - screen["x"]) * image.width / screen["width"]),
                                                   round((y - screen["y"]) * image.height / screen["height"])))
        evidence = {"field": field, "screen": screen, "paint": measurement, "tap": {"x": x, "y": y}, "pixel": pixel}
        (args.input_geometry / "mira-edge-tap.json").write_text(json.dumps(evidence, indent=2), encoding="utf-8")
        print(f"Mira outer tap {evidence}", flush=True)
        return x, y

    if args.input_caller_focus is not None:
        verify_caller_focus()
        return
    if args.input_live_focus is not None:
        verify_live_theme_focus()
        return

    initial = expect(
        "Style preset", "Use dark appearance", "Saves: 0", field_label,
        preset="Nova", name=initial_name, startup=True,
    )
    if args.input_large_text:
        reference_path = args.input_standard_reference or args.input_geometry / "input-light-nova.json"
        reference = json.loads(reference_path.read_text(encoding="utf-8"))
        measure_input(initial, "accessibility-nova", "Nova", reference)
        return

    tap("Style preset")
    expect(*styles)
    tap("Mira")
    mira = expect(field_label, preset="Mira", name=initial_name)
    field = mira[field_key]["frame"]
    assert field["height"] >= 43.5, ("Mira", field)
    # At the default text size Mira paints a centered 28 pt input within the touch area.
    # Start editing near the lower touch edge before this field has ever acquired focus.
    if args.input_geometry is None:
        tap(field_label, from_bottom=2)
    else:
        expect("Editor focus starts: 0", field_label, preset="Mira", name=initial_name)
        tap_point(*mira_hit_point(mira))
    marker = "ParityProbe"
    try:
        if args.input_geometry is not None:
            expect("Editor focus starts: 1", field_label, preset="Mira", name=initial_name)
        subprocess.run([*client, "text", marker], check=True, timeout=10)
        edited_name = expect(field_label, name_fragment=marker)[field_key]["AXValue"]
    except (AssertionError, subprocess.SubprocessError):
        if args.input_geometry is not None:
            print("Mira edge activation failed; trying the center separately to diagnose input transport", flush=True)
            try:
                tap(field_label)
                expect("Editor focus starts: 1", field_label, preset="Mira")
                subprocess.run([*client, "text", "ParityCenterControl"], check=True, timeout=10)
                expect(field_label, name_fragment="ParityCenterControl")
                print("CONTROL: the center tap focused Mira and received text; edge failure retained", flush=True)
            except (AssertionError, subprocess.SubprocessError) as error:
                print(f"CONTROL: Mira center could not establish native input: {error}", flush=True)
        raise
    if args.input_geometry is not None:
        tap(field_label)
        expect("Editor focus starts: 1", field_label, preset="Mira", name=edited_name)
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
            if args.input_geometry is not None:
                measure_input(rows, f"{appearance}-{style.lower()}", style)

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
