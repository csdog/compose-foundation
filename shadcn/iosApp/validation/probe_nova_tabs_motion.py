"""Record or replay rendered selection colors in the iPhone Nova Tabs."""

import argparse
from collections import Counter
import json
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


def capture(output, device, companion, idb):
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
        x = round(frame["x"] + frame["width"] / 2)
        y = round(frame["y"] + frame["height"] / 2)
        subprocess.run([*client, "tap", str(x), str(y)], check=True, timeout=10)

    docs = Path(subprocess.check_output([*simctl, "get_app_container", device, BUNDLE, "data"],
                                        text=True).strip()) / "Documents"
    native = docs / "tabs-trace.json"
    native.unlink(missing_ok=True)
    subprocess.run([*simctl, "launch", "--terminate-running-process", device, BUNDLE], check=True)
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


def report(output):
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
    red, change, restore = starts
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
    top = round(max(box["y"] + box["height"] for box in boxes.values()) * SCALE)
    wx, wy = panel_witness(images["initial"], images["selected"], top)
    panel_colors = video_crop(video, len(pts), (wx, wy, wx + 1, wy + 1))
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
              "reselected_panel_witness_rgb": images["reselected"].getpixel((wx, wy))}
    (output / "tabs-motion.json").write_text(json.dumps(result, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--device")
    parser.add_argument("--companion")
    parser.add_argument("--idb", default="idb")
    args = parser.parse_args()
    if args.device or args.companion:
        if not args.device or not args.companion:
            parser.error("--device and --companion must be supplied together")
        capture(args.output, args.device, args.companion, args.idb)
    report(args.output)


if __name__ == "__main__":
    main()
