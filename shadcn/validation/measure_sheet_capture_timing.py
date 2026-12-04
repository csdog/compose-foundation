#!/usr/bin/env python3
"""Measure Sheet request, appearance and backdrop timing in one native recording."""

import argparse
from bisect import bisect_left
import json
from pathlib import Path
import subprocess

from animation_baseline import find_trigger, presentation_times


def backdrop_pixels(video, point, count):
    x, y = point
    raw = subprocess.check_output([
        "ffmpeg", "-nostdin", "-v", "error", "-i", str(video), "-map", "0:v:0",
        "-vf", f"format=rgb24,crop=1:1:{x}:{y},settb=1/600,setpts=N",
        "-enc_time_base", "1:600", "-fps_mode", "passthrough",
        "-f", "rawvideo", "-pix_fmt", "rgb24", "pipe:1",
    ])
    if len(raw) != 3 * count:
        raise ValueError("Backdrop samples and display timestamps have different frame counts")
    return list(zip(raw[::3], raw[1::3], raw[2::3]))


def measure(video):
    times = presentation_times(video)
    request = find_trigger(video, times, (144, 216))
    appearance = find_trigger(video, times, (24, 216))
    before = bisect_left(times, min(request, appearance)) - 1
    if before < 0:
        raise ValueError("No frame before the first marker")

    # Both points sample stationary content outside the Sheet and the marker window signals.
    samples = [backdrop_pixels(video, p, len(times)) for p in ((200, 446), (1000, 446))]
    darkened = [
        all(all(a - b >= 4 for a, b in zip(pixels[before], pixels[index])) for pixels in samples)
        for index in range(before + 1, len(times))
    ]
    # Confirm in a second decoded frame to filter single-frame compression noise.
    index = next((before + 1 + i for i, pair in enumerate(zip(darkened, darkened[1:])) if all(pair)), None)
    if index is None:
        raise ValueError("No sustained backdrop darkening at both sample points")
    backdrop = times[index]

    def measured_event(timestamp):
        index = bisect_left(times, timestamp)
        return {
            "ms": (timestamp - times[0]) / 1000,
            "previousFrameGapMs": (timestamp - times[index - 1]) / 1000 if index else None,
        }

    return {
        "video": video.name,
        "frames": len(times),
        "request": measured_event(request),
        "contentAppearance": measured_event(appearance),
        "visibleBackdrop": measured_event(backdrop),
        "requestToAppearanceMs": (appearance - request) / 1000,
        "requestToVisibleBackdropMs": (backdrop - request) / 1000,
        "appearanceToVisibleBackdropMs": (backdrop - appearance) / 1000,
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("video", type=Path)
    args = parser.parse_args()
    try:
        print(json.dumps(measure(args.video)))
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        print(json.dumps({"video": args.video.name, "error": str(error)}))
        raise SystemExit(1) from error
