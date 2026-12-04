"""Compare iOS Full Keyboard Access with a native control and SheetTrigger."""

import argparse
import json
from pathlib import Path
import subprocess
import sys
import time

def indicated_control(image, screen, elements):
    """Find the focused row interior first, then a unique control outline."""
    x_scale = image.width / screen["width"]
    y_scale = image.height / screen["height"]
    filled = []
    outlined = []
    for label in ("Target", "Neighbor"):
        frame = elements[label]["frame"]
        left = max(0, round((frame["x"] + frame["width"] / 4) * x_scale))
        right = min(image.width, round((frame["x"] + frame["width"] * 3 / 4) * x_scale))
        if right <= left:
            continue
        top = max(0, round((frame["y"] + 6) * y_scale))
        bottom = min(image.height, round((frame["y"] + 11) * y_scale))
        if bottom > top:
            interior = image.crop((left, top, right, bottom))
            pixels = tuple(interior.getdata())
            gray = sum(210 <= red <= 240 and max(red, green, blue) - min(red, green, blue) <= 2
                       for red, green, blue in pixels)
            blue_fill = sum(blue >= 240 and blue - red >= 24 and green - red >= 10
                            for red, green, blue in pixels)
            if max(gray, blue_fill) >= interior.width * interior.height * 0.6:
                filled.append(label)
        for edge in (frame["y"], frame["y"] + frame["height"]):
            top = max(0, round((edge - 8) * y_scale))
            bottom = min(image.height, round((edge + 8) * y_scale))
            if bottom <= top:
                continue
            strip = image.crop((left, top, right, bottom))
            blue_count = sum(red <= 105 and blue >= 190 and blue - green >= 45
                             for red, green, blue in strip.getdata())
            if blue_count >= strip.width * y_scale:
                outlined.append(label)
                break
    candidates = filled if len(filled) == 1 else outlined
    return candidates[0] if len(candidates) == 1 else None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--device-class", choices=("iphone", "ipad"), default="iphone")
    scope = parser.add_mutually_exclusive_group()
    scope.add_argument("--combobox", action="store_true")
    scope.add_argument("--edge-sheet", action="store_true")
    scope.add_argument("--select", action="store_true")
    scope.add_argument("--native-control-only", action="store_true",
                       help="Verify the system switch and native Button before a separate interaction audit.")
    parser.add_argument("--recover-native-control", action="store_true",
                        help="After an inert stock Space, relaunch and verify a focus round trip before one Space.")
    args = parser.parse_args()
    if args.edge_sheet and args.device_class != "ipad":
        parser.error("--edge-sheet requires --device-class ipad")
    if args.select and args.device_class != "iphone":
        parser.error("--select requires --device-class iphone")
    if args.recover_native_control and (not args.native_control_only or args.device_class != "iphone"):
        parser.error("--recover-native-control requires --native-control-only on iPhone")
    client = [args.idb, "--companion", args.companion, "ui"]
    sim = ["xcrun", "simctl"]
    language = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    output = args.output
    step = 0
    layout = "regular" if args.device_class == "ipad" else "compact"

    def rows(timeout=10):
        return json.loads(subprocess.check_output([*client, "describe-all", "--api", "ax"], timeout=timeout))

    def snapshot(name):
        nonlocal step
        step += 1
        path = output / f"{step:02d}-{name}"
        screenshot = path.with_suffix(".png")
        subprocess.run([*sim, "io", args.device, "screenshot", str(screenshot)], check=True, timeout=15)
        entries = rows()
        path.with_suffix(".json").write_text(json.dumps(entries, indent=2), encoding="utf-8")
        return screenshot, entries

    def wait_for(*labels, absent=(), timeout=8):
        deadline = time.monotonic() + timeout
        current = set()
        while time.monotonic() < deadline:
            try:
                current = {row.get("AXLabel") for row in rows()} - {None}
            except subprocess.SubprocessError:
                time.sleep(0.4)
                continue
            if set(labels) <= current and set(absent).isdisjoint(current):
                return
            time.sleep(0.4)
        raise AssertionError(f"Expected {labels}, absent {absent}, found {sorted(current)}")

    def tap(frame, *, right_offset=None):
        x = frame["x"] + (frame["width"] / 2 if right_offset is None else frame["width"] - right_offset)
        y = frame["y"] + frame["height"] / 2
        subprocess.run([*client, "tap", str(round(x)), str(round(y))], check=True, timeout=15)
        time.sleep(0.6)

    def settings_row(names, *, scroll=False, switch=False, scroll_from=(), sidebar=False, backtrack=False):
        attempts = 21 if backtrack else 10
        for attempt in range(attempts):
            try:
                entries = rows()
            except subprocess.SubprocessError:
                time.sleep(0.5)
                continue
            screen = next((row["frame"] for row in entries if row.get("type") == "Application"), None)
            if not screen:
                time.sleep(0.5)
                continue
            for row in entries:
                frame = row.get("frame")
                if row.get("AXLabel") not in names or not frame or frame["height"] <= 0:
                    continue
                if switch and row.get("type", "").lower() not in ("switch", "checkbox"):
                    continue
                center = frame["y"] + frame["height"] / 2
                if 65 < center < screen["height"] - 25:
                    return row
            if scroll and attempt + 1 < attempts:
                x = screen["x"] + screen["width"] / 2
                if args.device_class == "ipad" and scroll_from:
                    anchors = [row["frame"] for row in entries if row.get("AXLabel") in scroll_from
                               and row.get("type") != "Application" and row.get("frame")]
                    if anchors:
                        centers = [frame["x"] + frame["width"] / 2 for frame in anchors]
                        x = min(centers) if sidebar else max(centers)
                top = round(screen["y"] + screen["height"] * 0.30)
                bottom = round(screen["y"] + screen["height"] * 0.79)
                if backtrack and attempt >= attempts // 2:
                    top, bottom = bottom, top
                subprocess.run([*client, "swipe", str(round(x)), str(bottom), str(round(x)), str(top), "--duration", "0.35"],
                               check=True, timeout=15)
            time.sleep(0.5)
        raise AssertionError(f"Settings could not locate {names}")

    def wait_for_iphone_settings():
        deadline = time.monotonic() + 45
        applications = []
        while (remaining := deadline - time.monotonic()) > 0:
            try:
                entries = rows(timeout=min(18, remaining))
            except (ValueError, subprocess.SubprocessError) as error:
                print(f"Waiting for native Settings AX ({type(error).__name__})", flush=True)
            else:
                applications = [row.get("AXLabel") for row in entries if row.get("type") == "Application"]
                if applications == ["Settings"]:
                    print("SETTINGS: verified the foreground Settings application", flush=True)
                    return
            time.sleep(0.35)
        raise AssertionError(f"Could not verify foreground Settings. AX applications: {applications}")

    def enable_full_keyboard_access():
        subprocess.run([*sim, "launch", args.device, "com.apple.Preferences", *language], check=True, timeout=60)
        if args.device_class == "iphone":
            wait_for_iphone_settings()
        else:
            wait_for("Settings", timeout=30)
        # The compact Settings list may open below Accessibility.
        accessibility = settings_row(("Accessibility",), scroll=True, scroll_from=("Settings", "General"),
                                     sidebar=True, backtrack=args.device_class == "iphone")
        tap(accessibility["frame"])
        keyboards = ("Keyboards & Typing", "Keyboards")
        if args.device_class == "ipad":
            keyboards += ("Keyboard & Typing", "Keyboard")
        tap(settings_row(keyboards, scroll=True, scroll_from=("Accessibility",))["frame"])
        title = ("Full Keyboard Access", "Full Keyboard Access, Off", "Full Keyboard Access, On")
        tap(settings_row(title, scroll=True, scroll_from=keyboards)["frame"])

        def is_on(toggle):
            if str(toggle.get("AXValue")).lower() not in ("1", "on", "true"):
                return False
            snapshot("settings-fka-verified-on")
            print("PASS: Full Keyboard Access verified On in Settings", flush=True)
            return True

        for offset in (8, 16, 25, 32):
            toggle = settings_row(title, switch=True)
            if is_on(toggle):
                return
            tap(toggle["frame"], right_offset=offset)
        toggle = settings_row(title, switch=True)
        if is_on(toggle):
            return

        # Some iOS 26.2 runs only operate the switch when its thumb is dragged.
        frame = toggle["frame"]
        trailing = frame["x"] + frame["width"]
        y = round(frame["y"] + frame["height"] / 2)
        start, end = round(trailing - 29), round(trailing - 7)
        subprocess.run([*client, "swipe", str(start), str(y), str(end), str(y), "--duration", "0.35"],
                       check=True, timeout=15)
        snapshot("settings-drag-switch")
        for _ in range(6):
            toggle = settings_row(title, switch=True)
            if is_on(toggle):
                return
            time.sleep(0.5)
        raise AssertionError(f"Full Keyboard Access switch did not turn On: {toggle}")

    def launch(mode, *labels):
        edge = mode == "sheet-trigger" and args.edge_sheet
        mode_args = ["--sheet-trigger"] if mode == "sheet-trigger" else []
        launch_args = [*sim, "launch", "--terminate-running-process"]
        if edge:
            launch_args.append(f"--stderr={output.resolve() / 'edge-app-stderr.log'}")
            mode_args.append("--sheet-trigger-edge")
            print("LAUNCH: waiting for the edge Sheet audit to mount before sending keyboard input", flush=True)
        started = subprocess.run(
            [*launch_args, args.device, args.bundle, "--sheet-trigger-fka", *mode_args, *language],
            capture_output=edge, text=edge, check=not edge, timeout=60,
        )
        if edge:
            (output / "edge-launch.log").write_text(started.stdout + started.stderr)
            started.check_returncode()
        try:
            wait_for("Target", "Neighbor", f"Layout: {layout}", "Neighbor actions: 0", *labels, timeout=40)
        except (AssertionError, OSError, ValueError, subprocess.SubprocessError):
            if edge:
                pid = started.stdout.strip().rpartition(": ")[2]
                process = "PID unreported"
                if pid.isdecimal():
                    probe = subprocess.run(["ps", "-p", pid, "-o", "stat="], capture_output=True, text=True, timeout=5)
                    process = f"PID {pid} ({probe.stdout.strip() or 'process exited'})"
                print(f"INCONCLUSIVE: edge Sheet did not mount ({process}); keyboard input was never sent", flush=True)
            raise
        return snapshot(f"{mode}-launch")

    def key(code, name):
        subprocess.run([*client, "key", str(code), "--duration", "0.14"], check=True, timeout=10)
        time.sleep(0.45)
        return snapshot(name)

    def focus_in(capture, target="Target", neighbor="Neighbor"):
        from PIL import Image

        screenshot, entries = capture
        screen = next((row["frame"] for row in entries if row.get("type") == "Application"), None)
        elements = {row["AXLabel"]: row for row in entries if row.get("AXLabel")}
        if screen is None or not {target, neighbor} <= elements.keys():
            return None
        controls = {"Target": elements[target], "Neighbor": elements[neighbor]}
        with Image.open(screenshot) as image:
            return indicated_control(image.convert("RGB"), screen, controls)

    def tab_to_target(mode, target="Target", neighbor="Neighbor", *, expected_focus=None):
        expected = target if expected_focus is None else expected_focus
        for count in range(1, 7):
            focused = focus_in(key(43, f"{mode}-tab-{count}"), target, neighbor)
            print(f"FOCUS: {mode} Tab {count}: {focused or 'no unique highlight'}", flush=True)
            if focused == expected:
                return
        raise AssertionError(f"Tab did not visibly select {expected} in {mode}")

    def require_native_counts(capture, target_count):
        _, entries = capture
        counts = sorted(
            label for row in entries
            if (label := row.get("AXLabel")) and label.startswith(("Target actions:", "Neighbor actions:"))
        )
        expected = ["Neighbor actions: 0", f"Target actions: {target_count}"]
        assert counts == expected, f"Expected the stock counters {expected}, found {counts}"

    def recover_native_control():
        initial = launch("native-recovery", "Target actions: 0")
        require_native_counts(initial, 0)
        if focus_in(initial) != "Target":
            tab_to_target("native-recovery-entry")
        tab_to_target("native-recovery-neighbor", expected_focus="Neighbor")
        tab_to_target("native-recovery-return")
        armed = snapshot("native-recovery-before-space")
        require_native_counts(armed, 0)
        assert focus_in(armed) == "Target", "Stock Target lost focus before Space"
        key(44, "native-recovery-space")
        wait_for("Target actions: 1", "Neighbor actions: 0")
        require_native_counts(snapshot("native-recovery-activation-confirmed"), 1)
        print("PASS: stock hardware focus moved to Neighbor and back to Target before one Space activation", flush=True)

    def native_control():
        launch("native", "Target actions: 0")
        tab_to_target("native")
        wait_for("Target actions: 0", "Neighbor actions: 0")
        key(44, "native-space")
        try:
            wait_for("Target actions: 1", "Neighbor actions: 0")
        except AssertionError as error:
            if not args.recover_native_control:
                raise
            failed = snapshot("native-first-attempt-failed")
            require_native_counts(failed, 0)
            print(f"CONTROL: first stock Space had no effect ({error}); relaunching for a fresh trial", flush=True)
            recover_native_control()
            return
        snapshot("native-activation-confirmed")
        print("PASS: hardware Tab and Space activated the plain SwiftUI Button exactly once", flush=True)

    def sheet_trigger():
        launch("sheet-trigger", "Sheet dismissals: 0")
        tab_to_target("sheet-trigger")
        wait_for("Sheet dismissals: 0", "Neighbor actions: 0", absent=("Sheet focus audit",))
        key(44, "sheet-trigger-space")
        wait_for("Sheet focus audit", "Done", "Sheet audit content")
        print("PASS: hardware Tab and Space opened the Sheet through the public SheetTrigger", flush=True)

        key(41, "sheet-escape")
        method = "Escape"
        try:
            wait_for("Sheet dismissals: 1", "Neighbor actions: 0", absent=("Sheet focus audit",))
        except AssertionError:
            done = next((row for row in rows() if row.get("AXLabel") == "Done"), None)
            if done is None:
                raise
            tap(done["frame"])
            wait_for("Sheet dismissals: 1", "Neighbor actions: 0", absent=("Sheet focus audit",))
            method = "Done touch after Escape did not close"
        restored = focus_in(snapshot("sheet-dismissed"))
        print(f"FOCUS: after {method}: {restored or 'no unique highlight'}", flush=True)

        key(44, "sheet-reopen-space-without-tab")
        try:
            wait_for("Sheet focus audit", "Done")
        except AssertionError:
            print("OBSERVED: Space without Tab did not reopen after dismissal", flush=True)
        else:
            snapshot("sheet-reopened")
            print("PASS: Space without Tab reopened from the same SheetTrigger after dismissal", flush=True)

    def edge_sheet_trigger():
        title = "Sheet focus audit"
        close = "Close"
        panel_content = "Sheet audit content"
        panel_layout = "Panel layout: regular"
        panel_labels = (title, close, panel_content, panel_layout)
        launch("sheet-trigger", "Sheet dismissals: 0")
        tab_to_target("edge-sheet-trigger")
        wait_for("Sheet dismissals: 0", "Neighbor actions: 0", absent=panel_labels)

        for opening in (1, 2):
            label = "edge-sheet-space" if opening == 1 else "edge-sheet-reopen-space-without-tab"
            key(44, label)
            wait_for(*panel_labels, absent=("Target", "Neighbor"))
            _, entries = snapshot(f"edge-sheet-open-{opening}")
            screen = next(row["frame"] for row in entries if row.get("type") == "Application")
            frames = {row.get("AXLabel"): row.get("frame") for row in entries}
            for name in panel_labels:
                frame = frames[name]
                assert frame["x"] + frame["width"] / 2 > screen["x"] + screen["width"] / 2, (
                    f"Expected {name!r} in the trailing Sheet on regular iPad: {frame}"
                )

            key(41, f"edge-sheet-escape-{opening}")
            dismissal = f"Sheet dismissals: {opening}"
            wait_for("Target", "Neighbor", "Layout: regular", dismissal, "Neighbor actions: 0", absent=panel_labels)
            capture = snapshot(f"edge-sheet-dismissed-{opening}")
            counts = [row["AXLabel"] for row in capture[1] if (row.get("AXLabel") or "").startswith("Sheet dismissals:")]
            assert counts == [dismissal], f"Expected exactly {opening} dismissal callbacks, found {counts}"
            print(f"FOCUS: iPad edge Sheet after Escape {opening}: {focus_in(capture) or 'no unique highlight'}", flush=True)

        print("PASS: iPad Tab and Space opened the edge Sheet, Escape closed each presentation exactly once, "
              "and Space without Tab reopened the same trigger", flush=True)

    def combobox_trigger():
        subprocess.run([*sim, "launch", "--terminate-running-process", args.device, args.bundle,
                        "--choice-groups-interaction", *language], check=True, timeout=60)
        target, neighbor = "Grouped Combobox", "Grouped multi-select"
        wait_for(target, neighbor, "Grouped Select", timeout=40)
        data = Path(subprocess.check_output([*sim, "get_app_container", args.device, args.bundle, "data"],
                                            text=True, timeout=10).strip())
        trace = data / "Documents" / "choice-key-events.log"

        def read_trace():
            return trace.read_text().splitlines() if trace.is_file() else []

        def wait_for_event(event, start):
            deadline = time.monotonic() + 8
            while time.monotonic() < deadline:
                if any(line.startswith(event) for line in read_trace()[start:]):
                    return
                time.sleep(0.1)
            raise AssertionError(f"Expected {event!r}; trace tail: {read_trace()[-20:]!r}")

        initial = len(read_trace())
        tab_to_target("combobox", target, neighbor)
        assert not any(line == "search attached=true" for line in read_trace()[initial:])
        key(44, "combobox-space")
        wait_for_event("search attached=true", initial)
        wait_for_event("search editing began", initial)
        print("PASS: hardware Tab and Space opened the grouped Combobox and focused search", flush=True)

        before_escape = len(read_trace())
        key(41, "combobox-escape")
        wait_for_event("search attached=false", before_escape)
        assert not any(line.startswith("fixture single choice=") for line in read_trace()[initial:])
        print("PASS: hardware Escape closed the grouped Combobox without changing selection", flush=True)

    def select_trigger():
        driver = Path(__file__).with_name("verify_choice_groups.py")
        failed = []
        for mode, flags in (("native-menu", ["--native-select-control"]), ("grouped-select", [])):
            print(f"SELECT FKA: {mode}", flush=True)
            try:
                subprocess.run(
                    [*sim, "launch", "--terminate-running-process", args.device, args.bundle,
                     "--choice-groups-interaction", *flags, *language], check=True, timeout=60,
                )
                wait_for("Grouped Select", "Grouped multi-select", "Select: none", timeout=40)
                tab_to_target(mode, "Grouped Select", "Grouped multi-select")
                subprocess.run(
                    [sys.executable, str(driver), "--idb", args.idb, "--companion", args.companion,
                     "--device", args.device, "--select-keyboard-output", str(output / mode),
                     "--select-open-with-space"], check=True, timeout=90,
                )
            except (AssertionError, KeyError, OSError, ValueError, subprocess.SubprocessError) as failure:
                print(f"FAIL: {mode}: {failure}", flush=True)
                failed.append(mode)
                try:
                    snapshot(f"{mode}-failed")
                except (OSError, ValueError, subprocess.SubprocessError) as capture_failure:
                    print(f"Could not capture {mode} failure: {capture_failure}", flush=True)
        if failed:
            raise AssertionError(f"Select FKA failures: {', '.join(failed)}")

    output.mkdir(parents=True, exist_ok=True)
    try:
        enable_full_keyboard_access()
        native_control()
    except (AssertionError, KeyError, OSError, ValueError, subprocess.SubprocessError):
        print("INCONCLUSIVE: Settings or native control did not establish a positive FKA comparison", flush=True)
        raise
    if args.native_control_only:
        return
    if args.combobox:
        combobox_trigger()
    elif args.edge_sheet:
        edge_sheet_trigger()
    elif args.select:
        select_trigger()
    else:
        sheet_trigger()


if __name__ == "__main__":
    main()
