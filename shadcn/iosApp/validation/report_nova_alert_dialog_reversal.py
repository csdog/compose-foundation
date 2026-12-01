"""Compare the binding and callback trace with pixels from the actual alert media."""

import argparse
import json
from pathlib import Path
from statistics import median
import subprocess

from PIL import Image, ImageChops


MARKER_PIXEL = (24, 216)
MARKERS = {
    "before": (True, False, False),
    "open": (False, True, False),
    "first-close": (False, False, True),
    "reopen": (False, True, True),
    "final-close": (True, True, False),
}


def is_marker(pixel, stage):
    return all(value > 165 if present else value < 95 for value, present in zip(pixel, MARKERS[stage]))


def validate_trace(trace):
    events = trace["events"]
    if trace["reduceMotion"]:
        raise ValueError("The animated reversal requires Reduce Motion to be off")
    stages = [event for event in events if event["name"] in MARKERS]
    if [(event["name"], event["presented"]) for event in stages] != [
        ("open", True), ("first-close", False), ("reopen", True), ("final-close", False),
    ]:
        raise ValueError(f"Unexpected binding state changes: {stages}")
    opened, first_close, reopened, final = [stage["time"] for stage in stages]
    if not (opened < first_close < reopened < final) or reopened - first_close >= 0.1:
        raise ValueError("The reopen did not interrupt the configured 100 ms exit")
    callbacks = [event for event in events if event["name"] == "dismissed"]
    if any(event["presented"] for event in callbacks):
        raise ValueError(f"A dismissal callback executed while the alert was presented: {callbacks}")
    first_callbacks = [event["time"] for event in callbacks if first_close <= event["time"] < reopened]
    final_callbacks = [event["time"] for event in callbacks if final <= event["time"]]
    if len(first_callbacks) > 1 or len(final_callbacks) != 1 or len(callbacks) != len(first_callbacks) + 1:
        raise ValueError(f"Unexpected callback placement or duplicate dismissal: {callbacks}")
    if not any(event["name"] == "media-appeared" and opened <= event["time"] < first_close for event in events):
        raise ValueError("The alert did not mount its actual media view")
    if not any(event["name"] == "media-disappeared" and final <= event["time"] for event in events):
        raise ValueError("The final close did not remove the actual media view")
    if any(event["name"] == "confirm" for event in events):
        raise ValueError("Programmatic presentation unexpectedly activated confirmation")
    return {
        "reopen_ms_after_first_close": (reopened - first_close) * 1000,
        "interrupted_close_callback_ms_after_binding": [(time - first_close) * 1000 for time in first_callbacks],
        "final_callback_ms_after_binding": (final_callbacks[0] - final) * 1000,
    }


def pixels(video, crop, count):
    raw = subprocess.check_output([
        "ffmpeg", "-nostdin", "-v", "error", "-i", video, "-vf",
        f"format=rgb24,{crop},settb=1/600,setpts=N", "-fps_mode", "passthrough", "-enc_time_base", "1:600",
        "-f", "rawvideo", "-pix_fmt", "rgb24", "pipe:1",
    ])
    if len(raw) != count * 3:
        raise ValueError("The decoded video frames could not be matched to their timestamps")
    return list(zip(raw[::3], raw[1::3], raw[2::3]))


def contrast(pixel):
    red, green, blue = pixel
    return max(0, min(red, blue) - green)


def media_crop(directory):
    with Image.open(directory / "opened.png") as image:
        red, green, blue = image.convert("RGB").split()
        mask = ImageChops.subtract(ImageChops.darker(red, blue), green).point(lambda value: 255 if value > 170 else 0)
        box = mask.getbbox()
    if box is None:
        raise ValueError("The open alert screenshot has no media swatch")
    x, y = (box[0] + box[2]) // 2, (box[1] + box[3]) // 2
    for filename, should_show in (("before.png", False), ("reopened.png", True), ("closed.png", False)):
        with Image.open(directory / filename) as image:
            if (contrast(image.convert("RGB").getpixel((x, y))) > 170) != should_show:
                raise ValueError(f"Unexpected rendered alert media state in {filename}")
    return f"crop=12:12:{x - 6}:{y - 6},scale=1:1:flags=area"


def measure(directory):
    trace = json.loads((directory / "trace.json").read_text())
    timing = validate_trace(trace)
    video = directory / "recording.mov"
    frames = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "frame=pts_time", "-of", "json", video,
    ]))["frames"]
    pts = [float(frame["pts_time"]) * 1000 for frame in frames]
    if pts != sorted(pts):
        raise ValueError("Video frames are not in presentation order")
    signals = pixels(video, f"crop=1:1:{MARKER_PIXEL[0]}:{MARKER_PIXEL[1]}", len(pts))
    positions = {}
    start = 0
    for stage in MARKERS:
        index = next((i for i in range(start, len(pts)) if is_marker(signals[i], stage)), None)
        if index is None:
            raise ValueError(f"The video did not sample the {stage} marker")
        positions[stage] = index
        start = index + 1

    strength = [contrast(pixel) for pixel in pixels(video, media_crop(directory), len(pts))]
    first_close, reopen, final = (positions[key] for key in ("first-close", "reopen", "final-close"))
    first_hold = [strength[i] for i in range(positions["open"], first_close) if pts[first_close] - pts[i] <= 250]
    if not first_hold or median(first_hold) <= 150:
        raise ValueError("The video did not sample steady opened media before closing")
    stable = median(first_hold)
    normalized = [score / stable for score in strength]
    partial = [i for i in range(first_close, reopen) if 0.08 < normalized[i] < 0.97]
    if not partial:
        raise ValueError("The video did not observe a partially visible panel before the reopen marker")
    if min(normalized[first_close:reopen]) <= 0.08:
        raise ValueError("The video observed full media disappearance before reopening")
    reopened = [normalized[i] for i in range(reopen, final) if pts[final] - pts[i] <= 250]
    if not reopened or median(reopened) < 0.95:
        raise ValueError("The reopened panel did not return to its initial media visibility")
    absent = next((i for i in range(final, len(pts)) if max(normalized[i:]) <= 0.05), None)
    if absent is None or pts[-1] - pts[absent] < 200:
        raise ValueError("The recording did not observe persistent media removal after final close")

    report = {
        **timing,
        "marker_pts_ms": {stage: pts[index] for stage, index in positions.items()},
        "first_absent_media_frame_ms_after_final_marker": pts[absent] - pts[final],
        "sampled_interrupted_exit_media": [
            {"ms_after_first_close_marker": pts[i] - pts[first_close], "relative_magenta_contrast": normalized[i]}
            for i in partial
        ],
        "reopened_media_relative_magenta_contrast": median(reopened),
        "native_events": trace["events"],
    }
    (directory / "reversal.json").write_text(json.dumps(report, indent=2) + "\n")
    print("PASS: intermediate Alert Dialog pixels, reopened media, final removal and compatible dismissal callbacks")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--marker", nargs=2, metavar=("STAGE", "PNG"))
    args = parser.parse_args()
    if args.marker:
        stage, path = args.marker
        with Image.open(path) as image:
            raise SystemExit(0 if is_marker(image.convert("RGB").getpixel(MARKER_PIXEL), stage) else 1)
    measure(args.directory)


if __name__ == "__main__":
    main()
