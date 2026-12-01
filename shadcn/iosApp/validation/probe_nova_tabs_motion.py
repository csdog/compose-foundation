"""Record or replay rendered selection colors in the iPhone Nova Tabs."""

import argparse
import asyncio
from collections import Counter
import json
import logging
from pathlib import Path
import signal
import subprocess
import time

from PIL import Image


BUNDLE = "com.toutiaoyan.compose.foundation.audit"
WIDTH, HEIGHT, SCALE = 1206, 2622, 3
TABS = ("Overview", "Analytics")
UPSTREAM = {"revision": "0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4", "duration_ms": 150,
            "easing": [0.4, 0, 0.2, 1], "style": "Nova"}
COLORS = {"red": (1, 0, 0), "green": (0, 1, 0), "blue": (0, 0, 1),
          "Overview": (0, 1, 1), "Analytics": (1, 1, 0)}
CRITICAL_GAP_MS = 50


def tap_center(frame):
    return (round(frame["x"] + frame["width"] / 2), round(frame["y"] + frame["height"] / 2))


async def tap_in_rapid_succession(companion, first, second):
    from idb.common.hid import tap_to_events
    from idb.common.types import HIDDelay, TCPAddress
    from idb.grpc.client import Client

    host, port = companion.rsplit(":", 1)
    events = [*tap_to_events(*tap_center(first), duration=0.02),
              HIDDelay(duration=0.090), *tap_to_events(*tap_center(second), duration=0.02)]
    async with Client.build(TCPAddress(host, int(port)), logging.getLogger(__name__)) as client:
        await client.send_events(events)


def capture(output, device, companion, idb, scenario, variant):
    simctl = ["xcrun", "simctl"]
    client = [idb, "--companion", companion, "ui"]

    def expect(tab):
        other = next(value for value in TABS if value != tab)
        deadline = time.monotonic() + 60
        last_result = "no accessibility response"
        while (remaining := deadline - time.monotonic()) > 0:
            try:
                raw = subprocess.check_output([*client, "describe-all", "--api", "ax"],
                                              timeout=min(10, remaining))
                rows = {row["AXLabel"]: row["frame"] for row in json.loads(raw)
                        if row.get("AXLabel") and "frame" in row}
            except (subprocess.TimeoutExpired, subprocess.CalledProcessError) as error:
                last_result = str(error)
            else:
                if all(name in rows for name in (*TABS, f"{tab} panel")) and f"{other} panel" not in rows:
                    return rows
                last_result = str(tuple(rows))
            time.sleep(0.25)
        raise RuntimeError(f"Expected the {tab} panel, got {last_result}")

    def snap(name):
        subprocess.run([*simctl, "io", device, "screenshot", output / f"{name}.png"], check=True)

    def tap(frame):
        x, y = tap_center(frame)
        subprocess.run([*client, "tap", str(x), str(y)], check=True, timeout=10)

    docs = Path(subprocess.check_output([*simctl, "get_app_container", device, BUNDLE, "data"],
                                        text=True).strip()) / "Documents"
    native = docs / "tabs-trace.json"
    native.unlink(missing_ok=True)
    launch = [*simctl, "launch", "--terminate-running-process", device, BUNDLE]
    if variant == "line":
        launch.append("--line-tabs")
    subprocess.run(launch, check=True)
    try:
        rows = expect("Overview")
    except RuntimeError:
        snap("accessibility-timeout")
        raise
    (output / "tab-frames.json").write_text(json.dumps({tab: rows[tab] for tab in TABS}, indent=2) + "\n")
    snap("initial")
    log_path = output / "recording.log"
    with log_path.open("w") as log:
        recording = subprocess.Popen([*simctl, "io", device, "recordVideo", "--codec=h264",
                                      output / "recording.mov"], stderr=log)
        try:
            for _ in range(80):
                if "Recording started" in log_path.read_text():
                    break
                if recording.poll() is not None:
                    raise RuntimeError("Simulator video ended before sampling")
                time.sleep(0.1)
            else:
                raise RuntimeError("Simulator video did not start")
            time.sleep(0.6)
            if scenario == "reversal":
                asyncio.run(asyncio.wait_for(
                    tap_in_rapid_succession(companion, rows["Analytics"], rows["Overview"]), timeout=10))
            else:
                tap(rows["Analytics"])
                rows = expect("Analytics")
                time.sleep(0.5)
                snap("selected")
                tap(rows["Overview"])
            expect("Overview")
            time.sleep(0.6)
            snap("reselected")
        finally:
            if recording.poll() is None:
                recording.send_signal(signal.SIGINT)
            recording.wait(timeout=15)
            if native.is_file():
                (output / native.name).write_bytes(native.read_bytes())
    if scenario == "reversal":
        # Calibrate the other color endpoint after saving the two-tap native trace and video.
        tap(rows["Analytics"])
        expect("Analytics")
        time.sleep(0.5)
        snap("selected")


def matches(pixel, color):
    return all(value > 160 if active else value < 90
               for value, active in zip(pixel, COLORS[color]))


def timestamps(video):
    payload = subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
                                       "stream=width,height:frame=pts_time", "-of", "json", video])
    data = json.loads(payload)
    stream = data["streams"][0]
    if (stream["width"], stream["height"]) != (WIDTH, HEIGHT):
        raise RuntimeError("Expected a native-resolution iPhone 17 Pro recording")
    pts = [float(frame["pts_time"]) * 1000 for frame in data["frames"]]
    if any(a > b for a, b in zip(pts, pts[1:])):
        raise RuntimeError("Video timestamps are out of presentation order")
    return pts


def video_crop(video, count, box):
    left, top, right, bottom = box
    width, height = right - left, bottom - top
    filters = f"format=rgb24,crop={width}:{height}:{left}:{top},settb=1/600,setpts=N"
    raw = subprocess.check_output(["ffmpeg", "-nostdin", "-v", "error", "-i", video, "-vf", filters,
                                   "-fps_mode", "passthrough", "-enc_time_base", "1:600", "-f", "rawvideo",
                                   "-pix_fmt", "rgb24", "pipe:1"])
    stride = width * height * 3
    if len(raw) != count * stride:
        raise RuntimeError("Decoded RGB samples and timestamps do not align")
    return [raw[index:index + stride] for index in range(0, len(raw), stride)]


def inner_box(frame):
    # Exclude the focus border and shadow. The central rows include glyphs and flat fill.
    return tuple(round(value * SCALE) for value in (
        frame["x"] + frame["width"] * 0.15, frame["y"] + frame["height"] * 0.26,
        frame["x"] + frame["width"] * 0.85, frame["y"] + frame["height"] * 0.74,
    ))


def rgb_distance(first, second):
    return max(abs(a - b) for a, b in zip(first, second))


def verify_line_endpoints(output):
    images = {}
    for name in ("initial", "selected", "reselected"):
        with Image.open(output / f"{name}.png") as source:
            images[name] = source.convert("RGB")
    boxes = json.loads((output / "tab-frames.json").read_text())
    witnesses = {}
    for tab in TABS:
        frame = boxes[tab]
        x = round((frame["x"] + frame["width"] / 2) * SCALE)
        y = round((frame["y"] + frame["height"] / 2) * SCALE)
        inactive_name = "selected" if tab == TABS[0] else "initial"
        background = images[inactive_name].getpixel((x, y + 21 * SCALE))
        rows = []
        for row in range(y + 12 * SCALE, y + 21 * SCALE):
            initial, selected, reselected = (list(image.crop((x - 8, row, x + 8, row + 1)).getdata())
                                              for image in images.values())
            if all(rgb_distance(a, b) > 50 for a, b in zip(initial, selected)):
                inactive = selected if inactive_name == "selected" else initial
                if any(rgb_distance(pixel, background) > 4 for pixel in inactive):
                    raise RuntimeError(f"{tab} displayed chrome while unselected")
                if any(rgb_distance(a, b) > 4 for a, b in zip(initial, reselected)):
                    raise RuntimeError(f"{tab} did not restore its initial underline state")
                rows.append(row)
        if (not 2 * SCALE - 1 <= len(rows) <= 2 * SCALE + 1
                or rows[-1] - rows[0] + 1 != len(rows)):
            raise RuntimeError(f"Expected a 2 pt {tab} underline, measured {len(rows) / SCALE:.2f} pt")
        witnesses[tab] = (x, rows[len(rows) // 2])
    print("PASS: Each line tab shows a 2 pt underline only in its selected state", flush=True)
    return witnesses


def masks(initial, selected, box):
    first, second = (list(image.crop(box).getdata()) for image in (initial, selected))
    start_bg, end_bg = (Counter(pixels).most_common(1)[0][0] for pixels in (first, second))
    stable_fill = [i for i, (a, b) in enumerate(zip(first, second))
                   if rgb_distance(a, start_bg) <= 2 and rgb_distance(b, end_bg) <= 2]
    glyph_strength = [(min(rgb_distance(a, start_bg), rgb_distance(b, end_bg)), i)
                      for i, (a, b) in enumerate(zip(first, second))]
    visible = [pair for pair in glyph_strength if pair[0] > 20]
    glyph_core = [i for _, i in sorted(visible, reverse=True)[:max(30, len(visible) // 5)]]
    if len(stable_fill) < 40 or len(glyph_core) < 20:
        raise RuntimeError(f"No stable fill or glyph pixels inside {box}")
    return {"background": stable_fill, "foreground": glyph_core}


def mean_colors(frames, mask):
    offsets = [3 * index for index in mask]
    return [tuple(sum(frame[index + channel] for index in offsets) / len(offsets) for channel in range(3))
            for frame in frames]


def panel_witness(initial, selected, top):
    a = initial.crop((0, top, WIDTH, HEIGHT)).getdata()
    b = selected.crop((0, top, WIDTH, HEIGHT)).getdata()
    same_position = [index for index, (old, new) in enumerate(zip(a, b))
                     if matches(old, "Overview") and matches(new, "Analytics")]
    if not same_position:
        raise RuntimeError("No shared panel witness location in the two settled screenshots")
    index = same_position[len(same_position) // 2]
    # Use the center of the witness's row, not the first pixel at a compressed edge.
    row = [point % WIDTH for point in same_position if point // WIDTH == index // WIDTH]
    return (row[len(row) // 2], top + index // WIDTH)


def project_color(value, start, end):
    vector = [b - a for a, b in zip(start, end)]
    energy = sum(change * change for change in vector)
    if energy < 9:
        return None
    return round(sum((current - original) * delta for current, original, delta in zip(value, start, vector))
                 / energy, 4)


def video_evidence(output, underline_witnesses=None):
    video = output / "recording.mov"
    pts = timestamps(video)
    marker = video_crop(video, len(pts), (24, 216, 25, 217))
    starts = []
    for color in ("red", "green", "blue"):
        start = next((i for i in range(starts[-1] + 1 if starts else 0, len(pts))
                      if matches(marker[i], color)), None)
        if start is None:
            raise RuntimeError(f"No {color} selection marker in the recording")
        starts.append(start)
    images = {}
    for name in ("initial", "selected", "reselected"):
        with Image.open(output / f"{name}.png") as source:
            images[name] = source.convert("RGB")
    boxes = json.loads((output / "tab-frames.json").read_text())
    regions = {tab: inner_box(boxes[tab]) for tab in TABS}
    readings = {}
    endpoints = {}
    for tab, box in regions.items():
        frames = video_crop(video, len(pts), box)
        masks_by_role = masks(images["initial"], images["selected"], box)
        readings[tab] = {role: mean_colors(frames, mask) for role, mask in masks_by_role.items()}
        endpoints[tab] = {"sample_count": {role: len(mask) for role, mask in masks_by_role.items()}}
        for name, image in images.items():
            pixels = image.crop(box).tobytes()
            endpoints[tab][name] = {role: [round(channel, 3) for channel in mean_colors([pixels], mask)[0]]
                                    for role, mask in masks_by_role.items()}
        if underline_witnesses:
            x, y = underline_witnesses[tab]
            underline = (x - 3, y, x + 3, y + 1)
            readings[tab]["underline"] = mean_colors(video_crop(video, len(pts), underline), range(6))
            endpoints[tab]["sample_count"]["underline"] = 6
            for name, image in images.items():
                endpoints[tab][name]["underline"] = list(mean_colors([image.crop(underline).tobytes()], range(6))[0])
    top = round(max(box["y"] + box["height"] for box in boxes.values()) * SCALE)
    wx, wy = panel_witness(images["initial"], images["selected"], top)
    panel_colors = video_crop(video, len(pts), (wx, wy, wx + 1, wy + 1))
    return pts, starts, readings, endpoints, regions, panel_colors, (wx, wy), images["reselected"]


def report(output, underline_witnesses=None):
    pts, starts, readings, endpoints, regions, panel_colors, (wx, wy), reselected = video_evidence(
        output, underline_witnesses
    )
    red, change, restore = starts
    native = json.loads((output / "tabs-trace.json").read_text())
    selection_events = [event for event in native["events"] if event["kind"] == "selection"]
    if [event["tab"] for event in selection_events] != ["Analytics", "Overview"]:
        raise RuntimeError("The selection binding did not change exactly twice in response to the taps")

    phases = []
    for initial, start, stop, tab, binding in zip((red, change), (change, restore), (restore, len(pts)),
                                                   reversed(TABS), selection_events):
        before = next((i for i in reversed(range(initial, start)) if pts[start] - pts[i] >= 35), initial)
        steady = next((i for i in range(start, stop) if pts[i] - pts[start] >= 400), None)
        if steady is None or not matches(panel_colors[steady], tab):
            raise RuntimeError(f"The recording lacks the settled {tab} panel")
        panel_start = next((i for i in range(start, stop) if matches(panel_colors[i], tab)), None)
        pressed = next(event for event in reversed(native["events"])
                       if event["kind"] == "touchEnded" and event["seconds"] <= binding["seconds"])
        attached = next(event for event in native["events"] if event["kind"] == "panelAppeared"
                        and event["tab"] == tab and event["seconds"] >= binding["seconds"])
        frames = []
        for index in range(start - 1, steady + 1):
            frame = {"pts_ms": round(pts[index], 3), "ms_from_binding_marker": round(pts[index]-pts[start], 3),
                     "panel": next((value for value in TABS if matches(panel_colors[index], value)), None)}
            for item, roles in readings.items():
                frame[item] = {role: {"rgb": [round(channel, 3) for channel in values[index]],
                                      "progress": project_color(values[index], values[before], values[steady])}
                               for role, values in roles.items()}
            frames.append(frame)
        phases.append({"selection": tab, "color_endpoint_pts_ms": [pts[before], pts[steady]],
                       "touch_to_selection_ms": round((binding["seconds"] - pressed["seconds"]) * 1000, 3),
                       "selection_to_panel_attached_ms": round((attached["seconds"] - binding["seconds"]) * 1000, 3),
                       "marker_to_panel_pixels_ms": round(pts[panel_start] - pts[start], 3),
                       "largest_pts_gap_ms": round(max(pts[i] - pts[i-1]
                                                       for i in range(start, steady + 1)), 3),
                       "frames": frames})
    result = {"upstream": UPSTREAM, "tab_regions_px": regions, "panel_witness_px": [wx, wy],
              "native_trace": native, "transitions": phases, "screenshot_endpoints_rgb": endpoints,
              "reselected_panel_witness_rgb": reselected.getpixel((wx, wy))}
    (output / "tabs-motion.json").write_text(json.dumps(result, indent=2) + "\n")


def report_remaining_native(output, scenario):
    native = json.loads((output / "tabs-trace.json").read_text())
    touches, changes, panels = (
        [event for event in native["events"] if event["kind"] == kind]
        for kind in ("touchEnded", "selection", "panelAppeared")
    )
    reduced = scenario == "reduced"
    if native.get("reduceMotion") is not reduced or native.get("swiftUIReduceMotion") is not reduced:
        raise RuntimeError(f"Unexpected effective Reduce Motion, UIKit {native.get('reduceMotion')}, "
                           f"SwiftUI {native.get('swiftUIReduceMotion')}")
    if ([event["tab"] for event in touches] != list(TABS)
            or [event["tab"] for event in changes] != list(reversed(TABS))
            or [event["tab"] for event in panels] != [*TABS, TABS[0]]):
        raise RuntimeError("Expected two real taps, two binding changes, and both new panels")
    latency = [(change["seconds"] - touch["seconds"]) * 1000 for touch, change in zip(touches, changes)]
    attachment = [(panel["seconds"] - change["seconds"]) * 1000 for panel, change in zip(panels[1:], changes)]
    interval = (changes[1]["seconds"] - changes[0]["seconds"]) * 1000
    if any(not 0 <= value <= 100 for value in (*latency, *attachment)) or attachment[0] >= interval:
        raise RuntimeError("Selection or panel attachment did not respond before the next transition")
    if scenario == "reversal" and not 20 <= interval < UPSTREAM["duration_ms"]:
        raise RuntimeError(f"Native tab changes were {interval:.1f} ms apart, outside the reversal window")
    return {"status": "verified", "UIKitReduceMotion": native["reduceMotion"],
            "SwiftUIReduceMotion": native["swiftUIReduceMotion"],
            "touchToSelectionMs": [round(value, 3) for value in latency],
            "selectionToPanelAttachedMs": [round(value, 3) for value in attachment],
            "betweenSelectionsMs": round(interval, 3)}


def require_dense_frames(pts, first, last):
    gaps = [pts[i] - pts[i - 1] for i in range(first + 1, last + 1)]
    if not gaps or min(gaps) <= 0 or max(gaps) > CRITICAL_GAP_MS + 0.01:
        raise RuntimeError(f"Unusable video cadence around the transition: {max(gaps, default=0):.1f} ms max")
    return round(max(gaps), 3)


def report_remaining_pixels(output, scenario):
    pts, (_, first, second), readings, endpoints, regions, panel_colors, witness, reselected = video_evidence(output)
    result = {"status": "inconclusive", "panels": list(TABS), "regionsPx": regions, "panelWitnessPx": witness,
              "colorEvidence": "Both foreground glyph regions; background projections are diagnostic"}
    limit = next((i for i in range(second, len(pts)) if pts[i] - pts[second] > 240), len(pts))
    indices = (range(first - 1, limit) if scenario == "reversal" else
               [i for start, stop in ((first, second), (second, limit)) for i in range(start - 1, stop)
                if pts[i] - pts[start] <= 160])
    frames = {}
    for index in indices:
        projected = {tab: {role: project_color(values[index], endpoints[tab]["initial"][role],
                                               endpoints[tab]["selected"][role])
                           for role, values in readings[tab].items()} for tab in TABS}
        frames[index] = {"ptsMs": pts[index], "colors": projected,
                         "panel": next((tab for tab in TABS if matches(panel_colors[index], tab)), None)}
    result["frames"] = list(frames.values())
    result["bindingMarkerPtsMs"] = [pts[first], pts[second]]

    def color(index):
        return tuple(frames[index]["colors"][tab]["foreground"] for tab in TABS)

    def at_endpoint(index, endpoint):
        return (frames[index]["panel"] == TABS[endpoint]
                and all(value is not None and abs(value - endpoint) <= 0.12 for value in color(index)))

    def intermediate(index):
        return all(value is not None and 0.15 <= value <= 0.85 for value in color(index))

    try:
        if not matches(reselected.getpixel(witness), "Overview") or any(
            rgb_distance(endpoint["initial"]["foreground"], endpoint["reselected"]["foreground"]) > 4
            for endpoint in endpoints.values()
        ):
            raise RuntimeError("The final screenshot does not match the initial foreground and Overview panel")
        if scenario == "reversal":
            if not at_endpoint(first - 1, 0):
                raise RuntimeError("No sampled Overview endpoint before the rapid taps")
            settled = next((i for i in range(second, limit) if at_endpoint(i, 0)), None)
            if settled is None:
                raise RuntimeError("No sampled Overview endpoint after reversal")
            result["maximumFrameGapMs"] = require_dense_frames(pts, first - 1, settled)
            before = [i for i in range(first, second) if intermediate(i) and frames[i]["panel"] == "Analytics"]
            after = [i for i in range(second, settled) if intermediate(i) and frames[i]["panel"] == "Overview"]
            if not before or not after or any(at_endpoint(i, 1) for i in range(first, settled)):
                raise RuntimeError("Video does not establish visible interruption and return from an intermediate color")
            if any(abs(a - b) > 0.35 for a, b in zip(color(before[-1]), color(after[0]))):
                raise RuntimeError("Color samples across the reversal are too far apart to establish continuity")
            result["returnToOverviewBracketMs"] = round(pts[settled] - pts[second - 1], 3)
        else:
            brackets = []
            for start, target in ((first, 1), (second, 0)):
                if not at_endpoint(start - 1, 1 - target):
                    raise RuntimeError("Missing the other settled endpoint before a reduced-motion selection")
                settled = next((i for i in frames if start <= i and pts[i] - pts[start] <= 150
                                and at_endpoint(i, target)), None)
                transition = [i for i in frames if start <= i and (settled is None or i < settled)
                              and pts[i] - pts[start] <= 150]
                if any(any(value is not None and 0.15 <= value <= 0.85 for value in color(i))
                       for i in transition):
                    result["status"] = "mismatch"
                    raise RuntimeError("An intermediate label color was visible with system Reduce Motion enabled")
                if settled is None:
                    raise RuntimeError("Missing the new settled endpoint under Reduce Motion")
                require_dense_frames(pts, start - 1, settled)
                bracket = pts[settled] - pts[start - 1]
                if bracket > CRITICAL_GAP_MS + 0.01 or any(
                    not at_endpoint(i, 1 - target) for i in range(start, settled)
                ):
                    raise RuntimeError("The frame bracket does not show a direct change between settled endpoints")
                brackets.append(round(bracket, 3))
            result["sampledEndpointChangeBracketsMs"] = brackets
    except RuntimeError as error:
        result["reason"] = str(error)
    else:
        result["status"] = "verified"
    return result


def report_remaining(output, scenario):
    try:
        native = report_remaining_native(output, scenario)
    except (RuntimeError, OSError, ValueError, KeyError) as error:
        (output / "tabs-native.json").write_text(json.dumps({"status": "failed", "reason": str(error)}, indent=2) + "\n")
        raise
    (output / "tabs-native.json").write_text(json.dumps(native, indent=2) + "\n")
    print(f"PASS: native {scenario}, {native}", flush=True)
    try:
        pixel = report_remaining_pixels(output, scenario)
    except (RuntimeError, OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        pixel = {"status": "inconclusive", "reason": str(error)}
    (output / "tabs-pixel-evidence.json").write_text(json.dumps(pixel, indent=2) + "\n")
    print(f"PIXELS: {scenario} {pixel['status']} {pixel.get('reason', '')}", flush=True)
    if pixel["status"] == "mismatch":
        raise RuntimeError(pixel["reason"])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--device")
    parser.add_argument("--companion")
    parser.add_argument("--idb", default="idb")
    parser.add_argument("--case", choices=("settled", "reversal", "reduced"), default="settled")
    parser.add_argument("--variant", choices=("default", "line"), default="default")
    args = parser.parse_args()
    if args.device or args.companion:
        if not args.device or not args.companion:
            parser.error("--device and --companion must be supplied together")
        try:
            capture(args.output, args.device, args.companion, args.idb, args.case, args.variant)
        except (RuntimeError, TimeoutError, OSError, subprocess.SubprocessError) as error:
            if args.case == "settled" or not (args.output / "tabs-trace.json").is_file():
                raise
            (args.output / "capture-error.txt").write_text(str(error) + "\n")
    underline_witnesses = verify_line_endpoints(args.output) if args.variant == "line" else None
    if args.case == "settled":
        report(args.output, underline_witnesses)
    else:
        report_remaining(args.output, args.case)


if __name__ == "__main__":
    main()
