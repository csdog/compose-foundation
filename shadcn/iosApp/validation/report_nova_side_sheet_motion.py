"""Report the native Nova side Sheet, without deciding visual parity."""

import argparse
import json
from pathlib import Path
from statistics import median
import subprocess

from PIL import Image


UPSTREAM = {
    "commit": "0e5b2e621a9ee4cf6a604bbe6c5c0d5b70561eb4",
    "style_path": "apps/v4/registry/styles/style-nova.css#L1080-L1086",
    "component_path": "apps/v4/registry/bases/base/ui/sheet.tsx#L26-L57",
    "panel": {"offset": "2.5rem", "duration_ms": 200, "easing": "ease-in-out", "opacity_transition": True},
    "backdrop": {"duration_ms": 150, "opacity_transition": True},
}


def pixels(video, filters):
    # Give the pipe monotonic sample indices without changing the recorded PTS.
    return subprocess.check_output(
        ["ffmpeg", "-nostdin", "-v", "error", "-i", str(video), "-vf", f"{filters},settb=1/600,setpts=N",
         "-fps_mode", "passthrough", "-enc_time_base", "1:600", "-f", "rawvideo", "-pix_fmt", "rgb24", "pipe:1"]
    )


def rgb_samples(video, filters, frame_count, width=1):
    result = pixels(video, filters)
    stride = width * 3
    if len(result) != frame_count * stride:
        raise ValueError("Recorded video timestamps and RGB samples do not align")
    return [result[index:index + stride] for index in range(0, len(result), stride)]


def find_trigger(markers, channel, start):
    return next(
        (index for index in range(start, len(markers))
         if markers[index][channel] > 180 and all(markers[index][c] < 80 for c in range(3) if c != channel)),
        None,
    )


def swatch_band(path):
    """Locate the center of the isolated magenta panel content in the steady PNG."""
    with Image.open(path) as source:
        image = source.convert("RGB")
        rows = [i // image.width for i, (r, g, b) in enumerate(image.getdata()) if min(r, b) - g >= 140]
    if not rows:
        return None
    # Crop an even-sized band to keep the subsampled H.264 offsets stable.
    return (round(median(rows)) - 4) // 2 * 2


def swatch_sample(row, stable_width):
    contrast = [min(r, b) - g for r, g, b in zip(row[::3], row[1::3], row[2::3])]
    peak = max(contrast)
    if peak <= 12:
        return None
    # The visible swatch must span most of its steady width before its center is usable.
    active = [index for index, value in enumerate(contrast) if value >= peak * 0.65]
    if len(active) < 0.85 * stable_width:
        return None
    return {
        "center_x_pt": round(median(active) / 3, 3),
        "contrast": round(median(contrast[index] for index in active), 3),
    }


def backdrop_transition(pts, brightness, marker, initial, final):
    change = final - initial
    if abs(change) < 3:
        return {"observed": False, "reason": "The stable backdrop samples had insufficient contrast"}

    def threshold_bracket(threshold):
        for index in range(marker, len(pts)):
            if pts[index] > pts[marker] + 700:
                break
            if (brightness[index] - initial) / change >= threshold:
                return [round(pts[i] - pts[marker], 3) for i in (index - 1, index)]
        return None

    onset = threshold_bracket(0.05)
    completion = threshold_bracket(0.95)
    return {"observed": onset is not None and completion is not None,
            "first_5_percent_bracket_ms": onset, "first_95_percent_bracket_ms": completion}


def video_report(directory):
    video = directory / "recording.mov"
    metadata = subprocess.check_output(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_frames", "-show_streams",
         "-show_entries", "frame=pts_time:stream=width,height", "-of", "json", str(video)]
    )
    (directory / "pts.json").write_bytes(metadata)
    decoded = json.loads(metadata)
    stream = decoded["streams"][0]
    width, height = stream["width"], stream["height"]
    if (width, height) != (1206, 2622):
        raise ValueError("The probe expects the iPhone 17 Pro at native scale")
    pts = [round(float(frame["pts_time"]) * 1000, 3) for frame in decoded["frames"]]
    markers = rgb_samples(video, "format=rgb24,crop=1:1:24:216", len(pts))
    red = find_trigger(markers, 0, 0)
    opened = None if red is None else find_trigger(markers, 1, red + 1)
    closed = None if opened is None else find_trigger(markers, 2, opened + 1)
    if opened is None or closed is None:
        return {"observed": False, "reason": "The video did not contain the red, green, and blue markers in order"}

    backdrop_rect = [48, 426, 24, 24]
    backdrop = rgb_samples(video, "format=rgb24,crop=24:24:48:426,scale=1:1:flags=area", len(pts))
    luminance = [round(sum(rgb) / 3, 3) for rgb in backdrop]
    swatch_y = swatch_band(directory / "opened.png")
    panel = None
    if swatch_y is not None:
        strip = rgb_samples(video, f"format=rgb24,crop={width}:8:0:{swatch_y},scale={width}:1:flags=area",
                            len(pts), width=width)
        fully_open = median(
            sum(min(r, b) - g >= 140 for r, g, b in zip(row[::3], row[1::3], row[2::3]))
            for row, t in zip(strip[opened:closed], pts[opened:closed]) if t >= pts[closed] - 300
        )
        panel = [swatch_sample(row, fully_open) if fully_open > 0 else None for row in strip]

    clean = median(luminance[:opened])
    open_tail = [value for value, t in zip(luminance[opened:closed], pts[opened:closed])
                 if t >= pts[closed] - 300]
    settled = median(open_tail)
    nondecreasing = all(a <= b for a, b in zip(pts, pts[1:]))
    report = {
        "observed": nondecreasing,
        "pts_nondecreasing": nondecreasing,
        "backdrop_patch_xywh_px": backdrop_rect,
        "backdrop_closed_brightness": clean,
        "backdrop_open_brightness": settled,
        "swatch_band_y_px": swatch_y,
        "swatch_note": "Chroma contrast describes effective pixel fade only when most of the swatch is inside the viewport.",
    }
    for phase, index, initial, final in (("opening", opened, clean, settled), ("closing", closed, settled, clean)):
        marker_pts = pts[index]
        report[phase] = {
            "marker_pts_ms": marker_pts,
            "marker_bracket_ms": [round(pts[index - 1] - marker_pts, 3), 0],
            "backdrop_transition": backdrop_transition(pts, luminance, index, initial, final),
            "samples": [
                {"ms_from_marker": round(t - marker_pts, 3), "backdrop_brightness": luminance[i],
                 "panel_swatch": panel[i] if panel else None}
                for i, t in enumerate(pts) if marker_pts - 100 <= t <= marker_pts + 700
            ],
        }
    return report


def layer_report(path):
    if not path.is_file():
        return {"observed": False, "reason": "The app did not write a presentation-layer trace"}
    trace = json.loads(path.read_text())
    report = {}
    for phase, key in (("opening", "openSeconds"), ("closing", "closeSeconds")):
        trigger = trace[key]
        frames = [s for s in trace["samples"] if -0.1 <= s["callbackSeconds"] - trigger <= 0.7]
        intervals = [round((second["displaySeconds"] - first["displaySeconds"]) * 1000, 3)
                     for first, second in zip(frames, frames[1:])]
        positions = [s["presentationX"] for s in frames if s.get("presentationX") is not None]
        report[phase] = {
            "observed_position_change": bool(positions and max(positions) - min(positions) > 0.5),
            "measured_panel_position_span_pt": round(max(positions) - min(positions), 3) if positions else None,
            "largest_display_interval_ms": max(intervals, default=None),
            "samples": [
                {"ms_from_trigger": round((s["callbackSeconds"] - trigger) * 1000, 3),
                 "model_x_pt": s.get("modelX"), "presentation_x_pt": s.get("presentationX"),
                 "presentation_layer_opacity": s.get("presentationOpacity")}
                for s in frames
            ],
        }
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    args = parser.parse_args()
    result = {
        "fixture": "iPhone 17 Pro, Nova light, trailing side, LTR",
        "upstream_expectation": UPSTREAM,
        "video": video_report(args.directory),
        "layers": layer_report(args.directory / "layer-trace.json"),
    }
    (args.directory / "motion.json").write_text(json.dumps(result, indent=2) + "\n")
    print(f"Video markers observed in presentation order: {result['video']['observed']}")
    for phase in ("opening", "closing"):
        print(f"{phase}: presentation X changes observed: "
              f"{result['layers'].get(phase, {}).get('observed_position_change', False)}, "
              f"backdrop: {result['video'].get(phase, {}).get('backdrop_transition', {})}")


if __name__ == "__main__":
    main()
