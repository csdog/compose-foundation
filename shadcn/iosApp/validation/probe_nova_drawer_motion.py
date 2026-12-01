"""Record and check the iPhone Nova Drawer gesture and dismissal paths."""

import argparse
import json
from pathlib import Path
import signal
from statistics import median
import subprocess
import time

from PIL import Image


BUNDLE = "com.toutiaoyan.compose.foundation.audit"
SCREEN = (1206, 2622)
SCALE = 3
COLORS = {"red": (1, 0, 0), "green": (0, 1, 0), "blue": (0, 0, 1),
          "cyan": (0, 1, 1), "yellow": (1, 1, 0), "magenta": (1, 0, 1)}
RELEASE_SWIPES = {"release-slow": 0.85, "release-fast": 0.20}
RELEASE_LANE_Y = 1200
RELEASE_LANE_HEIGHT = SCREEN[1] - RELEASE_LANE_Y
RELEASE_MAX_SAMPLE_GAP_MS = 55
RELEASE_CONFIRM_MS = 80


def capture(output, device, companion, idb, scenario):
    simctl = ["xcrun", "simctl"]
    client = [idb, "--companion", companion, "ui"]

    def expect(label, absent):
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
                if label in rows and absent not in rows:
                    return rows[label]
                last_result = str(tuple(rows))
            time.sleep(0.25)
        raise RuntimeError(f"Expected {label} and the absence of {absent}, got {last_result}")

    def draw(label):
        subprocess.run([*simctl, "io", device, "screenshot", output / f"{label}.png"], check=True)

    def send(*gesture):
        subprocess.run([*client, *map(str, gesture)], check=True, timeout=12)

    def tap(frame):
        send("tap", round(frame["x"] + frame["width"] / 2), round(frame["y"] + frame["height"] / 2))

    docs = Path(subprocess.check_output([*simctl, "get_app_container", device, BUNDLE, "data"],
                                        text=True).strip()) / "Documents"
    artifacts = ("drawer-touch-trace.json", "drawer-appearance.json")
    for filename in artifacts:
        (docs / filename).unlink(missing_ok=True)
    arguments = ["--drawer-motion-reversal"] if scenario == "reversal" else []
    subprocess.run([*simctl, "launch", "--terminate-running-process", device, BUNDLE, *arguments], check=True)
    trigger, heading, close = "Open audit drawer", "Audit drawer", "Close audit drawer"
    try:
        opener = expect(trigger, heading)
    except RuntimeError:
        draw("accessibility-timeout")
        raise
    draw("before")
    with (output / "recording.log").open("w") as log:
        recording = subprocess.Popen([*simctl, "io", device, "recordVideo", "--codec=h264",
                                      output / "recording.mov"], stderr=log)
        try:
            for _ in range(80):
                if "Recording started" in (output / "recording.log").read_text():
                    break
                if recording.poll() is not None:
                    raise RuntimeError("Simulator video ended before sampling")
                time.sleep(0.1)
            else:
                raise RuntimeError("Simulator video did not start")
            time.sleep(0.5)
            tap(opener)
            header = expect(heading, trigger)
            time.sleep(0.6)
            draw("opened")

            if scenario in ("reversal", "reduced"):
                tap(expect(close, trigger))
                if scenario == "reversal":
                    # The fixture reopens from its binding change, not from an idb round trip.
                    time.sleep(0.8)
                    close_button = expect(close, trigger)
                    draw("reopened")
                    tap(close_button)
                expect(trigger, heading)
                time.sleep(0.8)
                draw("button-closed")
                return

            # Match the existing Drawer HID regression's handle coordinate.
            x = SCREEN[0] // SCALE // 2
            y = round(header["y"] - 24)
            distance = round((SCREEN[1] / SCALE - y) * 0.64)
            if scenario in RELEASE_SWIPES:
                send("swipe", x, y, x, y + distance, "--duration", RELEASE_SWIPES[scenario], "--delta", 3)
                expect(trigger, heading)
                time.sleep(0.65)
                draw("swipe-closed")
                return

            send("swipe", x, y, x, y + 28, "--duration", 0.55, "--delta", 3)
            time.sleep(0.65)
            expect(heading, trigger)
            draw("short-released")

            # Travel beyond half the fixture panel's available height, slowly.
            send("swipe", x, y, x, y + distance, "--duration", 0.65, "--delta", 4)
            opener = expect(trigger, heading)
            time.sleep(0.65)
            draw("swipe-closed")

            tap(opener)
            close_button = expect(close, trigger)
            time.sleep(0.65)
            tap(close_button)
            expect(trigger, heading)
            time.sleep(0.65)
            draw("button-closed")
        finally:
            if recording.poll() is None:
                recording.send_signal(signal.SIGINT)
            recording.wait(timeout=15)
            for filename in artifacts:
                if (docs / filename).is_file():
                    (output / filename).write_bytes((docs / filename).read_bytes())


def matches(pixel, color):
    return all(value > 160 if active else value < 90
               for value, active in zip(pixel, COLORS[color]))


def timestamps(video):
    data = subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
                                    "stream=width,height:frame=pts_time", "-of", "json", video])
    info = json.loads(data)
    stream = info["streams"][0]
    if (stream["width"], stream["height"]) != SCREEN:
        raise RuntimeError("Only native-resolution iPhone 17 Pro captures are supported")
    pts = [float(frame["pts_time"]) for frame in info["frames"]]
    if any(a > b for a, b in zip(pts, pts[1:])):
        raise RuntimeError("Video timestamps are not in presentation order")
    return pts


def samples(video, filters, count, stride):
    raw = subprocess.check_output(["ffmpeg", "-nostdin", "-v", "error", "-i", video, "-vf",
                                   f"{filters},settb=1/600,setpts=N", "-fps_mode", "passthrough",
                                   "-enc_time_base", "1:600", "-f", "rawvideo", "-pix_fmt", "rgb24", "pipe:1"])
    if len(raw) != stride * count:
        raise RuntimeError("Video stream and timestamp counts disagree")
    return [raw[index:index + stride] for index in range(0, len(raw), stride)]


def swatch(pixels, y0):
    color = [min(r, b) - g for r, g, b in zip(pixels[::3], pixels[1::3], pixels[2::3])]
    if max(color) < 24:
        return None
    rows = [i for i, value in enumerate(color) if value >= max(color) * 0.65]
    return round((median(rows) + y0) / SCALE, 3) if len(rows) >= 24 else None


def panel_edge(pixels, y0, backdrop):
    brightness = [sum(rgb) / 3 for rgb in zip(pixels[::3], pixels[1::3], pixels[2::3])]
    panel = median(brightness[-240:-160])
    contrast = panel - backdrop
    if abs(contrast) < 12:
        return None
    threshold = (panel + backdrop) / 2
    # This lane misses the heading, handle, buttons and content swatch.
    extreme = min if contrast > 0 else max
    index = next((i for i in range(len(brightness) - 240)
                  if (extreme(brightness[i:i + 18]) - threshold) * contrast > 0), None)
    return round((index + y0) / SCALE, 3) if index is not None else None


def binding_frames(sync, colors):
    markers = []
    start = 0
    for color in colors:
        start = next((index for index in range(start, len(sync)) if matches(sync[index][:3], color)), None)
        if start is None:
            raise RuntimeError(f"No video binding marker {color} for transition {len(markers)}")
        markers.append(start)
        start += 1
    return markers


def panel_samples(video, count):
    y0, height = 1200, SCREEN[1] - 1200
    panel = samples(video, f"format=rgb24,crop=16:{height}:593:{y0},scale=1:{height}:flags=area",
                    count, height * 3)
    edges = samples(video, f"format=rgb24,crop=24:{height}:18:{y0},scale=1:{height}:flags=area",
                    count, height * 3)
    backdrop = samples(video, "format=rgb24,crop=48:48:296:330,scale=1:1:flags=area", count, 3)
    luma = [round(sum(rgb) / 3, 3) for rgb in backdrop]
    positions = [swatch(row, y0) for row in panel]
    boundaries = [panel_edge(row, y0, value) for row, value in zip(edges, luma)]
    return positions, boundaries, luma


def release_video_samples(video, count):
    # Preserve one native-height lane through the bottom edge, and sample the clock and
    # markers from the same independently recorded frame in a single decode.
    height = RELEASE_LANE_HEIGHT
    filters = (
        "format=rgb24,split=4[sync][clock][lane][scrim];"
        "[sync]crop=61:1:24:216,transpose=clock[markers];"
        f"[clock]crop={18 * 8 * SCALE}:1:0:{89 * SCALE},scale=18:1:flags=area,transpose=clock[ticks];"
        f"[lane]crop=24:{height}:84:{RELEASE_LANE_Y},scale=1:{height}:flags=area[bottom];"
        "[scrim]crop=48:48:296:330,scale=1:1:flags=area[backdrop];"
        "[markers][ticks][bottom][backdrop]vstack=inputs=4"
    )
    frames = samples(video, filters, count, (61 + 18 + height + 1) * 3)
    return (
        [frame[:61 * 3] for frame in frames],
        [display_tick(frame[61 * 3:(61 + 18) * 3]) for frame in frames],
        [tuple(sum(frame[pos:pos + 3]) / 3 for pos in range((61 + 18) * 3, len(frame), 3))
         for frame in frames],
    )


def display_tick(row):
    tiles = [row[i:i + 3] for i in range(0, len(row), 3)]
    bits = [1 if min(rgb) >= 192 else 0 if max(rgb) <= 64 else None for rgb in tiles]
    if len(bits) != 18 or bits[:2] != [0, 1] or None in bits:
        return None
    return sum(bit << index for index, bit in enumerate(bits[2:]))


def release_samples_quality(pts, ticks, first, last):
    if any(tick is None for tick in ticks[first:last + 1]):
        raise RuntimeError("Missing the visible display clock during the release interval")
    video_gaps = [(pts[i + 1] - pts[i]) * 1000 for i in range(first, last)]
    clock_gaps = [(ticks[i + 1] - ticks[i]) % 65_536 for i in range(first, last)]
    if any(not 0 < gap <= RELEASE_MAX_SAMPLE_GAP_MS for gap in (*video_gaps, *clock_gaps)):
        raise RuntimeError(f"Sparse or repeated release samples: video {video_gaps}, optical clock {clock_gaps}")
    if abs(sum(video_gaps) - sum(clock_gaps)) > 2 * (1000 / 60):
        raise RuntimeError("The release video PTS and visible clock elapsed times disagree")
    return {"max_video_gap_ms": round(max(video_gaps), 3), "max_display_clock_gap_ms": max(clock_gaps)}


def report_display_release(output, video, pts, native, appearance, scenario):
    sync, ticks, lanes = release_video_samples(video, len(pts))
    initial, opened, closed = binding_frames(sync, ("red", "green", "blue"))
    baseline = [lanes[i] for i in range(initial, opened) if matches(sync[i][:3], "red")][-3:]
    if not baseline:
        raise RuntimeError("Missing the fixture's closed pose before opening")
    reference = [median(values) for values in zip(*baseline)]
    dragging = next((i for i in range(opened + 1, closed) if matches(sync[i][180:183], "cyan")), None)
    if dragging is None:
        raise RuntimeError("Missing the visible beginning of the release swipe")

    def distance(frame):
        bottom = [abs(value - expected) for value, expected in zip(frame[:-1], reference[:-1])]
        # Several adjacent rows must disagree, so isolated compression noise does not
        # make an otherwise closed fixture appear to retain a panel.
        deviation = max(sum(bottom[row:row + 6]) / 6 for row in range(0, len(bottom), 6))
        return deviation, abs(frame[-1] - reference[-1])

    distances = [distance(frame) for frame in lanes]
    resting = [distances[i] for i in range(opened, dragging) if pts[dragging] - pts[i] <= 0.25]
    if not resting or median(panel for panel, _ in resting) < 30 or median(scrim for _, scrim in resting) < 6:
        raise RuntimeError("The open Drawer or scrim does not contrast with the closed display")

    def is_clear(index):
        panel, scrim = distances[index]
        return panel <= 8 and scrim <= 5

    if not matches(sync[closed - 1][:3], "green") or is_clear(closed - 1):
        raise RuntimeError("Missing an open-binding frame with visible content immediately before the close")
    first_clear = None
    confirmed = None
    for index in range(closed, len(pts)):
        if not matches(sync[index][:3], "blue"):
            break  # XCTest can leave the app after the delay in the closed pose.
        if not is_clear(index):
            first_clear = None
            continue
        if first_clear is None:
            first_clear = index
        if (pts[index] - pts[first_clear]) * 1000 >= RELEASE_CONFIRM_MS:
            confirmed = index
            break
    if confirmed is None:
        raise RuntimeError("No continuously clear panel and scrim before leaving the audit app")

    bracket = [round(max(0, pts[first_clear - 1] - pts[closed]) * 1000, 3),
               round((pts[first_clear] - pts[closed - 1]) * 1000, 3)]
    frames = [{"ms_from_first_blue": round((pts[i] - pts[closed]) * 1000, 3),
               "display_clock_tick": ticks[i], "bottom_lane_difference": round(distances[i][0], 3),
               "scrim_difference": round(distances[i][1], 3), "clear": is_clear(i)}
              for i in range(closed - 1, confirmed + 1)]
    evidence_path = output / f"drawer-{scenario}.json"
    result = {"appearance": appearance, **native, "exit_bracket_ms": bracket,
              "closing": frames}
    try:
        quality = release_samples_quality(pts, ticks, closed - 1, confirmed)
        # The overlays are committed independently. These writes must be near the native
        # event to associate the trace with the video, but do not timestamp presentation.
        native_close_ms = int(native["native_events"][1]["seconds"] * 1000)
        marker_clock_offsets = [(tick - native_close_ms + 32_768) % 65_536 - 32_768
                                for tick in ticks[closed - 1:closed + 1]]
        if any(abs(offset) > 80 for offset in marker_clock_offsets):
            raise RuntimeError(f"The binding marker is too far from the native close: {marker_clock_offsets} ms")
        quality["adjacent_clock_writes_vs_native_close_ms"] = marker_clock_offsets
    except RuntimeError as error:
        result["display_evidence_error"] = str(error)
        evidence_path.write_text(json.dumps(result, indent=2) + "\n")
        raise
    result["display_evidence"] = quality
    evidence_path.write_text(json.dumps(result, indent=2) + "\n")
    print(f"VIDEO: {scenario} visible exit bracket {bracket} ms; sampling {quality}", flush=True)


def appearance_for(output, scenario):
    path = output / "drawer-appearance.json"
    if scenario == "gesture" and not path.is_file():
        return None  # Offline replay of the original light capture.
    appearance = json.loads(path.read_text())
    expected_color = "light" if scenario == "gesture" else "dark"
    expected_motion = scenario == "reduced"
    if appearance != {"colorScheme": expected_color, "swiftUIReduceMotion": expected_motion,
                      "uiKitReduceMotion": expected_motion}:
        raise RuntimeError(f"Unexpected system appearance for {scenario}: {appearance}")
    return appearance


def report_gestures(output, video, pts, sync, trace, appearance):
    count = len(pts)
    markers = binding_frames(sync, ("red", "green", "blue", "green", "blue"))
    lifecycle = [event for event in trace if event["kind"] in {"openBinding", "closeBinding", "onDismiss"}]
    if [event["kind"] for event in lifecycle] != ["openBinding", "closeBinding", "onDismiss"] * 2:
        raise RuntimeError(f"Expected exactly one callback for each of the two dismissals: {lifecycle}")
    bindings = [event for event in lifecycle if event["kind"] != "onDismiss"]
    first_open, swipe_close, second_open, _ = markers[1:]
    fingers = []
    for index in range(first_open + 1, swipe_close + 1):
        before, current = sync[index - 1][180:183], sync[index][180:183]
        if matches(current, "cyan") and not matches(before, "cyan"):
            fingers.append(("down", index))
        if matches(current, "yellow") and not matches(before, "yellow"):
            fingers.append(("up", index))
    # The last release marker can be committed one frame after the close marker.
    if len(fingers) == 3:
        released = next((index for index in range(swipe_close + 1, second_open)
                         if matches(sync[index][180:183], "yellow")), None)
        if released is not None:
            fingers.append(("up", released))
    if [kind for kind, _ in fingers] != ["down", "up"] * 2:
        raise RuntimeError("Expected real touch markers for the short and long drags")

    positions, boundaries, luma = panel_samples(video, count)
    short_down, short_up, long_down, long_up = [index for _, index in fingers]
    closed_luma = median(luma[markers[0]:first_open])
    open_pose = [index for index in range(first_open, short_down) if pts[index] >= pts[short_down] - 0.3]
    if not open_pose or positions[open_pose[-1]] is None or boundaries[open_pose[-1]] is None:
        raise RuntimeError("No settled panel swatch and edge before the short swipe")
    resting, resting_edge = positions[open_pose[-1]], boundaries[open_pose[-1]]
    open_luma = median(luma[index] for index in open_pose)
    if closed_luma - open_luma < 6:
        raise RuntimeError("The open/closed scrim contrast is too low to measure")

    def frames(start, end):
        return [{"ms": round((pts[i] - pts[start]) * 1000, 3), "swatch_y_pt": positions[i],
                 "edge_y_pt": boundaries[i], "scrim_opacity_relative_to_open":
                 round((closed_luma - luma[i]) / (closed_luma - open_luma), 4)}
                for i in range(start, end)]

    def motion_end(start, stop):
        return next((i for i in range(start, stop) if pts[i] - pts[start] > 0.75), stop)

    touches = [event for event in trace if event["kind"].startswith("touch")
               and bindings[0]["seconds"] < event["seconds"] <= bindings[1]["seconds"]]
    # A touch on the trigger can end immediately before or during the open update.
    first_start = next((index for index, event in enumerate(touches) if event["kind"] == "touchBegan"), None)
    if first_start is None:
        raise RuntimeError("UIKit did not receive a drag between the first open and close")
    touches = touches[first_start:]
    transitions = [index for index, event in enumerate(touches) if event["kind"] != "touchMoved"]
    if [touches[index]["kind"] for index in transitions] != ["touchBegan", "touchEnded"] * 2:
        raise RuntimeError("Expected two released UIKit drags before the binding closes")
    gestures = []
    for first, last, contact in zip((short_down, long_down), (short_up, long_up),
                                    (touches[transitions[0]:transitions[1] + 1],
                                     touches[transitions[2]:transitions[3] + 1])):
        if len(contact) < 3:
            raise RuntimeError("A video gesture lacked actual UIKit movement")
        gestures.append({"touch_events": contact, "frames": frames(first, last)})
    gestures[1]["release_to_close_binding_ms"] = round((bindings[1]["seconds"]
                                                       - touches[transitions[3]]["seconds"]) * 1000, 3)

    result = {
        "source": "iPhone 17 Pro Nova Drawer, no snap points", "appearance": appearance,
        "resting_swatch_y_pt": resting,
        "resting_edge_y_pt": resting_edge, "closed_scrim_luma": closed_luma, "open_scrim_luma": open_luma,
        "video_binding_marker_seconds": [pts[i] for i in markers[1:]], "native_events": trace,
        "opening": frames(first_open, motion_end(first_open, short_down)),
        "short_drag": gestures[0], "short_release": frames(short_up, motion_end(short_up, long_down)),
        "long_drag": gestures[1], "swipe_close": frames(long_up, motion_end(long_up, second_open)),
        "button_close": frames(markers[-1], motion_end(markers[-1], count)),
        "screenshot_sizes": {path.name: Image.open(path).size for path in output.glob("*.png")},
    }
    (output / "drawer-motion.json").write_text(json.dumps(result, indent=2) + "\n")
    short_peak = max((frame["swatch_y_pt"] - resting for frame in gestures[0]["frames"]
                      if frame["swatch_y_pt"] is not None), default=0)
    long_peak = max((frame["swatch_y_pt"] - resting for frame in gestures[1]["frames"]
                     if frame["swatch_y_pt"] is not None), default=0)
    if short_peak < 14 or long_peak <= short_peak:
        raise RuntimeError(f"Missing follow-through during touch drags: {short_peak:.1f} pt and {long_peak:.1f} pt")
    if not any(abs(frame["swatch_y_pt"] - resting) <= 2 for frame in result["short_release"]
               if frame["swatch_y_pt"] is not None):
        raise RuntimeError("The short drag did not visibly return to its settled position")
    if min(frame["scrim_opacity_relative_to_open"] for frame in gestures[1]["frames"]) >= 0.80:
        raise RuntimeError("The scrim did not visibly lighten during the dismissal drag")
    print("PASS: native short drag returns, long drag moves the panel and scrim, two close callbacks")


def native_lifecycle(trace, scenario):
    reversing = scenario == "reversal"
    lifecycle = [event for event in trace if event["kind"] in {"openBinding", "closeBinding", "onDismiss"}]
    expected = ["openBinding", "closeBinding"] * (2 if reversing else 1) + ["onDismiss"]
    if [event["kind"] for event in lifecycle] != expected:
        raise RuntimeError(f"Expected exactly one onDismiss, after the final close: {lifecycle}")
    result = {"native_events": lifecycle}
    if reversing:
        interval = (lifecycle[2]["seconds"] - lifecycle[1]["seconds"]) * 1000
        if not 0 < interval < 400:
            raise RuntimeError(f"Native reopen landed outside the 400 ms dismissal: {interval:.1f} ms")
        result["close_to_reopen_ms"] = round(interval, 3)
        print(f"PASS: native close interrupted after {interval:.1f} ms and final close called onDismiss once", flush=True)
    elif scenario == "reduced":
        print("PASS: UIKit and SwiftUI observed Reduce Motion and close called onDismiss once", flush=True)
    else:
        contacts = [event for event in trace
                    if lifecycle[0]["seconds"] < event["seconds"] <= lifecycle[1]["seconds"]
                    and event["kind"] in {"touchBegan", "touchMoved", "touchEnded"}]
        assert len(contacts) >= 3, "Expected a drag with at least one movement sample"
        down, up = contacts[0], contacts[-1]
        assert down["kind"] == "touchBegan" and up["kind"] == "touchEnded", "Expected one released UIKit drag"
        travel = up["y"] - down["y"]
        duration = up["touchSeconds"] - down["touchSeconds"]
        assert travel > 0 and duration > 0, "Drag had no downward travel or timing"
        sample = next((event for event in reversed(contacts[:-1])
                       if up["touchSeconds"] - event["touchSeconds"] >= 0.04), None)
        assert sample is not None and up["touchSeconds"] - sample["touchSeconds"] <= 0.10, (
            "No UIKit position sample within 40–100 ms before release"
        )
        release_velocity = (up["y"] - sample["y"]) / (up["touchSeconds"] - sample["touchSeconds"])
        result["gesture"] = {"travel_pt": travel, "duration_ms": round(duration * 1000, 3),
                             "estimated_release_velocity_pt_s": round(release_velocity, 2)}
        print(f"PASS: UIKit drag traveled {travel:.1f} pt in {duration * 1000:.1f} ms "
              f"and dismissed once, estimated release velocity {release_velocity:.1f} pt/s", flush=True)
    return result


def report_lifecycle(output, video, pts, sync, native, appearance, scenario):
    reversing = scenario == "reversal"
    # Old recordings reuse green and blue. New reversal recordings mark each transition separately.
    old_colors = ("green", "blue", "green", "blue") if reversing else ("green", "blue")
    colors = ("red", *(event.get("marker", old) for event, old in zip(native["native_events"][:-1], old_colors)))
    initial, opened, closed, *remaining = binding_frames(sync, colors)

    positions, edges, luma = panel_samples(video, len(pts))
    settled_until = closed
    if scenario in RELEASE_SWIPES:
        settled_until = next((i for i in range(opened + 1, closed) if matches(sync[i][180:183], "cyan")), None)
        if settled_until is None:
            raise RuntimeError("No video marker for the beginning of the swipe")
    steady = [index for index in range(opened, settled_until) if pts[index] >= pts[settled_until] - 0.3]
    swatches = [positions[index] for index in steady if positions[index] is not None]
    if not swatches:
        raise RuntimeError("The panel never reached a visible open pose")
    rest = median(swatches)
    rest_edges = [edges[index] for index in steady if edges[index] is not None]
    rest_edge = median(rest_edges) if rest_edges else None
    closed_luma = median(luma[initial:opened])
    open_luma = median(luma[index] for index in steady)
    if closed_luma - open_luma < 6:
        raise RuntimeError("The open/closed scrim contrast is too low to measure")

    def ratio(index):
        return (closed_luma - luma[index]) / (closed_luma - open_luma)

    def frames(start, end):
        return [{"ms": round((pts[i] - pts[start]) * 1000, 3), "swatch_y_pt": positions[i],
                 "edge_y_pt": edges[i], "scrim_opacity_relative_to_open": round(ratio(i), 4)}
                for i in range(start, end)]

    result = {"appearance": appearance, **native, "resting_swatch_y_pt": rest,
              "resting_edge_y_pt": rest_edge}
    failures = []
    if reversing:
        reopened, final_close = remaining
        result["interrupted_close"] = frames(closed, reopened)
        result["reopen"] = frames(reopened, final_close)
        if not any((positions[index] is not None and positions[index] > rest + 2)
                   or (edges[index] is not None and rest_edge is not None and edges[index] > rest_edge + 2)
                   for index in range(closed, reopened)):
            failures.append("Inconclusive video: no visible intermediate dismissal before reopen")
        if not any(positions[index] is not None and abs(positions[index] - rest) <= 2 and ratio(index) >= 0.85
                   for index in range(reopened, final_close) if pts[index] >= pts[final_close] - 0.3):
            failures.append("The reopened panel and scrim did not visibly return to their settled pose")
    elif scenario == "reduced":
        # Retain both bracket frames so sparse sampling cannot turn an unsampled transition into a pass.
        for name, start, target in (("opening", opened, "open"), ("closing", closed, "closed")):
            limit = next((i for i in range(start, len(pts)) if pts[i] - pts[start] > 0.10), len(pts))
            states = []
            for index in range(start - 1, limit):
                if positions[index] is None and abs(ratio(index)) <= 0.15:
                    states.append("closed")
                elif positions[index] is not None and abs(positions[index] - rest) <= 2 and abs(ratio(index) - 1) <= 0.15:
                    states.append("open")
                else:
                    states.append("intermediate")
            result[name] = frames(start - 1, limit)
            for frame, state in zip(result[name], states):
                frame["state"] = state
            if (len(states) < 2 or states[0] == target or target not in states or "intermediate" in states
                    or not all(state == target for state in states[states.index(target):])):
                failures.append(f"Inconclusive or animated {name} with system Reduce Motion: {states}")
            else:
                bracket_ms = (pts[start - 1 + states.index(target)] - pts[start - 1]) * 1000
                result[f"{name}_bracket_ms"] = round(bracket_ms, 3)
                if bracket_ms > 100:
                    failures.append(f"Inconclusive {name}: {bracket_ms:.1f} ms between settled frames")
    else:
        settled = next((i for i in range(closed, len(pts))
                        if positions[i] is None and edges[i] is None and abs(ratio(i)) <= 0.15), None)
        if settled is None:
            raise RuntimeError("No clear panel and scrim after the swipe")
        # The binding change occurred between the prior frame and the marker frame.
        result["exit_bracket_ms"] = [round((pts[max(closed, settled - 1)] - pts[closed]) * 1000, 3),
                                     round((pts[settled] - pts[closed - 1]) * 1000, 3)]
        result["closing"] = frames(closed, min(settled + 1, len(pts)))
        print(f"VIDEO: {scenario} exit bracket {result['exit_bracket_ms']} ms", flush=True)
    if scenario not in RELEASE_SWIPES and (positions[-1] is not None or abs(ratio(len(pts) - 1)) > 0.15):
        failures.append("The final video frame still shows the Drawer or scrim")
    (output / f"drawer-{scenario}.json").write_text(json.dumps(result, indent=2) + "\n")
    if failures:
        raise RuntimeError("; ".join(failures))
    if reversing:
        print("PASS: visible close reversed and final close called onDismiss once")
    elif scenario == "reduced":
        print("PASS: UIKit and SwiftUI observed Reduce Motion; no intermediate frame within either 100 ms bracket")


def report(output, scenario, display_release_evidence=False):
    appearance = appearance_for(output, scenario)
    trace = json.loads((output / "drawer-touch-trace.json").read_text())
    native = native_lifecycle(trace, scenario) if scenario in ("reversal", "reduced", *RELEASE_SWIPES) else None
    video = output / "recording.mov"
    pts = timestamps(video)
    if display_release_evidence:
        report_display_release(output, video, pts, native, appearance, scenario)
        return
    sync = samples(video, "format=rgb24,crop=61:1:24:216", len(pts), 61 * 3)
    if native is not None:
        report_lifecycle(output, video, pts, sync, native, appearance, scenario)
    else:
        report_gestures(output, video, pts, sync, trace, appearance)


def compare_releases(output, display_release_evidence=False):
    slow, fast = [json.loads((output / case / f"drawer-{case}.json").read_text())
                  for case in RELEASE_SWIPES]
    if display_release_evidence and not all("display_evidence" in case for case in (slow, fast)):
        raise RuntimeError("Both swipes require validated display clock and video samples")
    assert abs(slow["gesture"]["travel_pt"] - fast["gesture"]["travel_pt"]) <= 4, "Swipe travel differs"
    assert fast["gesture"]["estimated_release_velocity_pt_s"] > slow["gesture"]["estimated_release_velocity_pt_s"], (
        "The fast swipe did not have a higher estimated release velocity"
    )
    slow_min, slow_max = slow["exit_bracket_ms"]
    fast_min, fast_max = fast["exit_bracket_ms"]
    assert fast_max < slow_min, f"Inconclusive exit timings: fast {fast_min}–{fast_max} ms, slow {slow_min}–{slow_max} ms"
    print(f"PASS: faster swipe exited in {fast_min}–{fast_max} ms, slower swipe in {slow_min}–{slow_max} ms")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--device")
    parser.add_argument("--companion")
    parser.add_argument("--idb", default="idb")
    parser.add_argument("--compare-releases", action="store_true")
    parser.add_argument("--display-release-evidence", action="store_true")
    parser.add_argument("--case", choices=("gesture", "dark-gesture", "reversal", "reduced", *RELEASE_SWIPES),
                        default="gesture")
    args = parser.parse_args()
    if args.compare_releases:
        compare_releases(args.output, args.display_release_evidence)
        return
    if args.display_release_evidence and args.case not in RELEASE_SWIPES:
        parser.error("--display-release-evidence requires a release case")
    if args.device or args.companion:
        if not args.device or not args.companion:
            parser.error("--device and --companion must be supplied together")
        capture(args.output, args.device, args.companion, args.idb, args.case)
    report(args.output, args.case, args.display_release_evidence)


if __name__ == "__main__":
    main()
