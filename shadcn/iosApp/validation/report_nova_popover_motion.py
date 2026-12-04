"""Measure the Nova Popover from visible pixels, independently of its presentation binding."""

import argparse
import json
from pathlib import Path
from statistics import median
import subprocess
import sys

from PIL import Image


WIDTH, HEIGHT, SCALE = 1206, 2622, 3
HOST_BOX = (90, 330, 122, 362)
MAX_TRANSITION_FRAME_GAP_MS = 50
INCONCLUSIVE_FRAME_SAMPLING = 75
UPSTREAM = {
    "revision": "0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4",
    "primitive": "Base UI",
    "style": "Nova",
    "panel_scale_closed": 0.95,
    "panel_scale_open": 1,
    "duration_ms": 100,
    "easing": "ease",
    "opening_from_y_css_px": -8,
    "closing_to_y_css_px": 0,
    "panel_fades": True,
}


class InconclusiveFrameSampling(RuntimeError):
    """The video could not sample a required transition."""


def frame_times(video):
    result = subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
                                      "stream=width,height:frame=pts_time", "-of", "json", video])
    data = json.loads(result)
    stream = data["streams"][0]
    if (stream["width"], stream["height"]) != (WIDTH, HEIGHT):
        raise RuntimeError("Expected a native-resolution iPhone 17 Pro recording")
    pts = [float(entry["pts_time"]) * 1000 for entry in data["frames"]]
    if any(first > second for first, second in zip(pts, pts[1:])):
        raise RuntimeError("Frame timestamps are out of presentation order")
    return pts


def samples(video, filters, count, width=1):
    # The Sheet recorder also stamps decoded frame indices before piping raw pixels.
    raw = subprocess.check_output(
        ["ffmpeg", "-nostdin", "-v", "error", "-i", video, "-vf", f"{filters},settb=1/600,setpts=N",
         "-fps_mode", "passthrough", "-enc_time_base", "1:600", "-f", "rawvideo", "-pix_fmt", "rgb24", "pipe:1"]
    )
    stride = width * 3
    if len(raw) != count * stride:
        raise RuntimeError("Decoded RGB samples and video timestamps do not align")
    return [raw[index:index + stride] for index in range(0, len(raw), stride)]


def luma(row):
    return [sum(rgb) / 3 for rgb in zip(row[::3], row[1::3], row[2::3])]


def card_luma(row):
    # Sample a broad inner region so the moving swatch or text cannot fill it.
    center, radius = len(row) // 2, len(row) // 6
    return median(sorted(row[center - radius:center + radius])[-28:])


def card_span(row, background):
    length = len(row)
    center = length // 2
    card = card_luma(row)
    if card - background < 5:
        return None
    threshold = (card + background) / 2
    # The vertical lane need not inspect system chrome above or below the card.
    margin = length // 4 if length == HEIGHT else 12
    inner = next((i for i in range(margin, center) if min(row[i:i + 12]) > threshold), None)
    outer = next((i + 1 for i in range(length - margin - 1, center, -1)
                  if min(row[i - 11:i + 1]) > threshold), None)
    return [inner, outer] if inner is not None and outer is not None else None


def swatch_span(pixels):
    contrast = [min(r, b) - g for r, g, b in zip(pixels[::3], pixels[1::3], pixels[2::3])]
    if max(contrast) < 20:
        return None
    colored = [i for i, value in enumerate(contrast) if value >= max(contrast) * 0.65]
    return [colored[0], colored[-1] + 1] if len(colored) >= 20 else None


def require_transition_frames(pts, trigger, name):
    start = max(0, trigger - 1)
    finish = next((i for i, time in enumerate(pts[trigger:], trigger) if time >= pts[trigger] + UPSTREAM["duration_ms"]), None)
    if start == trigger or finish is None:
        raise InconclusiveFrameSampling(f"Inconclusive {name} recording: missing frames at the transition boundary")
    gap = max(pts[i] - pts[i - 1] for i in range(start + 1, finish + 1))
    if gap > MAX_TRANSITION_FRAME_GAP_MS:
        raise InconclusiveFrameSampling(
            f"Inconclusive {name} recording: {gap:.1f} ms display gap (limit {MAX_TRANSITION_FRAME_GAP_MS} ms)"
        )


def extract_frame(video, index, output):
    subprocess.run(
        ["ffmpeg", "-nostdin", "-v", "error", "-y", "-i", video,
         "-vf", f"select=eq(n\\,{index})", "-frames:v", "1", output],
        check=True,
    )


def endpoint(directory):
    with Image.open(directory / "opened.png") as source:
        image = source.convert("RGB")
    if image.size != (WIDTH, HEIGHT):
        raise RuntimeError("Opened screenshot and expected simulator dimensions differ")
    swatch = [(index % WIDTH, index // WIDTH) for index, (r, g, b) in enumerate(image.getdata())
              if min(r, b) - g >= 140]
    if not swatch:
        raise RuntimeError("The stable screenshot does not show the SwiftUI swatch")
    sx, sy = (round(median(axis)) for axis in zip(*swatch))
    background = luma(image.crop(HOST_BOX).resize((1, 1), Image.Resampling.BOX).tobytes())[0]
    vx = WIDTH // 2 - 120
    vertical = card_span(luma(image.crop((vx, 0, vx + 16, HEIGHT)).resize(
        (1, HEIGHT), Image.Resampling.BOX).tobytes()), background)
    if vertical is None:
        raise RuntimeError("The stable screenshot does not show a Popover panel vertically")
    hy = round(sum(vertical) / 2)
    horizontal = card_span(luma(image.crop((0, hy, WIDTH, hy + 16)).resize(
        (WIDTH, 1), Image.Resampling.BOX).tobytes()), background)
    if horizontal is None:
        raise RuntimeError("The stable screenshot does not show a Popover panel horizontally")
    if not (horizontal[0] < sx < horizontal[1] and vertical[0] < sy < vertical[1]):
        raise RuntimeError("The stable swatch does not lie inside the measured panel")
    return (vx, hy, sx, sy), horizontal, vertical


def measure(directory):
    video = directory / "recording.mov"
    pts = frame_times(video)
    colors = samples(video, "format=rgb24,crop=1:1:24:216", len(pts))
    starts = []
    for channel in range(3):
        start = next((i for i in range(starts[-1] + 1 if starts else 0, len(pts)) if colors[i][channel] > 180
                      and all(colors[i][other] < 80 for other in range(3) if other != channel)), None)
        if start is None:
            raise RuntimeError(f"The MOV does not show the ordered RGB marker {channel}")
        starts.append(start)
    red, opened, closed = starts
    require_transition_frames(pts, opened, "opening")
    require_transition_frames(pts, closed, "closing")
    extract_frame(video, closed - 1, directory / "opened.png")
    (vx, hy, sx, sy), steady_x, steady_y = endpoint(directory)
    bands = {
        "card_x": (f"crop={WIDTH}:16:0:{hy},scale={WIDTH}:1:flags=area", WIDTH),
        "card_y": (f"crop=16:{HEIGHT}:{vx}:0,scale=1:{HEIGHT}:flags=area", HEIGHT),
        "swatch_x": (f"crop={WIDTH}:8:0:{sy - 4},scale={WIDTH}:1:flags=area", WIDTH),
        "swatch_y": (f"crop=8:{HEIGHT}:{sx - 4}:0,scale=1:{HEIGHT}:flags=area", HEIGHT),
        "host": ("crop=32:32:90:330,scale=1:1:flags=area", 1),
    }
    data = {name: samples(video, f"format=rgb24,{crop}", len(pts), width)
            for name, (crop, width) in bands.items()}
    baseline = [i for i in range(red, opened) if pts[opened] - pts[i] <= 250]
    open_hold = [i for i in range(opened, closed) if pts[closed] - pts[i] <= 250]
    if not baseline or not open_hold:
        raise RuntimeError("The video lacks closed and steady-open reference frames")
    stable_swatches = {axis: swatch_span(data[f"swatch_{axis}"][open_hold[-1]]) for axis in ("x", "y")}
    if None in stable_swatches.values():
        raise RuntimeError("The steady-open video does not show both swatch axes")
    host = [luma(pixel)[0] for pixel in data["host"]]

    def panel_contrast(index):
        return card_luma(luma(data["card_x"][index])) - host[index]

    closed_contrast = median(panel_contrast(i) for i in baseline)
    steady_contrast = median(panel_contrast(i) for i in open_hold) - closed_contrast
    if steady_contrast < 10:
        raise RuntimeError("The panel has insufficient contrast to estimate its fade")

    def bounds_and_scale(bounds, stable):
        if bounds is None:
            return None, None
        return ([round(edge / SCALE, 3) for edge in bounds],
                round((bounds[1] - bounds[0]) / (stable[1] - stable[0]), 4))

    def phase(start, stop):
        frames = []
        for i in range(max(start - 1, 0), stop):
            t = pts[i] - pts[start]
            if t > 450:
                break
            frame = {"ms_from_marker": round(t, 3),
                     "video_pts_ms": round(pts[i], 3),
                     "panel_opacity_estimate": round((panel_contrast(i) - closed_contrast) / steady_contrast, 4),
                     "background_luma": round(host[i], 3)}
            for axis, stable in (("x", steady_x), ("y", steady_y)):
                frame[f"card_{axis}_bounds_pt"], frame[f"card_{axis}_scale"] = bounds_and_scale(
                    card_span(luma(data[f"card_{axis}"][i]), host[i]), stable)
                frame[f"swatch_{axis}_bounds_pt"], frame[f"swatch_{axis}_scale"] = bounds_and_scale(
                    swatch_span(data[f"swatch_{axis}"][i]), stable_swatches[axis])
            if frame["card_y_bounds_pt"] is not None:
                frame["card_top_offset_pt"] = round(frame["card_y_bounds_pt"][0] - steady_y[0] / SCALE, 3)
            frames.append(frame)
        return frames

    result = {"upstream": UPSTREAM, "marker_pts_ms": [round(pts[i], 3) for i in starts],
              "settled_card_px": {"x": steady_x, "y": steady_y}, "settled_swatch_px": stable_swatches,
              "opening": phase(opened, closed), "closing": phase(closed, len(pts))}
    trace = directory / "popover-trace.json"
    if trace.is_file():
        result["native_binding_trace"] = json.loads(trace.read_text())
    with Image.open(directory / "closed.png") as final:
        result["panel_swatch_absent_after_close"] = not any(
            min(r, b) - g >= 140 for r, g, b in final.convert("RGB").crop(
                (steady_x[0], steady_y[0], steady_x[1], steady_y[1])).getdata())
    (directory / "motion.json").write_text(json.dumps(result, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    try:
        measure(parser.parse_args().directory)
    except InconclusiveFrameSampling as error:
        print(error, file=sys.stderr)
        return INCONCLUSIVE_FRAME_SAMPLING
    return 0


if __name__ == "__main__":
    sys.exit(main())
