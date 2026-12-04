"""Exercise ordinary and Full Keyboard Access menu routes separately over simulator USB HID."""

import argparse
from itertools import product
import json
from pathlib import Path
import re
import subprocess
import sys
import time


NAVIGATION_TARGETS = {
    "Project": ("Overview", "Settings"),
    "Resources": ("User guide",),
    "Docs": ("Result: Docs 1",),
}


def verify_fallback_geometry(row):
    frame = row["frame"]
    assert frame["width"] > 0 and frame["height"] > 0, f"Fallback panel has no focus surface: {frame}"


class IngressCalibrationError(AssertionError):
    def __init__(self, phase, saw_item):
        super().__init__(f"No unique enabled control for {phase} within five Tabs")
        self.saw_item = saw_item


class NavigationScrollPolicyError(AssertionError):
    pass


class MenuPanelInputNotObserved(AssertionError):
    pass


def fallback_received_key(log, usage, group):
    navigation_keys = {41: r'"\u{1B}"', 79: r'"\u{F703}"', 80: r'"\u{F702}"'}
    if usage in navigation_keys:
        # These keys can be routed by UIKit before the SwiftUI fallback closure.
        if f"window press usage={usage} phase=0 " in log:
            return True
        character = navigation_keys[usage]
    else:
        character = json.dumps({40: "\r", 44: " "}[usage])
    event = f"panel key=KeyEquivalent(character: {character}) phase=.down group={group} action=nil "
    return any(event in line for line in log.splitlines())


def calibrate_ingress(initial, tab, target, neighbors):
    """Prove one real focus handoff away from and back to the same opening control."""
    saw_item = len(initial) == 1
    stages = [("distinct neighbor", neighbors), ("return to target", (target,))]
    if initial != (target,):
        stages.insert(0, ("target entry", (target,)))
    for phase, expected in stages:
        for attempt in range(1, 6):
            focused = tab(phase, attempt)
            if len(focused) == 1:
                saw_item = True
                if focused[0] in expected:
                    break
        else:
            raise IngressCalibrationError(phase, saw_item)


def navigation_scroll_records(routing):
    marker = " navigation scroll geometry "
    return next((json.loads(line.split(marker, 1)[1])
                 for line in reversed(routing.splitlines()) if marker in line), None)


def navigation_scroll_geometry(routing):
    snapshot = navigation_scroll_records(routing)
    if snapshot is None or len(snapshot) != 1:
        return None
    row = snapshot[0]
    width, height = row["bounds"][2:]
    content_width, content_height = row["contentSize"]
    _, left, _, right = row["adjustedInsets"]
    if min(width, height, content_width, content_height) <= 0:
        return None
    overflow = content_width + left + right - width
    return {**row, "horizontalOverflow": overflow, "fits": overflow <= 1}


def navigation_adaptive_measurement(routing):
    marker = " navigation adaptive geometry "
    geometry = next((line.split(marker, 1)[1] for line in reversed(routing.splitlines()) if marker in line), None)
    if geometry is None:
        return None
    fields = dict(part.split("=", 1) for part in geometry.split())
    if fields.get("fits") not in ("true", "false"):
        return None
    viewport, row = float(fields["viewport"]), float(fields["row"])
    fits = fields["fits"] == "true"
    if min(viewport, row) <= 0 or fits and row > viewport:
        return None
    return {"viewport": viewport, "row": row, "fits": fits}


def navigation_adaptive_geometry(routing, expected_fit):
    measurement = navigation_adaptive_measurement(routing)
    if measurement is None or measurement["fits"] != expected_fit:
        return None
    native_scroll = navigation_scroll_geometry(routing)
    if expected_fit:
        if navigation_scroll_records(routing) != []:
            return None
    elif native_scroll is None or native_scroll["fits"] or not native_scroll["isScrollEnabled"]:
        return None
    return {**measurement, "nativeScroll": native_scroll}


def navigation_fixture_viewport(routing):
    marker = " navigation fixture viewport width="
    return next((float(line.split(marker, 1)[1]) for line in reversed(routing.splitlines()) if marker in line), None)


def navigation_resize_trace(routing, sequence):
    marker = f" navigation resize applied sequence={sequence}\n"
    _, marker_found, updated = routing.rpartition(marker)
    return updated if marker_found else ""


def navigation_resize_measurement(routing, sequence, viewport, row, fits):
    updated = navigation_resize_trace(routing, sequence)
    fixture_viewport = navigation_fixture_viewport(updated)
    measurement = navigation_adaptive_measurement(updated)
    if (fixture_viewport is None or abs(fixture_viewport - viewport) > 1
            or measurement is None or measurement["fits"] != fits or abs(measurement["viewport"] - viewport) > 1
            or abs(measurement["row"] - row) > 1):
        return None
    return {**measurement, "fixtureViewport": fixture_viewport}


def stock_overflow_geometry(routing):
    marker = " stock overflow geometry "
    return next((json.loads(line.split(marker, 1)[1])
                 for line in reversed(routing.splitlines()) if marker in line), None)


def stock_overflow_visible_width(geometry, title):
    viewport_x, _, viewport_width, _ = geometry["viewport"]
    child_x, _, child_width, _ = geometry["children"][title]
    return max(0, min(viewport_x + viewport_width, child_x + child_width) - max(viewport_x, child_x))


def stock_overflow_layout(geometry):
    return (geometry["rtl"], round(geometry["width"], 1),
            tuple(round(value, 1) for value in geometry["viewport"]),
            {name: tuple(round(value, 1) for value in frame) for name, frame in geometry["children"].items()})


def verify_navigation_scroll_policy(initial, current, enabled):
    if current is None or not current["fits"] or current["isScrollEnabled"] != enabled:
        raise NavigationScrollPolicyError(f"Expected a measured fitting scroll row with isScrollEnabled={enabled}, got {current!r}")
    if initial is not None and (current["identity"] != initial["identity"] or current["bounds"][2:] != initial["bounds"][2:]):
        raise NavigationScrollPolicyError("The measured scroll view or its viewport changed during the keyboard check")


def has_native_focus_outline(image, screen, frame):
    """Require both item-specific side rails so a ScrollView outline cannot count as item focus."""
    x_scale = image.width / screen["width"]
    y_scale = image.height / screen["height"]
    x = frame["x"] - screen["x"]
    y = frame["y"] - screen["y"]

    def blue(pixel):
        red, green, blue_channel = pixel
        return red <= 105 and blue_channel >= 190 and blue_channel - green >= 45

    def has_rail(edge):
        start = max(0, round((edge - 7) * x_scale))
        stop = min(image.width, round((edge + 7) * x_scale))
        top = max(0, round((y + frame["height"] * 0.2) * y_scale))
        bottom = min(image.height, round((y + frame["height"] * 0.8) * y_scale))
        return bottom > top and any(
            sum(blue(image.getpixel((column, row))) for row in range(top, bottom)) > (bottom - top) / 2
            for column in range(start, stop)
        )

    return has_rail(x) and has_rail(x + frame["width"])


def stock_visual_focus(image, screen, geometry):
    """UIKit puts a ring around the scroll view and a distinct backing tint inside the focused UIButton."""
    x_scale, y_scale = image.width / screen["width"], image.height / screen["height"]
    viewport = dict(zip(("x", "y", "width", "height"), geometry["viewport"]))
    if not has_native_focus_outline(image, screen, viewport):
        return False, ()

    items = []
    for name, (x, y, width, height) in geometry["children"].items():
        if stock_overflow_visible_width(geometry, name) < width - 1:
            continue
        x, y = x - screen["x"], y - screen["y"]
        region = image.crop((round((x + width * 0.12) * x_scale), round((y + height * 0.20) * y_scale),
                             round((x + width * 0.88) * x_scale), round((y + height * 0.80) * y_scale)))
        # Ignore ordinary blue label text and white backing; require the light system tint across the button interior.
        tinted = sum(185 <= red <= 238 and green >= red + 9 and blue >= green + 9
                     for red, green, blue in region.getdata())
        if tinted > region.width * region.height * 0.55:
            items.append(name)
    return True, tuple(items)


def stock_native_focused_button(routing):
    line = next((line for line in reversed(routing.splitlines()) if " UIKit focus failed=" in line), "")
    next_item = line.partition(" next=")[2]
    match = re.match(r'UIButton@ObjectIdentifier\(0x[0-9a-fA-F]+\) label=Optional\("([^"\n]+)"\)', next_item)
    return match.group(1) if match else None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    parser.add_argument("--size-class", choices=("compact", "regular"))
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--stock-focus-only", action="store_true",
                      help="Record the ordinary control without running menu cases.")
    mode.add_argument("--stock-focus-control", action="store_true",
                      help="Record cold-focus and touch controls without changing menu results.")
    mode.add_argument("--full-keyboard-access", action="store_true",
                      help="Verify iPhone Settings and run separate keyboard-only menu checks.")
    parser.add_argument("--compact-routing-trace", action="store_true",
                        help="Collect opt-in SwiftUI and UIKit routing logs for each menu fixture.")
    parser.add_argument("--compact-navigation-comparison", action="store_true",
                        help="Compare the same Navigation Menu without AX containment or without horizontal scrolling.")
    parser.add_argument("--compact-stock-menubar", action="store_true",
                        help="Compare stock Menubar-shaped buttons and native sheet key routing.")
    parser.add_argument("--compact-ingress", action="store_true",
                        help="Compare calibrated native entry on product and diagnostic trigger rows only.")
    parser.add_argument("--compact-navigation-fit", action="store_true",
                        help="Compare measurable fit and overflow while retaining the same horizontal scroller.")
    parser.add_argument("--compact-navigation-scroll-policy", action="store_true",
                        help="Compare two fitting horizontal scrollers with explicitly verified scrolling states.")
    parser.add_argument("--compact-navigation-adaptive", action="store_true",
                        help="Run the typed compact fit-or-scroll prototype for each measured width and direction.")
    parser.add_argument("--compact-navigation-resize", action="store_true",
                        help="Also verify live width changes with an open sheet and a focused closed menu.")
    parser.add_argument("--compact-stock-overflow", action="store_true",
                        help="Compare public UIKit scroll focus delegation with identical stock contents.")
    parser.add_argument("--empty-panels", action="store_true",
                        help="Exercise empty and all-disabled Menubar and Navigation Menu panels in both directions.")
    parser.add_argument("--empty-panels-touch-entry", action="store_true",
                        help="Open the first empty panel by touch before sending ordinary hardware keys.")
    parser.add_argument("--empty-navigation-overflow", action="store_true",
                        help="Exercise the same touch-opened navigation groups in a genuinely overflowing row.")
    parser.add_argument("--trace-output", type=Path, default=Path("build/shadcn-audit/menu-hid"))
    args = parser.parse_args()
    if args.full_keyboard_access and args.size_class != "compact":
        parser.error("--full-keyboard-access requires --size-class compact")
    ordinary_empty_trace = (args.empty_panels and args.size_class == "compact"
                            and args.compact_navigation_adaptive and not args.compact_navigation_resize)
    if args.compact_routing_trace and not (args.full_keyboard_access or ordinary_empty_trace):
        parser.error("--compact-routing-trace requires Full Keyboard Access or the compact adaptive empty-panel audit")
    if args.compact_navigation_comparison and not args.compact_routing_trace:
        parser.error("--compact-navigation-comparison requires --compact-routing-trace")
    if args.compact_stock_menubar and not args.compact_routing_trace:
        parser.error("--compact-stock-menubar requires --compact-routing-trace")
    if args.compact_ingress and (not args.compact_routing_trace
                                 or args.compact_navigation_comparison or args.compact_stock_menubar):
        parser.error("--compact-ingress needs --compact-routing-trace and runs separately from the other comparisons")
    if args.compact_navigation_fit and not args.compact_ingress:
        parser.error("--compact-navigation-fit requires --compact-ingress")
    if args.compact_navigation_scroll_policy and not args.compact_navigation_fit:
        parser.error("--compact-navigation-scroll-policy requires --compact-navigation-fit")
    if args.compact_navigation_adaptive and (not args.compact_navigation_fit or args.compact_navigation_scroll_policy):
        parser.error("--compact-navigation-adaptive requires --compact-navigation-fit without a scroll policy override")
    if args.compact_navigation_resize and not args.compact_navigation_adaptive:
        parser.error("--compact-navigation-resize requires --compact-navigation-adaptive")
    if args.compact_stock_overflow and (not args.compact_routing_trace
                                        or (args.compact_ingress and not args.compact_navigation_resize)
                                        or args.compact_navigation_comparison or args.compact_stock_menubar):
        parser.error("--compact-stock-overflow requires compact tracing and can be combined only with resize")
    if args.empty_panels and (args.stock_focus_only or args.stock_focus_control
                              or args.compact_navigation_comparison or args.compact_stock_menubar
                              or (args.compact_ingress and not args.compact_navigation_adaptive)):
        parser.error("--empty-panels supports standalone, adaptive, or combined resize runs")
    if args.empty_panels_touch_entry and (not ordinary_empty_trace or args.full_keyboard_access
                                          or not args.compact_routing_trace):
        parser.error("--empty-panels-touch-entry requires the ordinary compact adaptive empty-panel trace")
    if args.empty_navigation_overflow and not args.empty_panels_touch_entry:
        parser.error("--empty-navigation-overflow requires --empty-panels-touch-entry")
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
        image = trace_folder / f"{name}.png"
        try:
            subprocess.run(
                ["xcrun", "simctl", "io", args.device, "screenshot", str(image)],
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
        return image

    def tap(label, *, trace_name=None):
        frame = expect(label)[label]["frame"]
        x = round(frame["x"] + frame["width"] / 2)
        y = round(frame["y"] + frame["height"] / 2)
        subprocess.run([*client, "ui", "tap", str(x), str(y)], check=True, timeout=10)
        time.sleep(0.45)
        return trace(trace_name or f"tap-{label.lower()}")

    def press(key):
        subprocess.run([*client, "ui", "key", str(key), "--duration", "0.14"], check=True, timeout=10)
        time.sleep(0.3)
        return trace(f"hid-{key}")

    def launch_app(*launch_args, options=()):
        subprocess.run(
            ["xcrun", "simctl", "launch", "--terminate-running-process", *options, args.device, args.bundle,
             *launch_args,
             "-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
            check=True,
            timeout=60,
        )

    def wait_for_launch(*labels, layouts=(None,)):
        deadline = time.monotonic() + 60
        readiness = "accessibility service unavailable"
        while time.monotonic() < deadline:
            try:
                elements = read_elements()
                if set(labels) <= elements.keys():
                    for layout in layouts:
                        if layout is None or f"Layout: {layout}" in elements:
                            trace("launch")
                            return layout
                readiness = tuple(elements)
            except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
                readiness = type(error).__name__
            time.sleep(0.5)
        raise AssertionError(f"Fixture did not become accessible for {labels}: {readiness}")

    def launch_menu_fixture(direction, *fixture_args):
        direction_args = ["--menus-rtl"] if direction == "RTL" else []
        trace_args = ["--menus-compact-routing-trace"] if args.compact_routing_trace else []
        options = ()
        if args.compact_routing_trace:
            options = (f"--stdout={trace_folder.resolve() / 'routing.log'}",
                       f"--stderr={trace_folder.resolve() / 'routing-errors.log'}")
        launch_app("--menus-interaction", *fixture_args, *direction_args, *trace_args, options=options)

    def launch(trigger, direction, outside_input=False, navigation_variant=None, native_trigger=False,
               disable_fitted_scroll=False, resize=False):
        mode = "--menus-menubar-only" if trigger == "File" else "--menus-navigation-only"
        outside_args = ["--menus-outside-input"] if outside_input else []
        variant_args = [f"--menus-navigation-{navigation_variant}"] if navigation_variant else []
        native_args = ["--menus-compact-native-triggers"] if native_trigger else []
        geometry_args = ["--menus-navigation-scroll-geometry"] if args.compact_navigation_fit else []
        if args.compact_navigation_adaptive:
            geometry_args.append("--menus-navigation-adaptive-fit")
        if resize:
            geometry_args.append("--menus-navigation-resize")
        if disable_fitted_scroll:
            geometry_args.append("--menus-navigation-disable-fitted-scroll")
        launch_menu_fixture(direction, mode, *outside_args, *variant_args, *native_args, *geometry_args)
        layouts = (args.size_class,) if args.size_class else ("compact", "regular")
        return wait_for_launch(trigger, "Result: No action", layouts=layouts)

    def launch_stock_control():
        launch_app("--menus-stock-keyboard-control")
        wait_for_launch("Stock button", "Stock activations: 0")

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

    def diagnose_stock_focus():
        launch_stock_control()
        for key in (43, 74, 40):  # The menu gate uses Tab, Home and Return.
            press(key)
            elements = read_elements()
            markers = tuple(label for label in elements if label.startswith(("Stock focus:", "Stock activations:")))
            print(f"CONTROL: HID {key} {markers}", flush=True)
        if "Stock activations: 1" in elements:
            activated = True
        else:
            assert "Stock activations: 0" in elements, f"Unexpected stock activation state: {markers}"
            activated = False
        tap("Stock button")
        expect(f"Stock activations: {2 if activated else 1}")
        print(f"CONTROL: cold keyboard activation={activated}, touch activation verified", flush=True)

    def require_full_keyboard_access():
        preflight = Path(__file__).with_name("verify_sheet_trigger_fka.py")
        subprocess.run(
            [sys.executable, str(preflight), "--native-control-only", "--recover-native-control",
             "--device", args.device, "--bundle", args.bundle,
             "--idb", args.idb, "--companion", args.companion, "--output", str(trace_root / "fka-native-control")],
            check=True, timeout=360,
        )

    def focus_outlines(shot, targets, *, role=None):
        from PIL import Image

        tree_path = shot.with_suffix(".json")
        if not shot.exists() or not tree_path.exists():
            return ()
        entries = json.loads(tree_path.read_text(encoding="utf-8"))
        screen = next((row.get("frame") for row in entries if row.get("type") == "Application"), None)
        if not screen:
            return ()
        with Image.open(shot) as png:
            rgb = png.convert("RGB")
            return tuple(row["AXLabel"] for row in entries
                         if row.get("AXLabel") in targets
                         and (role is None or row.get("role") == role)
                         and row.get("enabled") and row.get("frame")
                         and has_native_focus_outline(rgb, screen, row["frame"]))

    def compare_stock_overflow():
        nonlocal trace_folder, trace_step
        near, restricted, middle, far = ("Near action", "Restricted action", "Middle action", "Far action")
        titles = (near, restricted, middle, far)
        outcomes = []

        def run(direction, prefers_entry):
            nonlocal trace_folder, trace_step
            mode = "preferred-entry" if prefers_entry else "default"
            trace_folder = trace_root / f"{direction.lower()}-stock-overflow-{mode}"
            trace_folder.mkdir(parents=True, exist_ok=True)
            trace_step = 0
            routing = trace_folder / "routing.log"
            measurements = {}
            offsets = {}
            outlined = {}
            touch_qualified = False
            initial = None

            def wait_geometry(stage, condition):
                deadline = time.monotonic() + 4
                while time.monotonic() < deadline:
                    geometry = stock_overflow_geometry(routing.read_text(encoding="utf-8"))
                    if geometry is not None and condition(geometry):
                        if (not geometry["scrollEnabled"] or geometry["rtl"] != (direction == "RTL")
                                or geometry["prefersEntry"] != prefers_entry or set(geometry["children"]) != set(titles)):
                            raise NavigationScrollPolicyError(f"Unexpected native stock geometry in {stage}: {geometry}")
                        offsets[stage] = geometry["contentOffset"]
                        measurements[stage] = geometry
                        return geometry
                    time.sleep(0.2)
                raise NavigationScrollPolicyError(f"No matching native scroll evidence for {stage}")

            def swipe(toward_far):
                x, y, width, height = initial["viewport"]
                left, right = round(x + 0.2 * width), round(x + 0.8 * width)
                start, end = (right, left) if toward_far != initial["rtl"] else (left, right)
                center = round(y + height / 2)
                subprocess.run([*client, "ui", "swipe", str(start), str(center), str(end), str(center),
                                "--duration", "0.35", "--delta", "4"], check=True, timeout=10)
                trace("stock-pan-far" if toward_far else "stock-pan-near")

            def visible(geometry, name):
                return stock_overflow_visible_width(geometry, name) >= geometry["children"][name][2] - 1

            def stock_focus_snapshot(shot):
                from PIL import Image

                tree_path = shot.with_suffix(".json")
                if not shot.exists() or not tree_path.exists():
                    raise NavigationScrollPolicyError("Missing stock focus screenshot or accessibility sample")
                rows = json.loads(tree_path.read_text(encoding="utf-8"))
                screen = next((row.get("frame") for row in rows if row.get("type") == "Application"), None)
                text = routing.read_text(encoding="utf-8")
                geometry = stock_overflow_geometry(text)
                if screen is None or geometry is None:
                    raise NavigationScrollPolicyError("Missing stock focus screen or UIFocus geometry")
                with Image.open(shot) as image:
                    outlined_row, tinted_items = stock_visual_focus(image.convert("RGB"), screen, geometry)
                native_button = stock_native_focused_button(text)
                enabled_labels = [row.get("AXLabel") for row in rows
                                  if row.get("role") == "AXButton" and row.get("enabled") and row.get("frame")]
                return {"rowOutline": outlined_row, "tintedItems": tinted_items, "nativeButton": native_button,
                        "accessibleButton": native_button if enabled_labels.count(native_button) == 1 else None}

            def tab_to(target):
                attempts = outlined[target] = []
                for _ in range(5):
                    current = stock_focus_snapshot(press(43))
                    attempts.append(current)
                    if current["tintedItems"] == (target,) and current["accessibleButton"] == target:
                        return
                raise IngressCalibrationError(f"{target} on the stock scroll row", any(a["tintedItems"] for a in attempts))

            try:
                flags = ["--menus-stock-navigation-overflow"]
                if prefers_entry:
                    flags.append("--menus-stock-overflow-prefer-entry")
                launch_menu_fixture(direction, *flags)
                wait_for_launch(near, restricted, "Stock selections: 0/0/0/0")
                assert not expect(restricted)[restricted]["enabled"], "Stock disabled button is unexpectedly enabled"
                initial = wait_geometry("initial", lambda g: g["width"] > g["viewport"][2] + 40
                                        and visible(g, near) and stock_overflow_visible_width(g, far) == 0)
                start = initial["contentOffset"]
                # Consume the touch-mode handoff outside the scroller, equally in both stock lanes.
                neutral_shot = tap("Stock selections: 0/0/0/0", trace_name="stock-neutral-touch")
                neutral = outlined["neutral"] = stock_focus_snapshot(neutral_shot)
                if neutral["rowOutline"] or neutral["tintedItems"]:
                    raise NavigationScrollPolicyError("Neutral touch did not clear visible keyboard focus on the stock row")
                wait_geometry("neutral", lambda g: abs(g["contentOffset"] - start) <= 2 and visible(g, near)
                              and stock_overflow_visible_width(g, far) == 0)
                expect("Stock selections: 0/0/0/0")
                swipe(toward_far=True)
                wait_geometry("touch-far", lambda g: abs(g["contentOffset"] - start) > 40 and visible(g, far))
                swipe(toward_far=False)
                wait_geometry("touch-back", lambda g: abs(g["contentOffset"] - start) <= 2 and visible(g, near)
                              and stock_overflow_visible_width(g, far) == 0)
                expect("Stock selections: 0/0/0/0")
                touch_qualified = True

                tab_to(near)
                press(44)
                expect("Stock selections: 1/0/0/0")
                wait_geometry("before-offscreen-tab", lambda g: stock_overflow_visible_width(g, far) == 0)
                tab_to(far)
                wait_geometry("keyboard-far", lambda g: abs(g["contentOffset"] - start) > 40 and visible(g, far))
                press(44)
                expect("Stock selections: 1/0/0/1")
            except (AssertionError, KeyError, OSError, ValueError, subprocess.SubprocessError) as error:
                status = "INCONCLUSIVE" if isinstance(error, (IngressCalibrationError, NavigationScrollPolicyError)) else "FAIL"
                detail = str(error)
                trace("failure")
            else:
                status, detail = "PASS", "Touch pan and actual Tab/Space proved near and initially offscreen buttons"
            trace_log = routing.read_text(encoding="utf-8") if routing.exists() else ""
            queries = trace_log.count(" stock overflow focus preference ")
            delegation = trace_log.count(" stock overflow focus preference returnedEntry=true")
            outcomes.append({"direction": direction, "mode": mode, "status": status, "detail": detail,
                             "touchQualified": touch_qualified, "preferenceQueries": queries, "entryDelegations": delegation,
                             "geometry": measurements, "offsets": offsets, "outlines": outlined})
            print(f"{status}: {direction} stock overflow {mode}: {detail} (entry delegations: {delegation})", flush=True)

        for direction in ("LTR", "RTL"):
            run(direction, prefers_entry=False)
            run(direction, prefers_entry=True)
        (trace_root / "stock-overflow-results.json").write_text(json.dumps(outcomes, indent=2) + "\n", encoding="utf-8")
        unresolved = []
        for standard, preferred in zip(outcomes[::2], outcomes[1::2]):
            direction = preferred["direction"]
            if (not standard["touchQualified"] or not preferred["touchQualified"]
                    or stock_overflow_layout(standard["geometry"]["initial"]) != stock_overflow_layout(preferred["geometry"]["initial"])):
                unresolved.append(f"{direction}: stock lanes did not establish the same touch-scroll layout")
            elif preferred["status"] != "PASS":
                unresolved.append(f"{direction}: preferred-entry lane has no complete native proof")
            elif standard["status"] != "PASS" and not preferred["entryDelegations"]:
                unresolved.append(f"{direction}: preferred-entry lane passed without UIKit requesting its preferred entry child")
            elif standard["status"] == "PASS":
                print(f"OBSERVED: {direction} both stock lanes passed; the entry preference was not required.", flush=True)
            else:
                print(f"OBSERVED: {direction} preferred-entry stock lane passed; the default stock lane did not.", flush=True)
        if unresolved:
            raise AssertionError("\n".join(unresolved))

    def compact_ingress():
        nonlocal trace_folder, trace_step
        outcomes = []
        cases = (
            ("menubar", "File", ("Edit",), "Restricted menu", ("New file", "Locked file", "Save file"), ("Copy", "Paste")),
            ("navigation", "Project", ("Docs", "Resources"), "Restricted link", ("Overview", "Settings"), ("User guide",)),
        )

        def run(direction, case, native_trigger, navigation_variant=None, expected_fit=None, scroll_enabled=None):
            nonlocal trace_folder, trace_step
            component, target, neighbors, disabled, opened, other_panel = case
            variant = "native-trigger" if native_trigger else "product"
            if navigation_variant:
                variant = f"{variant}-{navigation_variant}"
            elif expected_fit is False:
                variant = f"{variant}-overflow"
            if scroll_enabled is not None:
                variant += "-scroll-enabled" if scroll_enabled else "-scroll-disabled"
            if args.compact_navigation_adaptive:
                variant += "-adaptive"
            label = f"{direction.lower()}-fka-{component}-{variant}"
            trace_folder = trace_root / label
            trace_folder.mkdir(parents=True, exist_ok=True)
            trace_step = 0
            controls = (target, *neighbors)
            panel_rows = opened + other_panel
            saw_item = None
            verified = []
            geometry = None
            outlines = []
            routing_log = trace_folder / "routing.log"

            def verify_scroll_policy():
                if scroll_enabled is not None:
                    current = navigation_scroll_geometry(routing_log.read_text(encoding="utf-8"))
                    verify_navigation_scroll_policy(geometry, current, scroll_enabled)
                if args.compact_navigation_adaptive:
                    current = navigation_adaptive_geometry(routing_log.read_text(encoding="utf-8"), expected_fit)
                    if current is None:
                        raise NavigationScrollPolicyError("The measured adaptive row changed or has an unexpected native scroll host")

            def expect_closed():
                elements = expect(*controls, disabled, "Result: No action", "Layout: compact", absent=panel_rows)
                assert not elements[disabled]["enabled"], f"{disabled} must remain disabled"

            def expect_opened():
                items = expect(*opened, absent=(*other_panel, *controls, disabled, "Result: No action", "Layout: compact"))
                assert not any(label.startswith("Result: ") for label in items), "Modal AX exposed a background result"
                for label in opened:
                    assert items[label]["type"] == "Button", f"{label} must be a modal action button"
                    assert items[label]["enabled"] == (label != "Locked file"), f"Unexpected enabled state for {label}"

            try:
                launch(target, direction, navigation_variant=navigation_variant, native_trigger=native_trigger,
                       disable_fitted_scroll=scroll_enabled is False)
                expect_closed()
                routing = routing_log.read_text(encoding="utf-8")
                assert ("compact native trigger row" in routing) == native_trigger, "Unexpected trigger comparison variant"
                if expected_fit is not None:
                    deadline = time.monotonic() + 6
                    while time.monotonic() < deadline:
                        geometry = (navigation_adaptive_geometry(routing, expected_fit)
                                    if args.compact_navigation_adaptive else navigation_scroll_geometry(routing))
                        if geometry is not None and (scroll_enabled is None or geometry["isScrollEnabled"] == scroll_enabled):
                            break
                        time.sleep(0.2)
                        routing = routing_log.read_text(encoding="utf-8")
                    assert geometry is not None, "Could not verify the measured Navigation Menu and its native scroll policy"
                    print(f"GEOMETRY: {label} {geometry!r}", flush=True)
                    assert geometry["fits"] == expected_fit, f"Unexpected horizontal geometry for {label}: {geometry!r}"
                    verify_scroll_policy()
                    verified.append("measured-scroll-geometry")

                def tab(phase, attempt):
                    outlined = focus_outlines(press(43), controls, role="AXButton")
                    outlines.append({"phase": phase, "tab": attempt, "outlinedItems": outlined})
                    print(f"FOCUS: {label} {phase} Tab {attempt}: {outlined!r}", flush=True)
                    verify_scroll_policy()
                    return outlined

                initial_shot = trace("adaptive-before-tab") if args.compact_navigation_adaptive else trace_folder / "01-launch.png"
                initial = focus_outlines(initial_shot, controls, role="AXButton")
                outlines.append({"phase": "launch", "outlinedItems": initial})
                print(f"FOCUS: {label} launch: {initial!r}", flush=True)
                calibrate_ingress(initial, tab, target, neighbors)
                expect_closed()
                assert focus_outlines(trace("before-space"), controls, role="AXButton") == (target,), (
                    f"{target} lost its unique outline before Space"
                )
                verify_scroll_policy()
            except (AssertionError, OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
                if isinstance(error, IngressCalibrationError):
                    saw_item = error.saw_item
                status, detail = "INCONCLUSIVE", str(error)
            else:
                phase = "Space after a verified round trip"
                try:
                    press(44)
                    expect_opened()
                    verified.append("opened-isolated-panel")
                    print(f"PASS PHASE: {label}: Space opened the isolated panel {opened!r}", flush=True)

                    phase = "Escape with unchanged result and restored controls"
                    escape_shot = press(41)
                    expect_closed()
                    verified.append("escape-no-action")
                    restored = focus_outlines(escape_shot, controls, role="AXButton")
                    outlines.append({"phase": "after Escape", "outlinedItems": restored})
                    print(f"FOCUS: {label} after Escape: {restored!r}", flush=True)
                    verify_scroll_policy()

                    phase = "First Space after Escape, with no Tab or touch"
                    press(44)
                    expect_opened()
                    verified.append("direct-space-reopen")
                except (AssertionError, OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
                    status = "INCONCLUSIVE" if isinstance(error, NavigationScrollPolicyError) else "FAIL"
                    detail = f"{phase}: {error}"
                else:
                    status, detail = "PASS", f"Space opened {target}, Escape changed no result, and direct Space reopened it"
            if status != "PASS":
                trace("failure")
            outcome = {"case": label, "status": status, "detail": detail, "verified": verified}
            if expected_fit is not None:
                outcome["scrollGeometry"] = geometry
            if scroll_enabled is not None or args.compact_navigation_adaptive:
                trace_lines = routing_log.read_text(encoding="utf-8").splitlines() if routing_log.exists() else ()
                outcome["hardwareItemOutlines"] = outlines
                outcome["internalFocusTrace"] = [line for line in trace_lines if " UIKit focus " in line or " trigger focus " in line]
            outcomes.append(outcome)
            print(f"{status}: {label}: {detail}", flush=True)
            return saw_item

        def run_resize(direction, command):
            nonlocal trace_folder, trace_step
            label = f"{direction.lower()}-fka-navigation-adaptive-resize"
            trace_folder = trace_root / label
            trace_folder.mkdir(parents=True, exist_ok=True)
            trace_step = 0
            routing = trace_folder / "routing.log"
            controls = ("Project", "Docs", "Resources")
            panel = ("Overview", "Settings")
            sequence = 0
            observed = {}

            def closed(result):
                elements = expect(*controls, "Locked", f"Result: {result}", absent=(*panel, "User guide"))
                assert not elements["Locked"]["enabled"], "The restricted link became enabled"

            def opened():
                elements = expect(*panel, absent=(*controls, "Locked", "Layout: compact", "User guide"))
                assert not any(label.startswith("Result: ") for label in elements), "The sheet leaks the background result"
                assert all(elements[row]["enabled"] and elements[row]["type"] == "Button" for row in panel)

            def qualify_target():
                initial = focus_outlines(trace("before-resize-focus"), controls, role="AXButton")
                calibrate_ingress(initial, lambda *_: focus_outlines(press(43), controls, role="AXButton"),
                                  "Project", controls[1:])

            def resize(name, width, sheet):
                nonlocal sequence
                sequence += 1
                temporary = command.with_suffix(".tmp")
                temporary.write_text(json.dumps({"sequence": sequence, "width": width}), encoding="utf-8")
                temporary.replace(command)
                viewport = initial["viewport"] if width is None else width
                fits = width is None
                deadline = time.monotonic() + 6
                measured = None
                applied = ""
                while time.monotonic() < deadline:
                    text = routing.read_text(encoding="utf-8")
                    applied = navigation_resize_trace(text, sequence)
                    measured = navigation_resize_measurement(text, sequence, viewport, initial["row"], fits)
                    if measured is not None and (sheet or navigation_adaptive_geometry(applied, fits) is not None):
                        observed[name] = measured
                        return trace(name)
                    time.sleep(0.2)
                observed[name] = {"requestedViewport": viewport, "fixtureViewport": navigation_fixture_viewport(applied),
                                  "adaptive": navigation_adaptive_measurement(applied), "acceptedMeasurement": measured}
                raise NavigationScrollPolicyError(f"No measured width change for {name} (sequence {sequence}): {observed[name]}")

            try:
                command.unlink(missing_ok=True)
                launch("Project", direction, navigation_variant="fit", resize=True)
                closed("No action")
                initial = None
                deadline = time.monotonic() + 6
                while time.monotonic() < deadline and initial is None:
                    text = routing.read_text(encoding="utf-8")
                    candidate = navigation_adaptive_geometry(text, True)
                    fixture_viewport = navigation_fixture_viewport(text)
                    if candidate is not None and fixture_viewport is not None and abs(candidate["viewport"] - fixture_viewport) <= 1:
                        initial = {**candidate, "fixtureViewport": fixture_viewport}
                    if initial is None:
                        time.sleep(0.2)
                if initial is None or initial["row"] <= 330:
                    raise NavigationScrollPolicyError("The resize fixture did not begin with a measured fitting row")
                observed["initial"] = initial
                qualify_target()
                press(44)
                opened()
                resize("sheet-narrow", 330, sheet=True)
                opened()
                resize("sheet-wide", None, sheet=True)
                opened()
                assert routing.read_text(encoding="utf-8").count(" panel entry group=project ") == 1, (
                    "The sheet lost or restarted its presented group while the trigger row resized"
                )
                press(41)
                closed("No action")
                press(44)
                opened()
                tap("Overview")
                closed("Overview")

                qualify_target()
                narrow = resize("closed-narrow", 330, sheet=False)
                closed("Overview")
                narrowed_focus = focus_outlines(narrow, controls, role="AXButton")
                wide = resize("closed-wide", None, sheet=False)
                closed("Overview")
                widened_focus = focus_outlines(wide, controls, role="AXButton")
                observed["closed-narrow"]["focus"] = narrowed_focus
                observed["closed-wide"]["focus"] = widened_focus
                assert narrowed_focus == widened_focus == ("Project",), (
                    f"Native Project focus did not survive both width changes: {narrowed_focus}, {widened_focus}"
                )
                press(44)
                opened()
            except (AssertionError, OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
                status = "INCONCLUSIVE" if isinstance(error, (IngressCalibrationError, NavigationScrollPolicyError)) else "FAIL"
                detail = str(error)
                trace("failure")
            else:
                status, detail = "PASS", "Sheet, action result and real Project focus survived both width changes"
            outcomes.append({"case": label, "status": status, "detail": detail, "resizeGeometry": observed})
            print(f"{status}: {label}: {detail}", flush=True)

        resize_command = None
        if args.compact_navigation_resize:
            container = subprocess.check_output(
                ["xcrun", "simctl", "get_app_container", args.device, args.bundle, "data"], text=True, timeout=12
            ).strip()
            resize_command = Path(container) / "Documents" / "navigation-width.json"
            assert Path(container).is_absolute() and resize_command.parent.is_dir(), "Missing audit app Documents directory"

        for direction in ("LTR", "RTL"):
            if args.compact_navigation_scroll_policy:
                navigation = cases[1]
                fit = (*navigation[:3], "Locked", *navigation[4:])
                for enabled in (True, False):
                    run(direction, fit, native_trigger=False, navigation_variant="fit", expected_fit=True,
                        scroll_enabled=enabled)
                continue
            if args.compact_navigation_fit:
                navigation = cases[1]
                run(direction, navigation, native_trigger=False, expected_fit=False)
                fit = (*navigation[:3], "Locked", *navigation[4:])
                run(direction, fit, native_trigger=False, navigation_variant="fit", expected_fit=True)
                if resize_command is not None:
                    run_resize(direction, resize_command)
                continue
            for case in cases:
                product_saw_item = run(direction, case, native_trigger=False)
                native_saw_item = run(direction, case, native_trigger=True)
                if case[0] == "navigation" and (product_saw_item is False or native_saw_item is False):
                    # Keep both trigger styles as controls without replacing either scrolling result.
                    run(direction, case, native_trigger=False, navigation_variant="no-scroll")
                    run(direction, case, native_trigger=True, navigation_variant="no-scroll")
        (trace_root / "ingress-results.json").write_text(json.dumps(outcomes, indent=2) + "\n", encoding="utf-8")
        unresolved = [row for row in outcomes if row["status"] != "PASS"]
        if unresolved:
            raise AssertionError("\n".join(f"{row['status']}: {row['case']}: {row['detail']}" for row in unresolved))

    def reopen_with_fka(trigger, rows):
        tab_shot = press(43)
        if args.compact_navigation_comparison and trigger == "Project":
            print(f"Existing Navigation Tab item outline: {focus_outlines(tab_shot, NAVIGATION_TARGETS)!r}", flush=True)
        expect(trigger, "Result: No action", absent=rows)
        press(44)
        expect(*rows)
        press(41)
        expect(trigger, "Result: No action", absent=rows)
        press(44)  # No Tab or tap between dismissal and reopening.
        expect(*rows)

    def check_fka_menubar(_layout, forward):
        rows = ("New file", "Locked file", "Save file")
        assert not expect("Restricted menu")["Restricted menu"]["enabled"], "Restricted menu must remain disabled"
        reopen_with_fka("File", rows)
        expect_file_panel()
        press(81)  # Skip the disabled Locked file action.
        press(40)
        expect("Result: Save file", absent=rows)
        press(44)
        expect(*rows)
        press(forward)  # Skip the disabled Restricted menu trigger.
        expect("Copy", "Paste", absent=rows)
        press(40)
        expect("Result: Copy", absent=("Copy", "Paste"))

    def check_fka_navigation(_layout, forward):
        rows = ("Overview", "Settings")
        assert not expect("Restricted link")["Restricted link"]["enabled"], "Restricted link must remain disabled"
        reopen_with_fka("Project", rows)
        press(81)
        press(40)
        expect("Result: Settings", absent=rows)
        press(44)
        expect(*rows)
        press(forward)  # Skip the disabled link and focus Docs.
        expect("Result: Settings", "Docs", absent=rows)
        press(40)
        expect("Result: Docs 1")

    def compare_navigation_entry():
        menu_rows = ("Overview", "Settings", "User guide")
        expect("Result: No action", absent=menu_rows)
        before = focus_outlines(trace_folder / "01-launch.png", NAVIGATION_TARGETS)
        tab_shot = press(43)
        focused = focus_outlines(tab_shot, NAVIGATION_TARGETS)
        print(f"Navigation item outline before Tab: {before!r}; after Tab: {focused!r}", flush=True)
        press(44)
        if len(focused) != 1:
            observed = tuple(label for label in read_elements() if label in menu_rows or label.startswith("Result:"))
            raise AssertionError(f"No unique Navigation item outline after Tab. After Space: {observed!r}")
        expected = NAVIGATION_TARGETS[focused[0]]
        expect(*expected, absent=tuple(label for label in menu_rows if label not in expected))
        print(f"Verified Space activates the physically identified {focused[0]} trigger", flush=True)

    def tab_to_stock_control(target, neighbor):
        targets = (target, neighbor)
        for _ in range(5):
            outlined = focus_outlines(press(43), targets)
            print(f"Stock FKA Tab outline: {outlined!r}", flush=True)
            if outlined == (target,):
                return
        raise AssertionError(f"Tab did not visibly select stock {target}")

    def compare_stock_menubar(direction, forward, vertical):
        variant = ("--menus-stock-vertical",) if vertical else ()
        launch_menu_fixture(direction, "--menus-stock-compact-menubar", *variant)
        wait_for_launch("File", "Edit", "Stock Edit idle", layouts=("compact",))
        assert not expect("Restricted menu")["Restricted menu"]["enabled"], "Stock separator must stay disabled"
        tab_to_stock_control("File", "Edit")
        press(44)
        expect("New file", "Save file", "Stock action: None", absent=("Edit",))
        print("Verified stock File opened the native sheet after physical Tab and Space", flush=True)
        targets = ("New file", "Save file")
        if vertical:
            rows = expect("Locked file", "Stock row focus: New file", "Stock row arrow: None")
            assert not rows["Locked file"]["enabled"], "Stock Locked file must stay disabled"
            outline = focus_outlines(press(forward), targets)
            observed = tuple(label for label in read_elements() if label.startswith(("Stock row focus:", "Stock row arrow:")))
            print(f"Stock vertical sheet after HID {forward}: outline={outline!r} state={observed!r}", flush=True)
        else:
            tab_to_stock_control(*targets)
            outline = focus_outlines(press(forward), targets)
            press(44)
            observed = tuple(label for label in read_elements() if label.startswith("Stock action:"))
            print(f"Stock horizontal sheet after HID {forward} and Space: outline={outline!r} action={observed!r}",
                  flush=True)

    def expect_fallback(label, *, absent=()):
        elements = expect(label, absent=absent)
        verify_fallback_geometry(elements[label])
        # UIKit may expose only the focusable container when every native action is disabled.
        if label == "Locked menu" and "Locked action" in elements:
            assert not elements["Locked action"]["enabled"], "The action must remain disabled"
        return elements

    def press_fallback(key, group):
        routing_log = trace_folder / "routing.log"
        offset = routing_log.stat().st_size if args.compact_routing_trace else 0
        screenshot = press(key)
        if args.compact_routing_trace:
            for _ in range(12):
                events = routing_log.read_bytes()[offset:].decode(errors="replace")
                if fallback_received_key(events, key, group):
                    return screenshot
                time.sleep(0.15)
            raise MenuPanelInputNotObserved(f"HID {key} did not reach the {group} fallback in the trace")
        return screenshot

    def check_empty_panels(forward, backward, entry_key, verify_opener=None):
        undelivered_activation = []

        def check_activation(group, label, absent=()):
            for key in (40, 44):
                try:
                    press_fallback(key, group)
                except MenuPanelInputNotObserved as error:
                    if key == 40 and not args.empty_panels_touch_entry:
                        raise
                    # Retain the pending verdict while checking Escape and horizontal navigation.
                    undelivered_activation.append(str(error))
                expect_fallback(label, absent=absent)

        def navigate(key, group):
            try:
                press_fallback(key, group)
            except MenuPanelInputNotObserved as error:
                raise MenuPanelInputNotObserved("; ".join([*undelivered_activation, str(error)])) from error

        check_activation("empty", "Empty menu", absent=("Locked action", "Copy"))
        navigate(41, "empty")  # Escape must restore the opener without another Tab.
        expect("Empty", "Result: No action", absent=("Empty menu", "Locked menu", "Copy"))
        if verify_opener is not None:
            verify_opener("Empty")
        press(entry_key)
        expect_fallback("Empty menu")
        print(f"TRACE: {trace_folder.name}: Empty Escape restored its opener and it reopened", flush=True)

        navigate(forward, "empty")  # Skip the disabled trigger and enter the all-disabled group.
        expect_fallback("Locked menu", absent=("Empty menu", "Copy"))
        check_activation("locked", "Locked menu")
        navigate(backward, "locked")
        expect_fallback("Empty menu", absent=("Locked menu", "Locked action"))
        navigate(forward, "empty")
        expect_fallback("Locked menu")
        navigate(forward, "locked")  # Hand off to a group with a real action.
        expect("Copy", absent=("Empty menu", "Locked menu", "Locked action"))
        press(41)
        expect("Edit", "Result: No action", absent=("Copy",))
        if verify_opener is not None:
            verify_opener("Edit")
        press(entry_key)
        expect("Copy")
        press(entry_key)
        expect("Edit", "Result: Copy", absent=("Copy",))
        if undelivered_activation:
            raise MenuPanelInputNotObserved("; ".join(undelivered_activation))

    def exercise_empty_panels():
        nonlocal trace_folder, trace_step
        outcomes = []
        directions = (("LTR", 79, 80), ("RTL", 80, 79))
        triggers = ("Empty", "Locked", "Edit")

        def measured_navigation():
            return navigation_adaptive_geometry(
                (trace_folder / "routing.log").read_text(encoding="utf-8"), not args.empty_navigation_overflow
            )

        def verify_overflow_opener(label):
            for _ in range(12):
                row = measured_navigation()
                element = read_elements().get(label)
                if row is not None and element is not None:
                    viewport_x, _, viewport_width, _ = row["nativeScroll"]["windowFrame"]
                    frame = element["frame"]
                    center = frame["x"] + frame["width"] / 2
                    if frame["width"] > 0 and viewport_x <= center <= viewport_x + viewport_width:
                        return
                time.sleep(0.2)
            raise AssertionError(f"Keyboard return did not reveal {label} in the native scroll viewport")

        def qualify_target(target, initial, adaptive=False):
            def tab(_phase, _attempt):
                outlined = focus_outlines(press(43), triggers, role="AXButton")
                if adaptive and measured_navigation() is None:
                    raise NavigationScrollPolicyError("The fitting Navigation Menu regained a native scroll host")
                return outlined

            calibrate_ingress(focus_outlines(initial, triggers, role="AXButton"), tab, target,
                              tuple(label for label in triggers if label != target))

        wrappers = ("navigation",) if args.empty_navigation_overflow else ("menubar", "navigation")
        for wrapper, (direction, forward, backward) in product(wrappers, directions):
            case = f"{direction.lower()}-{wrapper}-empty-panels"
            trace_folder = trace_root / case
            trace_folder.mkdir(parents=True, exist_ok=True)
            trace_step = 0
            status = "INCONCLUSIVE"
            detail = "The enabled opener did not qualify for keyboard input"
            geometry = None
            try:
                adaptive = wrapper == "navigation" and args.compact_navigation_adaptive
                variant = ("--menus-navigation-adaptive-fit", "--menus-navigation-scroll-geometry") if adaptive else ()
                if args.empty_navigation_overflow:
                    variant += ("--menus-narrow-empty-navigation",)
                launch_menu_fixture(direction, f"--menus-{wrapper}-only", "--menus-empty-panels", *variant)
                layouts = (args.size_class,) if args.size_class else ("compact", "regular")
                initial_labels = ("Empty", "Result: No action") if args.empty_navigation_overflow else ("Empty", "Edit", "Result: No action")
                wait_for_launch(*initial_labels, layouts=layouts)
                initial_rows = expect("Restricted", absent=("Empty menu", "Locked menu", "Copy"))
                if initial_rows["Restricted"]["enabled"]:
                    status = "FAIL"
                    raise AssertionError("Restricted trigger must stay disabled")
                if adaptive:
                    deadline = time.monotonic() + 6
                    while time.monotonic() < deadline and geometry is None:
                        geometry = measured_navigation()
                        if geometry is None:
                            time.sleep(0.2)
                    if geometry is None:
                        raise NavigationScrollPolicyError("Empty-panel Navigation Menu did not measure the required scroll policy")
                    if args.empty_navigation_overflow and geometry["nativeScroll"]["horizontalOverflow"] < 30:
                        raise NavigationScrollPolicyError("The diagnostic row must overflow by at least 30 pt")
                if args.full_keyboard_access:
                    initial = trace("adaptive-before-tab") if adaptive else trace_folder / "01-launch.png"
                    qualify_target("Empty", initial, adaptive)
                    assert focus_outlines(trace("before-space"), triggers, role="AXButton") == ("Empty",), (
                        "Empty lost its unique outline before Space"
                    )
                    if adaptive and measured_navigation() is None:
                        raise NavigationScrollPolicyError("The fitting Navigation Menu changed before qualified Space")
                    status = "FAIL"
                    entry_key = 44
                else:
                    press(43)
                    press(74)
                    entry_key = 40

                # On the calibrated FKA route any later failure is after focus reached the actual trigger.
                # Ordinary HID still needs to show it opened the fallback before judging routing.
                if args.empty_panels_touch_entry:
                    if args.empty_navigation_overflow:
                        verify_overflow_opener("Empty")
                    tap("Empty", trace_name="touch-open-empty")
                else:
                    press(entry_key)
                expect_fallback("Empty menu")
                status = "FAIL"
                check_empty_panels(forward, backward, entry_key,
                                   verify_overflow_opener if args.empty_navigation_overflow else None)
                status, detail = "PASS", "Fallbacks did not select, Escape restored focus, and Copy activated"
            except MenuPanelInputNotObserved as error:
                trace("delivery-unverified")
                status, detail = "INCONCLUSIVE", str(error)
            except (AssertionError, KeyError, OSError, ValueError, subprocess.SubprocessError) as error:
                trace("failure")
                detail = str(error)
            outcomes.append({"case": case, "status": status, "detail": detail, "scrollGeometry": geometry,
                             "entry": "touch" if args.empty_panels_touch_entry else "keyboard"})
            print(f"{status}: {case}: {detail}", flush=True)
        (trace_root / "empty-panels-summary.json").write_text(json.dumps(outcomes, indent=2), encoding="utf-8")

        if args.full_keyboard_access and args.compact_routing_trace:
            comparisons = []
            for direction, _, backward in directions:
                case = f"{direction.lower()}-menubar-locked-direct"
                trace_folder = trace_root / case
                trace_folder.mkdir(parents=True, exist_ok=True)
                trace_step = 0
                result = {"case": case, "status": "INCONCLUSIVE"}
                try:
                    launch_menu_fixture(direction, "--menus-menubar-only", "--menus-empty-panels")
                    wait_for_launch("Empty", "Locked", "Edit", "Result: No action", layouts=("compact",))
                    qualify_target("Locked", trace_folder / "01-launch.png")
                    result["status"] = "FAIL"
                    press(44)
                    expect_fallback("Locked menu", absent=("Empty menu", "Copy"))
                    press_fallback(40, "locked")
                    expect_fallback("Locked menu")
                    closed = press(41)
                    expect("Locked", "Result: No action", absent=("Locked menu", "Locked action"))
                    assert focus_outlines(closed, triggers, role="AXButton") == ("Locked",), "Escape did not restore Locked focus"
                    press(44)
                    rows = expect_fallback("Locked menu")
                    frame = rows["Locked menu"]["frame"]
                    result["focusSinkFrame"] = frame
                    result["positiveFocusSink"] = frame["width"] > 0 and frame["height"] > 0
                    routing_log = trace_folder / "routing.log"
                    before = len(routing_log.read_text(encoding="utf-8"))
                    press(backward)
                    routing = routing_log.read_text(encoding="utf-8")[before:]
                    result["windowArrow"] = f"window press usage={backward} phase=0 " in routing
                    result["panelKey"] = any("panel key=" in line and " group=locked " in line for line in routing.splitlines())
                    result["openedEmpty"] = "Empty menu" in read_elements()
                    if not result["openedEmpty"] and not (result["windowArrow"] or result["panelKey"]):
                        result.update(status="INCONCLUSIVE", detail="Direct open/Return/Escape/reopen verified; no backward arrow reached either observer")
                    else:
                        expect_fallback("Empty menu", absent=("Locked menu", "Locked action"))
                        press(41)
                        expect("Empty", "Result: No action", absent=("Empty menu", "Locked menu", "Locked action"))
                        result.update(status="PASS", detail="Direct Locked route reached Empty without activating an action")
                except MenuPanelInputNotObserved as error:
                    trace("delivery-unverified")
                    result.update(status="INCONCLUSIVE", detail=str(error))
                except (AssertionError, OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
                    trace("failure")
                    result["detail"] = str(error)
                comparisons.append(result)
                print(f"{result['status']}: {case}: {result['detail']}", flush=True)
            (trace_root / "locked-panel-comparison.json").write_text(json.dumps(comparisons, indent=2), encoding="utf-8")

        unresolved = [row for row in outcomes if row["status"] != "PASS"]
        if unresolved:
            raise AssertionError("\n".join(f"{row['status']}: {row['case']}: {row['detail']}" for row in unresolved))

    if args.stock_focus_only:
        trace_folder = trace_root / "stock-focus-control"
        trace_folder.mkdir(parents=True, exist_ok=True)
        diagnose_stock_focus()
        return

    if args.full_keyboard_access:
        trace_folder = trace_root / "fka-native-control"
        trace_folder.mkdir(parents=True, exist_ok=True)
        try:
            require_full_keyboard_access()
        except (AssertionError, KeyError, OSError, ValueError, subprocess.SubprocessError) as error:
            trace("failure")
            raise AssertionError("Full Keyboard Access comparison is inconclusive. Menu checks did not run.") from error

    diagnostics = []
    if args.compact_ingress and (not args.empty_panels or args.compact_navigation_resize):
        diagnostics.append(("Navigation resize" if args.compact_navigation_resize else "Compact menu ingress", compact_ingress))
    if args.compact_stock_overflow:
        diagnostics.append(("UIKit stock overflow", compare_stock_overflow))
    if args.empty_panels:
        diagnostics.append(("Menu groups without enabled actions", exercise_empty_panels))
    if diagnostics:
        # Keep each verdict independent after shared simulator and keyboard calibration.
        unresolved = []
        for name, compare in diagnostics:
            print(f"Starting {name}", flush=True)
            try:
                compare()
            except (AssertionError, KeyError, OSError, ValueError, subprocess.SubprocessError) as error:
                unresolved.append(f"{name}: {error}")
                print(f"Unresolved {name}: {error}", flush=True)
        if unresolved:
            raise AssertionError("\n".join(unresolved))
        return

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
        if args.full_keyboard_access:
            cases = (
                ("fka-menubar", "File", check_fka_menubar, (forward,)),
                ("fka-navigation", "Project", check_fka_navigation, (forward,)),
            )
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
    if args.compact_navigation_comparison:
        for direction in ("LTR", "RTL"):
            for variant in ("no-containment", "no-scroll"):
                name = f"{direction.lower()}-fka-navigation-{variant}"
                trace_folder = trace_root / name
                trace_folder.mkdir(parents=True, exist_ok=True)
                trace_step = 0
                try:
                    launch("Project", direction, navigation_variant=variant)
                    compare_navigation_entry()
                except (AssertionError, KeyError, OSError, ValueError, subprocess.SubprocessError) as error:
                    trace("failure")
                    failures.append(f"{name}: {error}")
                    print(f"FAIL: {failures[-1]}", flush=True)
                else:
                    print(f"PASS: {name}", flush=True)
    if args.compact_stock_menubar:
        for direction, forward in (("LTR", 79), ("RTL", 80)):
            for vertical in (False, True):
                sheet_layout = "vertical" if vertical else "horizontal"
                name = f"{direction.lower()}-stock-menubar-{sheet_layout}"
                trace_folder = trace_root / name
                trace_folder.mkdir(parents=True, exist_ok=True)
                trace_step = 0
                try:
                    compare_stock_menubar(direction, forward, vertical)
                except (AssertionError, KeyError, OSError, ValueError, subprocess.SubprocessError) as error:
                    trace("failure")
                    failures.append(f"{name}: {error}")
                    print(f"FAIL: {failures[-1]}", flush=True)
                else:
                    print(f"RECORDED: {name}", flush=True)
    if args.stock_focus_control:
        trace_folder = trace_root / "stock-focus-control"
        trace_folder.mkdir(parents=True, exist_ok=True)
        trace_step = 0
        try:
            diagnose_stock_focus()
        except (AssertionError, KeyError, OSError, ValueError, subprocess.SubprocessError) as error:
            trace("failure")
            print(f"CONTROL: inconclusive: {error}", flush=True)
    if failures:
        raise AssertionError("\n".join(failures))


if __name__ == "__main__":
    main()
