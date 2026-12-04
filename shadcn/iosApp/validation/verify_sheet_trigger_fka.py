"""Compare iOS Full Keyboard Access with a native control and SheetTrigger."""

import argparse
import json
from pathlib import Path
import subprocess
import time

from PIL import Image

from simulator_audit_process import SimulatorAuditProcess


def is_blue_focus_outline(pixel):
    red, green, blue = pixel
    return red <= 105 and blue >= 190 and blue - green >= 45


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
            blue_count = sum(is_blue_focus_outline(pixel) for pixel in strip.getdata())
            if blue_count >= strip.width * y_scale:
                outlined.append(label)
                break
    candidates = filled if len(filled) == 1 else outlined
    return candidates[0] if len(candidates) == 1 else None


def hardware_press_interval(trace, usage):
    observed = []
    for row in trace:
        fields = row.split()
        if len(fields) >= 7 and fields[0] == "SHEET_KEY_ROUTE" and fields[3:6] == ["window", "press", f"usage={usage}"]:
            observed.append((fields[6], float(fields[1])))
    if [phase for phase, _ in observed] != ["phase=0", "phase=3"]:
        return None
    return observed[1][1] - observed[0][1]


def home_settings_icon(entries, screen):
    candidates = []
    pending = [entries]
    while pending:
        entry = pending.pop()
        if isinstance(entry, list):
            pending.extend(entry)
        elif isinstance(entry, dict):
            pending.extend(entry.get(key, []) for key in ("elements", "children"))
            label = entry.get("AXLabel") or entry.get("label")
            kind = str(entry.get("type", "")).removeprefix("XCUIElementType").lower()
            frame = entry.get("frame")
            if (label != "Settings" or kind not in ("button", "icon") or entry.get("enabled") is False
                    or not isinstance(frame, dict) or not all(isinstance(frame.get(key), (int, float))
                                                             for key in ("x", "y", "width", "height"))):
                continue
            x, y, width, height = (frame[key] for key in ("x", "y", "width", "height"))
            if (0 < width <= screen["width"] / 4 and 0 < height <= screen["height"] / 4
                    and screen["x"] <= x <= screen["x"] + screen["width"] - width
                    and screen["y"] <= y <= screen["y"] + screen["height"] - height):
                if frame not in candidates:
                    candidates.append(frame)
    return candidates[0] if len(candidates) == 1 else None


def visible_home_settings_icon(image, screen, observations):
    """Locate a gray Settings glyph above its unique label in the recorded four-app grid."""
    if abs(image.width / image.height - screen["width"] / screen["height"]) > 0.01:
        return None
    centers = {}
    for label in ("Files", "Reminders", "News", "Settings"):
        matches = [row for row in observations if row["text"] == label and row["confidence"] >= 0.75]
        if len(matches) != 1:
            return None
        row = matches[0]
        if not (0.004 <= row["height"] <= 0.018 and 0.01 <= row["width"] <= 0.12):
            return None
        centers[label] = ((row["x"] + row["width"] / 2) * image.width,
                          (row["y"] + row["height"] / 2) * image.height)
    files, reminders, news, settings = (centers[label] for label in ("Files", "Reminders", "News", "Settings"))
    spacing = settings[1] - files[1]
    if not (image.height * 0.07 <= spacing <= image.height * 0.18
            and abs(files[0] - settings[0]) < spacing * 0.12
            and abs(files[1] - reminders[1]) < spacing * 0.12
            and abs(settings[1] - news[1]) < spacing * 0.12
            and 0.7 * spacing < min(reminders[0] - files[0], settings[0] - news[0])
            and max(reminders[0] - files[0], settings[0] - news[0]) < 1.4 * spacing):
        return None
    x, y = settings[0], settings[1] - spacing / 3
    radius = spacing * 0.12
    box = tuple(round(value) for value in (x - radius, y - radius, x + radius, y + radius))
    if not (0 <= box[0] < box[2] <= image.width and 0 <= box[1] < box[3] <= image.height):
        return None
    glyph = image.convert("RGB").crop(box)
    gray = [red for red, green, blue in glyph.getdata() if max(red, green, blue) - min(red, green, blue) <= 12]
    count = glyph.width * glyph.height
    if (len(gray) < count * 0.85 or sum(75 <= value <= 155 for value in gray) < count * 0.15
            or sum(195 <= value <= 255 for value in gray) < count * 0.15):
        return None
    # tap() takes a logical frame. The screenshot and simulator AX frame have different scales.
    return {"x": screen["x"] + x * screen["width"] / image.width,
            "y": screen["y"] + y * screen["height"] / image.height, "width": 0, "height": 0}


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
    parser.add_argument("--compare-system-sheet", action="store_true",
                        help="Also verify a real system Sheet on the same iPad.")
    parser.add_argument("--compare-uikit-edge", action="store_true",
                        help="Also verify the diagnostic UIKit-hosted edge panel on the same iPad.")
    parser.add_argument("--compare-edge-without-trigger-focus", action="store_true",
                        help="Also test the custom edge Sheet without its explicit trigger focus wrapper.")
    parser.add_argument("--verify-uikit-edge-binding-veto", action="store_true",
                        help="Verify the animated UIKit owner and a controlled dismissal veto.")
    parser.add_argument("--verify-swiftui-cover", action="store_true",
                        help="Verify a transparent SwiftUI cover preserves caller environment and dismissal veto.")
    parser.add_argument("--verify-swiftui-cover-programmatic", action="store_true",
                        help="Also audit caller state, animated reversal, and SwiftUI dismiss().")
    parser.add_argument("--verify-swiftui-cover-generation", action="store_true",
                        help="Add stock DismissAction and generation-aware completion controls.")
    parser.add_argument("--verify-swiftui-cover-epoch", action="store_true",
                        help="Run the calibrated stock D shortcut and both reversal controls only.")
    parser.add_argument("--verify-swiftui-stable-cover", action="store_true",
                        help="Test native dismiss and visual reversal in the independently mounted cover.")
    parser.add_argument("--verify-swiftui-stable-cover-first-mount", action="store_true",
                        help="Test early close and reassertion before the stable cover content appears.")
    parser.add_argument("--compare-stable-reopen-openers", action="store_true",
                        help="Compare stock UIKit and SheetTrigger after native dismissal in the same stable cover.")
    parser.add_argument("--compare-native-cover-reopen", action="store_true",
                        help="Compare native sheet, native full-screen cover and stable cover with one UIKit opener.")
    parser.add_argument("--compare-stable-touch-start", action="store_true",
                        help="Compare plain and matched stock covers, then audit stable cover keyboard and touch startup separately.")
    args = parser.parse_args()
    if args.edge_sheet and args.device_class != "ipad":
        parser.error("--edge-sheet requires --device-class ipad")
    if args.compare_system_sheet and not args.edge_sheet:
        parser.error("--compare-system-sheet requires --edge-sheet")
    if args.compare_edge_without_trigger_focus and not args.edge_sheet:
        parser.error("--compare-edge-without-trigger-focus requires --edge-sheet")
    if args.compare_uikit_edge and not args.compare_system_sheet:
        parser.error("--compare-uikit-edge requires --compare-system-sheet")
    if args.verify_uikit_edge_binding_veto and not args.edge_sheet:
        parser.error("--verify-uikit-edge-binding-veto requires --edge-sheet")
    if args.verify_swiftui_cover and not args.edge_sheet:
        parser.error("--verify-swiftui-cover requires --edge-sheet")
    if args.verify_swiftui_cover_programmatic and not args.verify_swiftui_cover:
        parser.error("--verify-swiftui-cover-programmatic requires --verify-swiftui-cover")
    if args.verify_swiftui_cover_generation and not args.verify_swiftui_cover_programmatic:
        parser.error("--verify-swiftui-cover-generation requires --verify-swiftui-cover-programmatic")
    if args.verify_swiftui_cover_epoch and not args.edge_sheet:
        parser.error("--verify-swiftui-cover-epoch requires --edge-sheet")
    if args.verify_swiftui_stable_cover and not args.edge_sheet:
        parser.error("--verify-swiftui-stable-cover requires --edge-sheet")
    if args.verify_swiftui_stable_cover_first_mount and not args.edge_sheet:
        parser.error("--verify-swiftui-stable-cover-first-mount requires --edge-sheet")
    if args.compare_stable_reopen_openers and not args.edge_sheet:
        parser.error("--compare-stable-reopen-openers requires --edge-sheet")
    if args.compare_native_cover_reopen and not args.edge_sheet:
        parser.error("--compare-native-cover-reopen requires --edge-sheet")
    if args.compare_stable_touch_start and not args.edge_sheet:
        parser.error("--compare-stable-touch-start requires --edge-sheet")
    client = [args.idb, "--companion", args.companion, "ui"]
    sim = ["xcrun", "simctl"]
    settings_bundle = "com.apple.Preferences"
    language = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    output = args.output
    step = 0
    layout = "regular" if args.device_class == "ipad" else "compact"

    def rows(timeout=10):
        return json.loads(subprocess.check_output([*client, "describe-all", "--api", "ax"], timeout=timeout))

    def snapshot(name, *, retry_settings_ax=False, retry_reopen_ax=False):
        nonlocal step
        step += 1
        suffixes = ("", "-ax-retry") if retry_settings_ax or retry_reopen_ax else ("",)
        for suffix in suffixes:
            path = output / f"{step:02d}-{name}{suffix}"
            screenshot = path.with_suffix(".png")
            subprocess.run([*sim, "io", args.device, "screenshot", str(screenshot)], check=True, timeout=15)
            try:
                # SpringBoard's first AX response can exceed the usual timeout under simulator load.
                entries = rows(timeout=20 if retry_settings_ax else 10)
            except subprocess.TimeoutExpired:
                print(f"AX: timed out for {path.name}; retained {screenshot.name}", flush=True)
                if suffix or not (retry_settings_ax or retry_reopen_ax):
                    raise
                print(f"AX: retrying the {name} snapshot once without UI input", flush=True)
                continue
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

    def settings_row(names, *, scroll=False, switch=False, scroll_from=(), sidebar=False):
        for _ in range(10):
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
                label = row.get("AXLabel") or ""
                if not any(label == name or label.startswith(f"{name}, ") for name in names):
                    continue
                if not frame or frame["height"] <= 0:
                    continue
                if switch and row.get("type", "").lower() not in ("switch", "checkbox"):
                    continue
                center = frame["y"] + frame["height"] / 2
                if 65 < center < screen["height"] - 25:
                    return row
            if scroll:
                x = screen["x"] + screen["width"] / 2
                if args.device_class == "ipad" and scroll_from:
                    anchors = [row["frame"] for row in entries if row.get("AXLabel") in scroll_from
                               and row.get("type") != "Application" and row.get("frame")]
                    if anchors:
                        centers = [frame["x"] + frame["width"] / 2 for frame in anchors]
                        x = min(centers) if sidebar else max(centers)
                top = round(screen["y"] + screen["height"] * 0.30)
                bottom = round(screen["y"] + screen["height"] * 0.79)
                subprocess.run([*client, "swipe", str(round(x)), str(bottom), str(round(x)), str(top), "--duration", "0.35"],
                               check=True, timeout=15)
            time.sleep(0.5)
        raise AssertionError(f"Settings could not locate {names}")

    def open_settings_from_ipad_home():
        def settings_application(entries):
            return any(row.get("type") == "Application" and row.get("AXLabel") == "Settings" for row in entries)

        def confirm_settings_application():
            last = []
            for _ in range(4):
                try:
                    last = rows(timeout=5)
                except subprocess.SubprocessError:
                    last = []
                if settings_application(last):
                    print("SETTINGS: verified Settings application after Home Screen tap", flush=True)
                    break
                time.sleep(0.5)
            (output / "settings-home-open-confirmation.json").write_text(json.dumps(last, indent=2), encoding="utf-8")
            if not settings_application(last):
                raise AssertionError("Home Screen tap did not open the native Settings application")

        for page in range(1, 4):
            screenshot, entries = snapshot(f"settings-home-page-{page}", retry_settings_ax=True)
            if settings_application(entries):
                return
            application = next((row for row in entries if row.get("type") == "Application"), None)
            if not application or not application.get("frame"):
                break
            screen = application["frame"]
            icon = home_settings_icon(entries, screen)
            route = "AX"
            if icon is None:
                try:
                    alternate = json.loads(subprocess.check_output(
                        [*client, "describe-all", "--api", "ax", "--client-type", "xctest", "--format", "complete"],
                        timeout=12,
                    ))
                    screenshot.with_suffix(".xctest.json").write_text(json.dumps(alternate, indent=2), encoding="utf-8")
                    icon = home_settings_icon(alternate, screen)
                    route = "XCTest AX"
                except (subprocess.SubprocessError, json.JSONDecodeError) as error:
                    print(f"SETTINGS: Home Screen page {page} XCTest AX unavailable ({type(error).__name__})", flush=True)
            if icon is None:
                recognition = Path(__file__).with_name("recognize_simulator_home_labels.swift")
                try:
                    observations = json.loads(subprocess.check_output(
                        ["xcrun", "swift", str(recognition), str(screenshot)], timeout=20,
                    ))
                    screenshot.with_suffix(".vision.json").write_text(json.dumps(observations, indent=2), encoding="utf-8")
                    with Image.open(screenshot) as image:
                        icon = visible_home_settings_icon(image, screen, observations)
                    route = "Vision Home Screen grid and Settings glyph"
                except (subprocess.SubprocessError, json.JSONDecodeError) as error:
                    print(f"SETTINGS: Home Screen page {page} Vision unavailable ({type(error).__name__})", flush=True)
            if icon is not None:
                print(f"SETTINGS: Home Screen page {page} Settings target from {route}: {icon}", flush=True)
                tap(icon)
                confirm_settings_application()
                return
            if page == 3:
                break
            y = round(screen["y"] + screen["height"] * 0.55)
            start = round(screen["x"] + screen["width"] * 0.24)
            end = round(screen["x"] + screen["width"] * 0.80)
            subprocess.run([*client, "swipe", str(start), str(y), str(end), str(y), "--duration", "0.35"],
                           check=True, timeout=15)
            time.sleep(0.6)
        raise AssertionError("Settings did not appear on the iPad simulator Home Screen")

    def open_ipad_accessibility():
        try:
            frame = settings_row(("Accessibility",))["frame"]
        except AssertionError:
            # The ordinary AX tree can expose the Sidebar without its visible rows.
            _, entries = snapshot("settings-ipad-sidebar-fallback")
            sidebar = next((row["frame"] for row in entries if row.get("type") == "Group"
                            and row.get("AXLabel") == "Sidebar" and row.get("frame")), None)
            if sidebar is None:
                raise AssertionError("Expected the iPad Settings sidebar before locating Accessibility")
            entries = json.loads(subprocess.check_output(
                [*client, "describe-all", "--api", "ax", "--client-type", "xctest", "--match", "Accessibility"],
                timeout=20,
            ))
            (output / "settings-ipad-sidebar-automation.json").write_text(
                json.dumps(entries, indent=2), encoding="utf-8",
            )
            for row in entries:
                label = row.get("AXLabel") or ""
                frame = row.get("frame")
                if row.get("type") != "Button" or not frame or min(frame["width"], frame["height"]) <= 0:
                    continue
                if label != "Accessibility" and not label.startswith("Accessibility, "):
                    continue
                x = frame["x"] + frame["width"] / 2
                y = frame["y"] + frame["height"] / 2
                if (sidebar["x"] <= x < sidebar["x"] + sidebar["width"]
                        and sidebar["y"] <= y < sidebar["y"] + sidebar["height"]):
                    break
            else:
                raise AssertionError("Expected an Accessibility button in the iPad Settings sidebar")
        tap(frame)

        for _ in range(4):
            try:
                entries = rows()
            except subprocess.SubprocessError:
                time.sleep(0.5)
                continue
            labels = {(row.get("type"), row.get("AXLabel")) for row in entries}
            if ("Application", "Settings") in labels and (
                ("Heading", "Accessibility") in labels or ("Button", "VoiceOver") in labels
            ):
                print("SETTINGS: verified the iPad Accessibility pane", flush=True)
                return
            time.sleep(0.5)
        snapshot("settings-accessibility-pane-unconfirmed")
        raise AssertionError("Expected the iPad Accessibility detail pane before choosing Keyboard")

    def enable_full_keyboard_access():
        launch_settings = [*sim, "launch", args.device, settings_bundle, *language]
        try:
            subprocess.run(launch_settings, check=True, timeout=60)
        except subprocess.TimeoutExpired:
            if args.device_class == "ipad":
                print("Settings launch timed out. Looking for Settings on the iPad Home Screen.", flush=True)
                open_settings_from_ipad_home()
            else:
                print("Settings launch timed out after simulator boot. Retrying once.", flush=True)
                subprocess.run(launch_settings, check=True, timeout=60)
        if args.device_class == "ipad":
            open_ipad_accessibility()
        else:
            tap(settings_row(("Accessibility",), scroll=True, scroll_from=("Settings", "General"), sidebar=True)["frame"])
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

    programmatic_prefix = "swiftui-edge-cover-programmatic-"
    stable_prefix = "swiftui-edge-cover-stable-"

    def launch(mode, *labels):
        evidence = mode
        matched_edge_host = mode.endswith("-matched-edge-host")
        mode = mode.removesuffix("-touch-start").removesuffix("-matched-edge-host")
        veto = mode == "uikit-edge-veto"
        programmatic = mode.removeprefix(programmatic_prefix) if mode.startswith(programmatic_prefix) else None
        stable_cover = mode.startswith(stable_prefix)
        uikit_opener = mode.endswith("-uikit-opener")
        if stable_cover:
            programmatic = mode.removeprefix(stable_prefix).removesuffix("-uikit-opener").removesuffix("-sheet-trigger")
        generation_guard = programmatic == "reversal-generation"
        stock_system = mode.startswith("stock-system-dismiss-")
        stock_fullscreen = mode.startswith("stock-fullscreen-dismiss-")
        stock_presentation = stock_system or stock_fullscreen
        guarded_cover = mode == "swiftui-edge-cover-guarded" or programmatic is not None
        cover = mode == "swiftui-edge-cover" or guarded_cover
        uikit = mode == "uikit-edge-sheet" or veto
        bypass_focus = mode == "edge-without-trigger-focus"
        edge = uikit or cover or bypass_focus or (mode == "sheet-trigger" and args.edge_sheet)
        system = mode == "system-sheet"
        captured = edge or system or stock_presentation
        mode_args = ["--sheet-trigger"] if mode == "sheet-trigger" or edge or system else []
        launch_args = [*sim, "launch", "--terminate-running-process"]
        if edge:
            mode_args.append("--sheet-trigger-edge")
            print("LAUNCH: waiting for the edge Sheet audit to mount before sending keyboard input", flush=True)
        if uikit:
            mode_args.append("--sheet-trigger-uikit-owner")
        if veto:
            mode_args.append("--sheet-trigger-uikit-binding-veto")
        if cover:
            mode_args.append("--sheet-trigger-swiftui-cover")
        if guarded_cover:
            mode_args.append("--sheet-cover-filter-accepted-writeback")
        if stable_cover:
            mode_args.append("--sheet-stable-cover")
            if programmatic in ("mount-close", "mount-reassert"):
                mode_args.append("--sheet-stable-cover-first-mount")
        if programmatic:
            mode_args.append(f"--sheet-cover-programmatic={programmatic.removesuffix('-generation')}")
        if generation_guard:
            mode_args.append("--sheet-cover-generation-completion")
        if stock_presentation:
            mode_args.append("--sheet-stock-fullscreen-dismiss" if stock_fullscreen else "--sheet-stock-system-dismiss")
            if matched_edge_host:
                mode_args.append("--sheet-stock-matched-edge-host")
            if not uikit_opener:
                mode_args.append("--sheet-stock-native-control")
        if ((stable_cover and programmatic == "native-dismiss") or mode == "stock-system-dismiss-touch"
                or (stock_presentation and uikit_opener)):
            mode_args.append("--sheet-reopen-route-trace")
        if uikit_opener:
            mode_args.append("--sheet-stock-uikit-opener")
        if bypass_focus:
            mode_args.append("--sheet-trigger-edge-without-focus-restoration")
        if system:
            mode_args.append("--sheet-trigger-system-control")
            print("LAUNCH: waiting for the system Sheet control before sending keyboard input", flush=True)
        if captured:
            if veto or cover or stock_presentation:
                prefix = evidence
            elif uikit:
                prefix = "uikit-edge"
            elif bypass_focus:
                prefix = "edge-without-trigger-focus"
            else:
                prefix = "edge" if edge else "system"
            launch_args.append(f"--stderr={output.resolve() / f'{prefix}-app-stderr.log'}")
        started = subprocess.run(
            [*launch_args, args.device, args.bundle, "--sheet-trigger-fka", *mode_args, *language],
            capture_output=captured, text=captured, check=not captured, timeout=60,
        )
        if captured:
            (output / f"{prefix}-launch.log").write_text(started.stdout + started.stderr)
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
        return snapshot(f"{evidence}-launch")

    def send_key(code, name, *, duration=0.14):
        if args.edge_sheet:
            print(f"SENDING HID: epoch={time.time():.3f} usage={code} stage={name} duration={duration:.2f}", flush=True)
        subprocess.run([*client, "key", str(code), "--duration", str(duration)], check=True, timeout=10)
        time.sleep(0.45)

    def key(code, name, *, duration=0.14):
        send_key(code, name, duration=duration)
        return snapshot(name)

    def uikit_opener_identities(trace):
        marker = " stock UIKit opener primary identity="
        return [line.split(marker, 1)[1] for line in trace if marker in line]

    def first_space_with_trace(name, opener, opener_action, trace_path):
        before = snapshot(f"{name}-before-first-space", retry_reopen_ax=True)
        trace = trace_path.read_text().splitlines()
        settled = [line for line in trace if " close settled " in line]
        if settled:
            print(settled[-1], flush=True)
        identities = uikit_opener_identities(trace)
        if identities:
            original = identities[0]
            original_focus = bool(settled and f"focus={original} " in settled[-1])
            original_responder = bool(settled and f"firstResponder={original} " in settled[-1])
            print(f"REOPEN {name}: original UIKit opener {original} "
                  f"restoredFocus={original_focus} restoredFirstResponder={original_responder}", flush=True)
        print(f"REOPEN {opener}: pre-Space FKA outline {focus_in(before) or 'not visible'}", flush=True)
        stage = f"{name}-reopen-space-without-tab"
        send_key(44, stage)
        try:
            after = snapshot(stage, retry_reopen_ax=True)
            print(f"REOPEN {opener}: post-Space FKA outline {focus_in(after) or 'not visible'}", flush=True)
        finally:
            after_trace = trace_path.read_text().splitlines()[len(trace):]
            print(f"REOPEN {opener}: actions={sum(opener_action in row for row in after_trace)}, "
                  f"public accessibilityActivate calls={sum('accessibilityActivate began' in row for row in after_trace)}",
                  flush=True)

    def focus_in(capture, target="Target", neighbor="Neighbor"):
        screenshot, entries = capture
        screen = next((row["frame"] for row in entries if row.get("type") == "Application"), None)
        elements = {row["AXLabel"]: row for row in entries if row.get("AXLabel")}
        if screen is None or not {target, neighbor} <= elements.keys():
            return None
        controls = {"Target": elements[target], "Neighbor": elements[neighbor]}
        with Image.open(screenshot) as image:
            return indicated_control(image.convert("RGB"), screen, controls)

    def tab_to_target(mode, target="Target", neighbor="Neighbor"):
        for count in range(1, 7):
            capture = key(43, f"{mode}-tab-{count}")
            focused = focus_in(capture, target, neighbor)
            print(f"FOCUS: {mode} Tab {count}: {focused or 'no unique highlight'}", flush=True)
            if focused == "Target":
                return capture
        raise AssertionError(f"Tab did not visibly select Target in {mode}")

    def foreground_name(capture):
        return next((row.get("AXLabel") for row in capture[1] if row.get("type") == "Application"), None)

    def native_control(stock=False):
        scenario = "stock-native" if stock else "native"
        process = SimulatorAuditProcess(args.device, args.bundle, output / f"{scenario}-process")

        def require_foreground(stage, capture, expected):
            name = foreground_name(capture)
            print(f"FOREGROUND: {scenario} {stage}: {name or 'no AX application'} (PID {process.pid})", flush=True)
            process.require_running()
            if name != expected:
                raise AssertionError(f"Native Button lost foreground at {stage}: expected {expected!r}, got {name!r}")

        try:
            mode = ["--sheet-stock-native-control"] if stock else []
            process.launch("--sheet-trigger-fka", *mode)
            wait_for("Target", "Neighbor", f"Layout: {layout}", "Target actions: 0", "Neighbor actions: 0", timeout=40)
            launched = snapshot(f"{scenario}-launch")
            app_name = foreground_name(launched)
            if not app_name or not {"Target", "Neighbor"} <= {row.get("AXLabel") for row in launched[1]}:
                raise AssertionError("Native Button launch did not identify its foreground application")
            require_foreground("launch", launched, app_name)
            process.ready()
            require_foreground("Tab", tab_to_target(scenario), app_name)
            wait_for("Target actions: 0", "Neighbor actions: 0")
            require_foreground("Space", key(44, f"{scenario}-space"), app_name)
            wait_for("Target actions: 1", "Neighbor actions: 0")
            activated = snapshot(f"{scenario}-activation-confirmed")
            require_foreground("activation", activated, app_name)
            assert {"Target actions: 1", "Neighbor actions: 0"} <= {row.get("AXLabel") for row in activated[1]}, (
                "Native Button did not retain exactly one Target action and zero Neighbor actions"
            )
        except (AssertionError, KeyError, OSError, ValueError, subprocess.SubprocessError):
            process.capture_failure()
            raise
        if stock:
            print("PASS: hardware Tab and Space activated the stock SwiftUI Button exactly once", flush=True)
        else:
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

    animated_cycle = [
        "UIKIT EDGE AUDIT: presented", "UIKIT EDGE MOTION: showing",
        "UIKIT EDGE MOTION: hiding", "UIKIT EDGE AUDIT: dismissed",
    ]

    def require_owner_trace(name, expected):
        trace = (output / f"{name}-app-stderr.log").read_text().splitlines()
        events = [line for line in trace if line.startswith(
            ("UIKIT EDGE AUDIT: ", "UIKIT EDGE MOTION: ", "SWIFTUI EDGE COVER: "))]
        assert events == expected, f"Expected presentation owner sequence {expected}, got {events}"

    def edge_sheet_trigger(*, uikit=False, bypass_focus=False):
        if uikit:
            prefix = "uikit-edge-sheet"
        elif bypass_focus:
            prefix = "edge-without-trigger-focus"
        else:
            prefix = "edge-sheet"
        title = "Sheet focus audit"
        close = "Close"
        panel_content = "Sheet audit content"
        panel_layout = "Panel layout: regular"
        panel_labels = (title, close, panel_content, panel_layout)
        launch(prefix if uikit or bypass_focus else "sheet-trigger", "Sheet dismissals: 0")
        tab_to_target(f"{prefix}-trigger")
        wait_for("Sheet dismissals: 0", "Neighbor actions: 0", absent=panel_labels)

        for opening in (1, 2):
            label = f"{prefix}-space" if opening == 1 else f"{prefix}-reopen-space-without-tab"
            background = ("Target", "Neighbor")
            if uikit or bypass_focus:
                background += ("Layout: regular", f"Sheet dismissals: {opening - 1}", "Neighbor actions: 0")
            key(44, label)
            try:
                wait_for(*panel_labels, absent=background)
            except AssertionError:
                if opening == 2:
                    print("DIAGNOSTIC: measuring activation after reacquiring focus with Tab", flush=True)
                    try:
                        tab_to_target(f"{prefix}-reacquire")
                        key(44, f"{prefix}-space-after-retab")
                        wait_for(*panel_labels, absent=background)
                    except (AssertionError, OSError, ValueError, subprocess.SubprocessError) as error:
                        print(f"DIAGNOSTIC: Space still did not reopen after Tab: {error}", flush=True)
                    else:
                        snapshot(f"{prefix}-open-after-retab")
                        print("DIAGNOSTIC: Space reopened after Tab reacquired focus", flush=True)
                raise
            if bypass_focus:
                trace = output / "edge-without-trigger-focus-app-stderr.log"
                actions = trace.read_text().count("diagnostic edge trigger activated without focus restoration")
                assert actions == opening, f"Expected {opening} unwrapped trigger actions, found {actions}"
            _, entries = snapshot(f"{prefix}-open-{opening}")
            screen = next(row["frame"] for row in entries if row.get("type") == "Application")
            frames = {row.get("AXLabel"): row.get("frame") for row in entries}
            for name in panel_labels:
                frame = frames[name]
                assert frame["x"] + frame["width"] / 2 > screen["x"] + screen["width"] / 2, (
                    f"Expected {name!r} in the trailing Sheet on regular iPad: {frame}"
                )

            key(41, f"{prefix}-escape-{opening}")
            dismissal = f"Sheet dismissals: {opening}"
            wait_for("Target", "Neighbor", "Layout: regular", dismissal, "Neighbor actions: 0", absent=panel_labels)
            capture = snapshot(f"{prefix}-dismissed-{opening}")
            counts = [row["AXLabel"] for row in capture[1] if (row.get("AXLabel") or "").startswith("Sheet dismissals:")]
            assert counts == [dismissal], f"Expected exactly {opening} dismissal callbacks, found {counts}"
            print(f"FOCUS: iPad {prefix} after Escape {opening}: {focus_in(capture) or 'no unique highlight'}", flush=True)

        if uikit:
            trace = (output / "uikit-edge-app-stderr.log").read_text().splitlines()
            events = [line for line in trace if line.startswith("UIKIT EDGE AUDIT: ")]
            assert events == ["UIKIT EDGE AUDIT: presented", "UIKIT EDGE AUDIT: dismissed"] * 2, (
                f"Expected two actual UIKit presentations and dismissals; got {events}"
            )
            if args.verify_uikit_edge_binding_veto:
                require_owner_trace("uikit-edge", animated_cycle * 2)
        print(f"PASS: iPad Tab and Space opened {prefix}, Escape closed each presentation exactly once, "
              "and Space without Tab reopened the same trigger", flush=True)

    def edge_binding_veto(*, cover=False, guarded=False):
        name = "swiftui-edge-cover" if cover else "uikit-edge-veto"
        if guarded:
            name += "-guarded"
        cycle = ["SWIFTUI EDGE COVER: presented", "SWIFTUI EDGE COVER: dismissed"] if cover else animated_cycle
        open_cycle = cycle[:1] if cover else cycle[:2]
        panel = ("Sheet focus audit", "Close", "Sheet audit content", "Panel layout: regular", "Panel motion: enabled")
        if cover:
            panel += ("Cover environment: caller",)
        host = ("Target", "Neighbor", "Layout: regular", "Neighbor actions: 0")
        launch_image, _ = launch(name, "Host close requests: 0", "Sheet dismissals: 0")
        if cover:
            with Image.open(launch_image) as screenshot:
                backdrop = screenshot.convert("RGB").getpixel((screenshot.width // 4, screenshot.height // 2))
            assert not is_blue_focus_outline(backdrop), (
                f"The audit backdrop must be distinguishable from the system focus outline, got {backdrop}"
            )
        tab_to_target(f"{name}-trigger")
        wait_for("Host close requests: 0", "Sheet dismissals: 0", absent=panel)

        def verify_open(requests, dismissals):
            environment = (f"Cover environment object requests: {requests}",) if cover else ()
            wait_for(*panel, *environment, f"Panel close requests: {requests}",
                     f"Panel dismissal callbacks: {dismissals}",
                     absent=(*host, f"Host close requests: {requests}", f"Sheet dismissals: {dismissals}"))

        key(44, f"{name}-open-space")
        verify_open(0, 0)
        key(41, f"{name}-refused-escape")
        verify_open(1, 0)
        image, entries = snapshot(f"{name}-modal-still-open")
        require_owner_trace(name, open_cycle)
        if cover:
            screen = next(row["frame"] for row in entries if row.get("type") == "Application")
            close = next(row["frame"] for row in entries if row.get("AXLabel") == "Close")
            assert close["x"] + close["width"] / 2 > screen["x"] + screen["width"] / 2, close
            with Image.open(image) as screenshot:
                red, green, blue = screenshot.convert("RGB").getpixel((screenshot.width // 4, screenshot.height // 2))
            assert green - red >= 24 and blue - green >= 24, (
                f"The caller's blue backdrop must show through the clear cover, got {(red, green, blue)}"
            )
        print("PASS: first hardware Escape requested close once, binding veto retained the modal and no callback ran",
              flush=True)

        for number in (1, 2):
            key(41, f"{name}-accepted-escape-{number}")
            wait_for(*host, f"Host close requests: {number + 1}", f"Sheet dismissals: {number}", absent=panel)
            snapshot(f"{name}-dismissed-{number}")
            if number == 1:
                require_owner_trace(name, cycle)
                key(44, f"{name}-reopen-space-without-tab")
                verify_open(2, 1)
        require_owner_trace(name, cycle * 2)
        if cover:
            if guarded:
                trace = (output / f"{name}-app-stderr.log").read_text().splitlines()
                dropped = sum("presenter requested=false current=false forward=false" in entry for entry in trace)
                print(f"CONTROL: guarded SwiftUI cover discarded {dropped} accepted presenter write-backs", flush=True)
            print("PASS: SwiftUI cover inherited caller EnvironmentKey and live EnvironmentObject", flush=True)
        print("PASS: subsequent hardware Escape closed twice with one callback each, and direct Space reopened",
              flush=True)

    def cover_programmatic_probe(scenario, label, *, generation_guard=False, stable=False, opener=None,
                                 touch_start=False):
        prefix = stable_prefix if stable else programmatic_prefix
        name = f"{prefix}{scenario}{'-generation' if generation_guard else ''}"
        if opener is not None:
            name += f"-{opener}"
        if touch_start:
            name += "-touch-start"
        trace_path = output / f"{name}-app-stderr.log"
        panel = ("Sheet focus audit", "Close", "Sheet audit content", "Panel layout: regular",
                 "Panel motion: enabled", "Cover environment: caller", label)
        host = ("Target", "Neighbor", "Layout: regular", "Neighbor actions: 0")
        presented = "SWIFTUI EDGE COVER: presented"
        dismissed = "SWIFTUI EDGE COVER: dismissed"

        def verify_open(requests, callbacks, actions):
            wait_for(*panel, f"Cover environment object requests: {requests}", f"Panel close requests: {requests}",
                     f"Panel dismissal callbacks: {callbacks}", f"Cover programmatic actions: {actions}",
                     absent=(*host, f"Host close requests: {requests}", f"Sheet dismissals: {callbacks}"))

        def verify_closed(requests, callbacks):
            wait_for(*host, f"Host close requests: {requests}", f"Sheet dismissals: {callbacks}", absent=panel)

        def activate_probe(number):
            _, entries = snapshot(f"{name}-before-action-{number}")
            target = next((row.get("frame") for row in entries if row.get("AXLabel") == label), None)
            assert target, f"Missing framed AX action {label!r} at step {number}"
            tap(target)
            snapshot(f"{name}-after-action-{number}")
            assert f"programmatic {scenario} action={number}" in trace_path.read_text(), (
                f"Expected simulator touch to invoke {label!r} exactly at step {number}"
            )

        def require_stable_exit_count(count):
            trace = trace_path.read_text().splitlines()
            stage = [line.split()[4:] for line in trace if line.startswith("SHEET COVER BINDING ")]
            visual_commits = [line[-1] for line in stage if line[:4] == ["stable", "visual", "exit", "committed"]]
            native_exits = [index for index, line in enumerate(trace) if " stable native exit began" in line]
            assert len(visual_commits) == len(native_exits) == count, f"Expected {count} visual/native exits: {stage}"
            for token, native in zip(visual_commits, native_exits):
                frame = next((i for i, line in enumerate(trace) if f" stable visual exit frame {token} " in line), None)
                commit = next((i for i, line in enumerate(trace) if line.endswith(f"stable visual exit committed {token}")), None)
                assert frame is not None and commit is not None and frame < commit < native, (
                    f"Native exit {token} did not follow a rendered visual frame and commit"
                )
            assert not any("stable unexpected native dismissal" in line for line in trace), (
                "Native dismissal bypassed the held presentation binding"
            )

        _, launch_rows = launch(name, "Host close requests: 0", "Sheet dismissals: 0")
        if touch_start:
            buttons = [row["frame"] for row in launch_rows if row.get("AXLabel") == "Target"
                       and row.get("role") == "AXButton" and row.get("enabled") is True and row.get("frame")]
            assert len(buttons) == 1, f"Expected one enabled UIKit Target frame, found {buttons}"
            print(f"STARTUP: sending one physical tap to Target in {name}", flush=True)
            tap(buttons[0])
            snapshot(f"{name}-after-target-tap")
        else:
            tab_to_target(f"{name}-trigger")
            key(44, f"{name}-open-space")
        verify_open(0, 0, 0)
        require_owner_trace(name, [presented])
        if opener is not None:
            opener_action = (" stock UIKit opener primary action wasPresented=false" if opener == "uikit-opener"
                             else " unwrapped SheetTrigger activated wasPresented=false")
            assert trace_path.read_text().count(opener_action) == 1, "The startup input did not activate the opener once"
        activate_probe(1)

        if scenario == "external":
            verify_closed(0, 1)
            require_owner_trace(name, [presented, dismissed])
            key(44, f"{name}-reopen-space-without-tab")
            verify_open(0, 1, 1)
            activate_probe(2)
            verify_closed(0, 2)
            require_owner_trace(name, [presented, dismissed] * 2)
            assert trace_path.read_text().count("caller direct close") == 2
            print("PASS: caller binding closed two covers, with one callback each, no setter write-back, and direct Space",
                  flush=True)
        elif scenario == "native-dismiss":
            # Native dismiss() can remove the host after a state update. Check after its transition has settled.
            time.sleep(1)
            verify_open(1, 0, 1)
            require_owner_trace(name, [presented])
            assert "caller veto" in trace_path.read_text()
            if stable:
                require_stable_exit_count(0)
                trace = trace_path.read_text()
                assert "stable proxy requested=false host=true caller=true forward=true" in trace
                assert "stable visual exit began" not in trace, "Veto unexpectedly started visual dismissal"
            activate_probe(2)
            verify_closed(2, 1)
            require_owner_trace(name, [presented, dismissed])
            if opener is None:
                key(44, f"{name}-reopen-space-without-tab")
            else:
                first_space_with_trace(name, opener, opener_action, trace_path)
            verify_open(2, 1, 2)
            if opener is not None:
                assert trace_path.read_text().count(opener_action) == 2, "First Space must invoke the opener exactly once"
                if opener == "uikit-opener":
                    identities = uikit_opener_identities(trace_path.read_text().splitlines())
                    assert len(identities) == 2 and identities[0] == identities[1], identities
            key(41, f"{name}-escape-cleanup")
            verify_closed(3, 2)
            require_owner_trace(name, [presented, dismissed] * 2)
            if stable:
                require_stable_exit_count(2)
                assert trace_path.read_text().count("stable proxy requested=false host=true caller=true forward=true") == 2
            print("PASS: native dismiss() respected the veto, accepted the second request, and restored direct Space",
                  flush=True)
        elif scenario == "visual-reversal":
            snapshot(f"{name}-settled")
            verify_open(0, 0, 1)
            require_owner_trace(name, [presented])
            require_stable_exit_count(0)
            trace = trace_path.read_text()
            ordered = ("stable visual exit began", "stable visual exit frame",
                       "inside visual exit caller=caller sameObject=true native=true requests=0 callbacks=0",
                       "caller reopened at visual exit frame", "stable visual exit reversed")
            positions = [trace.find(marker) for marker in ordered]
            assert all(position >= 0 for position in positions) and positions == sorted(positions), trace
            activate_probe(2)
            verify_closed(0, 1)
            require_owner_trace(name, [presented, dismissed])
            require_stable_exit_count(1)
            print("PASS: reversed animated panel with the same modal host and caller environment, then closed once",
                  flush=True)
        else:
            deadline = time.monotonic() + 5
            begin = "host viewWillDisappear animated=true"
            reversed_state = "caller reopened after native exit began"
            while reversed_state not in trace_path.read_text() and time.monotonic() < deadline:
                time.sleep(0.15)
            trace = trace_path.read_text()
            if reversed_state not in trace:
                print("INCONCLUSIVE: no animated host exit was observed by the reversal fixture", flush=True)
                raise AssertionError("The reported reversal was never triggered by a native exit phase")
            assert "caller direct close" in trace and begin in trace
            assert trace.index("caller direct close") < trace.index(begin) < trace.index(reversed_state)
            time.sleep(1)  # Wait beyond the completed cover's recorded ~530 ms exit interval.
            snapshot(f"{name}-settled")
            verify_open(0, 0, 1)
            expected = [presented, dismissed, presented] if generation_guard else [presented]
            require_owner_trace(name, expected)
            # Cleanup through the panel, with one genuine accepted caller close after the attempted reversal.
            activate_probe(2)
            verify_closed(0, 1)
            require_owner_trace(name, [*expected, dismissed])
            if generation_guard:
                final_trace = trace_path.read_text().splitlines()
                events = [line.split()[5:] for line in final_trace
                          if line.startswith("SHEET COVER BINDING ") and " generation " in line]
                assert len(events) == 6, f"Expected two complete physical lifecycles, found {events}"
                old, new = events[0][1], events[3][1]
                assert old != new and events == [
                    ["appeared", old], ["exiting", old], ["completion", old, "suppressed"],
                    ["appeared", new], ["exiting", new], ["completion", new, "delivered"],
                ], f"Expected independent old and new appearance epochs, found {events}"
                controllers = [line.split()[5:] for line in final_trace
                               if line.startswith("SHEET COVER BINDING ") and " controller appeared " in line]
                assert (len(controllers) == 2 and all(len(row) == 4 and row[0] == "appeared" and row[2] == "epoch"
                                                      for row in controllers)
                        and [row[3] for row in controllers] == [old, new]), f"Invalid controller trace: {controllers}"
                print(f"COVER CONTROLLER: physical observer reused={controllers[0][1] == controllers[1][1]}", flush=True)
                print("PASS: native cover physically exited and reopened, old callback suppressed, new callback delivered once",
                      flush=True)
            else:
                print("PASS: caller reopen reversed the observed animated exit with no stale write-back or dismissal",
                      flush=True)

    def cover_first_mount_probe(*, reassert):
        scenario = "mount-reassert" if reassert else "mount-close"
        name = f"{stable_prefix}{scenario}"
        trace_path = output / f"{name}-app-stderr.log"
        action = "Close after first-mount probe"
        native = "Cover native presentation: active"
        panel = ("Sheet focus audit", "Close", "Sheet audit content", "Panel layout: regular",
                 "Cover environment: caller", action)
        host = ("Target", "Neighbor", "Layout: regular", "Neighbor actions: 0", "Host close requests: 0")
        presented = "SWIFTUI EDGE COVER: presented"
        dismissed = "SWIFTUI EDGE COVER: dismissed"
        appearance = "stable first-mount content appeared caller="

        def verify_open(callbacks):
            wait_for(*panel, native, "Panel close requests: 0", f"Panel dismissal callbacks: {callbacks}",
                     "Cover programmatic actions: 0", absent=host)

        def verify_closed(callbacks):
            wait_for(*host, f"Sheet dismissals: {callbacks}", absent=(*panel, native))

        launch(name, "Host close requests: 0", "Sheet dismissals: 0")
        tab_to_target(f"{name}-trigger")
        key(44, f"{name}-open-space")
        deadline = time.monotonic() + 8
        trace = trace_path.read_text()
        while appearance not in trace and time.monotonic() < deadline:
            time.sleep(0.1)
            trace = trace_path.read_text()
        snapshot(f"{name}-initial-outcome")

        # Search only the real first launch. Later opens cannot retroactively qualify the race.
        before_appearance = trace.split(appearance, 1)[0]
        expected = ("caller setter request=true current=false",
                    "stable first-mount observed desired=true",
                    "first-mount caller direct close",
                    "stable first-mount observed desired=false")
        if reassert:
            expected += ("first-mount caller reasserted true", "stable first-mount observed desired=true")
        previous = 0
        for marker in expected:
            index = before_appearance.find(marker, previous)
            if index < 0:
                message = f"INCONCLUSIVE: {scenario} did not reach {marker!r} before actual cover appearance"
                print(message, flush=True)
                raise AssertionError(message)
            previous = index + len(marker)

        assert f"{appearance}{str(reassert).lower()}" in trace, (
            f"{scenario} reached mounting and processed the caller state, but the content did not appear in that state"
        )
        assert "stable visual exit began" not in trace, "The first-mount probe scheduled an exit for an unseen panel"
        if reassert:
            verify_open(0)
            time.sleep(1)
            verify_open(0)
            require_owner_trace(name, [presented])
            assert " onDismiss callbacks=" not in trace_path.read_text(), "First-mount reassertion dismissed the host"
            initial_owner_events = [presented]
            final_callbacks = 1
        else:
            verify_closed(1)
            require_owner_trace(name, [presented, dismissed])
            key(44, f"{name}-reopen-space-without-tab")
            verify_open(1)
            initial_owner_events = [presented, dismissed, presented]
            final_callbacks = 2

        _, entries = snapshot(f"{name}-open-before-cleanup")
        targets = [row["frame"] for row in entries if row.get("AXLabel") == action and row.get("frame")]
        assert len(targets) == 1, f"Expected one visible cleanup action, got {targets}"
        tap(targets[0])
        verify_closed(final_callbacks)
        snapshot(f"{name}-finished")
        require_owner_trace(name, [*initial_owner_events, dismissed])
        final_trace = trace_path.read_text()
        assert final_trace.count(" onDismiss callbacks=") == final_callbacks, final_trace
        assert final_trace.count("stable visual exit began") == 1, final_trace
        assert final_trace.count("stable visual exit committed") == 1, final_trace
        assert "stable unexpected native dismissal" not in final_trace, final_trace
        if reassert:
            print("PASS: reasserted true before appearance, preserved the first native cover and ran no early callback",
                  flush=True)
        else:
            print("PASS: closed once before panel entry, then direct hardware Space reopened without Tab", flush=True)

    def stock_system_dismiss(*, by_key, calibrate=False, fullscreen=False, uikit=False, matched_edge_host=False):
        name = "stock-system-dismiss-key" if by_key else "stock-system-dismiss-touch"
        if fullscreen:
            name = "stock-fullscreen-dismiss-touch"
        if uikit:
            name += "-uikit-opener"
        if matched_edge_host:
            name += "-matched-edge-host"
        trace_path = output / f"{name}-app-stderr.log"
        label = "Run stock native dismiss"
        panel = ("Stock full-screen cover" if fullscreen else "Stock system Sheet", label)
        host = ("Target", "Neighbor", "Layout: regular", "Neighbor actions: 0")
        opener_action = " stock UIKit opener primary action wasPresented=false"
        launch(name, "Sheet dismissals: 0", "Stock dismiss actions: 0")
        tab_to_target(name)
        key(44, f"{name}-open-space")
        for count in (1, 2):
            wait_for(*panel, absent=(*host, f"Sheet dismissals: {count - 1}"))
            if uikit:
                trace = trace_path.read_text().splitlines()
                identities = uikit_opener_identities(trace)
                assert sum(opener_action in line for line in trace) == count, "Expected one opener action per Space"
                assert len(identities) == count and len(set(identities)) == 1, identities
            if calibrate:
                before = len(trace_path.read_text().splitlines())
                key(7, f"{name}-close-{count}-hardware-d", duration=0.05)
                trace = trace_path.read_text().splitlines()[before:]
                interval = hardware_press_interval(trace, 7)
                calibrated = interval is not None and 0 < interval <= 0.25
                observed = f"{interval:.3f}s" if interval is not None else "no single app-observed down/up pair"
                print(f"STOCK SYSTEM DISMISS: requested 0.05s hardware D, observed {observed}", flush=True)
                actions = [line for line in trace if " stock system dismiss action=" in line]
                for action in actions:
                    print(action, flush=True)
                if not calibrated:
                    print("INCONCLUSIVE: hardware D was not calibrated as a short down/up before the action check",
                          flush=True)
            elif by_key:
                key(7, f"{name}-close-{count}-hardware-d")
            else:
                _, entries = snapshot(f"{name}-before-touch-{count}")
                frame = next((row.get("frame") for row in entries if row.get("AXLabel") == label), None)
                assert frame, "Stock DismissAction did not expose a native touch frame"
                tap(frame)
            wait_for(*host, f"Sheet dismissals: {count}", f"Stock dismiss actions: {count}", absent=panel)
            if uikit:
                trace = trace_path.read_text().splitlines()
                actions = [row for row in trace if " stock system dismiss action=" in row]
                assert len(actions) == count and actions[-1].endswith(f"action={count}"), actions
            if calibrate:
                assert len(actions) == 1 and actions[0].endswith(f"action={count}"), (
                    f"Expected one stock DismissAction at logical close {count}, got {actions}"
                )
                assert calibrated, f"Short hardware D calibration was inconclusive: {observed}"
            if uikit and count == 1:
                first_space_with_trace(name, "uikit-opener", opener_action, trace_path)
            else:
                closed = snapshot(f"{name}-closed-{count}")
                print(f"STOCK SYSTEM DISMISS: {name} closed {count}, pre-Space focus "
                      f"{focus_in(closed) or 'not visible'}", flush=True)
                if count == 1:
                    after = key(44, f"{name}-first-reopen-space-without-tab")
                    print(f"STOCK SYSTEM DISMISS: {name} post-Space focus {focus_in(after) or 'not visible'}", flush=True)
        print(f"PASS: {name} genuine DismissAction closed twice and first direct Space reopened", flush=True)

    def system_sheet_trigger():
        panel = ("Sheet focus audit", "Sheet audit content", "Done", "Close")
        background = ("Target", "Neighbor", "Layout: regular")
        cancel_activations = 0
        launch("system-sheet", "Sheet dismissals: 0", "System Close activations: 0")
        tab_to_target("system-sheet-trigger")
        wait_for("Sheet dismissals: 0", "Neighbor actions: 0", absent=panel)

        for opening in (1, 2):
            key(44, "system-sheet-space" if opening == 1 else "system-sheet-reopen-space-without-tab")
            wait_for(*panel, absent=(*background, f"Sheet dismissals: {opening - 1}",
                                     "Neighbor actions: 0", f"System Close activations: {cancel_activations}"))
            _, entries = snapshot(f"system-sheet-open-{opening}")
            panel_layouts = [row["AXLabel"] for row in entries
                             if (row.get("AXLabel") or "").startswith("Panel layout: ")]
            assert len(panel_layouts) == 1, f"Expected one system Sheet layout marker, found {panel_layouts}"
            print(f"SYSTEM SHEET: {panel_layouts[0]}", flush=True)

            key(41, f"system-sheet-escape-{opening}")
            dismissal = f"Sheet dismissals: {opening}"
            wait_for(*background, dismissal, "Neighbor actions: 0", absent=panel)
            capture = snapshot(f"system-sheet-dismissed-{opening}")
            labels = [row.get("AXLabel") or "" for row in capture[1]]
            counts = [label for label in labels if label.startswith("Sheet dismissals:")]
            assert counts == [dismissal], f"Expected exactly {opening} dismissal callbacks, found {counts}"
            if f"System Close activations: {cancel_activations + 1}" in labels:
                cancel_activations += 1
                path = "visible Close cancel shortcut"
            else:
                assert f"System Close activations: {cancel_activations}" in labels, "Unexpected system Close count"
                path = "system cancellation"
            print(f"SYSTEM SHEET: hardware Escape {opening} used {path}; "
                  f"focus {focus_in(capture) or 'not visible'}", flush=True)

        print("PASS: iPad system Sheet closed twice with hardware Escape and reopened from "
              "the same public SheetTrigger with Space and no Tab", flush=True)

    def compare_sheet_hosts():
        if args.compare_stable_touch_start:
            verify_sheet_hosts((
                ("plain native full-screen cover with the stock UIKit opener", lambda: stock_system_dismiss(
                    by_key=False, fullscreen=True, uikit=True)),
                ("matched native full-screen cover with the stock UIKit opener", lambda: stock_system_dismiss(
                    by_key=False, fullscreen=True, uikit=True, matched_edge_host=True)),
                ("stable cover with initial hardware Space", lambda: cover_programmatic_probe(
                    "native-dismiss", "Run native dismiss", stable=True, opener="uikit-opener")),
                ("stable cover with one initial touch and direct hardware reopen", lambda: cover_programmatic_probe(
                    "native-dismiss", "Run native dismiss", stable=True, opener="uikit-opener", touch_start=True)),
            ))
            return
        if args.compare_native_cover_reopen:
            verify_sheet_hosts((
                ("native system Sheet with the stock UIKit opener", lambda: stock_system_dismiss(by_key=False, uikit=True)),
                ("native full-screen cover with the stock UIKit opener", lambda: stock_system_dismiss(
                    by_key=False, fullscreen=True, uikit=True)),
                ("stable cover with the same stock UIKit opener", lambda: cover_programmatic_probe(
                    "native-dismiss", "Run native dismiss", stable=True, opener="uikit-opener")),
            ))
            return
        if args.compare_stable_reopen_openers:
            verify_sheet_hosts((
                ("stable cover native dismissal with stock UIKit opener", lambda: cover_programmatic_probe(
                    "native-dismiss", "Run native dismiss", stable=True, opener="uikit-opener")),
                ("stable cover native dismissal with public SheetTrigger", lambda: cover_programmatic_probe(
                    "native-dismiss", "Run native dismiss", stable=True, opener="sheet-trigger")),
            ))
            return
        if args.verify_swiftui_stable_cover or args.verify_swiftui_stable_cover_first_mount:
            hosts = [("stock system Sheet DismissAction touch and direct Space", lambda: stock_system_dismiss(by_key=False))]
            if args.verify_swiftui_stable_cover:
                hosts.extend((
                    ("stable SwiftUI host native DismissAction veto and direct Space", lambda: cover_programmatic_probe(
                        "native-dismiss", "Run native dismiss", stable=True)),
                    ("stable SwiftUI host app-owned visual reversal", lambda: cover_programmatic_probe(
                        "visual-reversal", "Reverse during visual exit", stable=True)),
                ))
            if args.verify_swiftui_stable_cover_first_mount:
                hosts.extend((
                    ("stable cover close before first appearance", lambda: cover_first_mount_probe(reassert=False)),
                    ("stable cover false then true before first appearance", lambda: cover_first_mount_probe(reassert=True)),
                ))
            verify_sheet_hosts(hosts)
            return
        if args.verify_swiftui_cover_epoch:
            verify_sheet_hosts((
                ("stock system Sheet calibrated DismissAction by hardware D",
                 lambda: stock_system_dismiss(by_key=True, calibrate=True)),
                ("SwiftUI cover reversal without epoch guard",
                 lambda: cover_programmatic_probe("reversal", "Reverse after native exit starts")),
                ("SwiftUI cover reversal with appearance epochs", lambda: cover_programmatic_probe(
                    "reversal", "Reverse after native exit starts", generation_guard=True)),
            ))
            return
        hosts = []
        if args.compare_system_sheet or args.compare_edge_without_trigger_focus:
            hosts.append(("edge Sheet", edge_sheet_trigger))
        if args.compare_system_sheet:
            hosts.append(("system Sheet", system_sheet_trigger))
        if args.compare_edge_without_trigger_focus:
            hosts.append(("edge Sheet without restoring trigger wrapper", lambda: edge_sheet_trigger(bypass_focus=True)))
        if args.compare_uikit_edge or args.verify_uikit_edge_binding_veto:
            hosts.append(("UIKit edge Sheet", lambda: edge_sheet_trigger(uikit=True)))
        if args.verify_uikit_edge_binding_veto:
            hosts.append(("UIKit edge Sheet controlled veto", edge_binding_veto))
        if args.verify_swiftui_cover:
            hosts.append(("SwiftUI edge cover controlled veto", lambda: edge_binding_veto(cover=True)))
            hosts.append(("SwiftUI edge cover guarded write-back", lambda: edge_binding_veto(cover=True, guarded=True)))
        if args.verify_swiftui_cover_programmatic:
            for scenario, label in (
                ("external", "Close from caller"),
                ("native-dismiss", "Run native dismiss"),
                ("reversal", "Reverse after native exit starts"),
            ):
                hosts.append((f"SwiftUI guarded cover {scenario}",
                              lambda scenario=scenario, label=label: cover_programmatic_probe(scenario, label)))
        if args.verify_swiftui_cover_generation:
            hosts.extend((
                ("stock system Sheet native DismissAction by touch", lambda: stock_system_dismiss(by_key=False)),
                ("stock system Sheet native DismissAction by hardware D", lambda: stock_system_dismiss(by_key=True)),
                ("SwiftUI cover generation completion", lambda: cover_programmatic_probe(
                    "reversal", "Reverse after native exit starts", generation_guard=True)),
            ))
        verify_sheet_hosts(hosts)

    def verify_sheet_hosts(hosts):
        failures = []
        for name, verify in hosts:
            try:
                verify()
            except (AssertionError, KeyError, OSError, ValueError, subprocess.SubprocessError) as error:
                failures.append(f"{name}: {error}")
                print(f"FAIL: {failures[-1]}", flush=True)
        if failures:
            raise AssertionError("\n".join(failures))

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

    output.mkdir(parents=True, exist_ok=True)
    try:
        enable_full_keyboard_access()
        if args.device_class == "ipad":
            subprocess.run([*sim, "terminate", args.device, settings_bundle], check=True, timeout=15)
            print("SETTINGS: terminated the iPad Settings task after confirming Full Keyboard Access", flush=True)
        if args.edge_sheet:
            try:
                native_control()
            except (AssertionError, KeyError, OSError, ValueError, subprocess.SubprocessError) as error:
                print(f"CONTROL: wrapped SwiftUI Button did not calibrate: {error}", flush=True)
            else:
                print("CONTROL: wrapped SwiftUI Button calibrated", flush=True)
            # A visible Tab ring alone cannot qualify the Sheet reopen comparison.
            native_control(stock=True)
        else:
            native_control()
    except (AssertionError, KeyError, OSError, ValueError, subprocess.SubprocessError):
        print("INCONCLUSIVE: Settings or native control did not establish a positive FKA comparison", flush=True)
        raise
    if args.combobox:
        combobox_trigger()
    elif (args.compare_system_sheet or args.compare_edge_without_trigger_focus
          or args.verify_uikit_edge_binding_veto or args.verify_swiftui_cover or args.verify_swiftui_cover_epoch
          or args.verify_swiftui_stable_cover or args.verify_swiftui_stable_cover_first_mount
          or args.compare_stable_reopen_openers or args.compare_native_cover_reopen or args.compare_stable_touch_start):
        compare_sheet_hosts()
    elif args.edge_sheet:
        edge_sheet_trigger()
    else:
        sheet_trigger()


if __name__ == "__main__":
    main()
