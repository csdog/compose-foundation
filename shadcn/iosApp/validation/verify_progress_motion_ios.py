"""Measure the visible Progress tracks and synchronized markers in a simulator recording."""

import argparse
import itertools
import json
import subprocess
from pathlib import Path


WIDTH = 240
HEIGHT = 144
MARKERS = {
    (False, True, False): "increase",
    (True, True, False): "interruptible",
    (True, False, True): "reverse",
}


def sample_frames(recording):
    timestamps = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
        "frame=best_effort_timestamp_time", "-of", "json", str(recording)
    ]))["frames"]
    # Decode one pixel frame per FFprobe timestamp. Give the raw output its own monotonic clock.
    video = subprocess.check_output([
        "ffmpeg", "-v", "error", "-i", str(recording), "-vf",
        "scale=402:-2:flags=area,crop=240:144:(iw-240)/2:(ih-144)/2,settb=1/600,setpts=N",
        "-fps_mode", "passthrough", "-enc_time_base", "1:600", "-f", "rawvideo", "-pix_fmt", "rgb24", "pipe:1"
    ])
    size = WIDTH * HEIGHT * 3
    if len(video) != size * len(timestamps):
        raise ValueError("Frame count does not match the recorded display timestamps")
    for index, timestamp in enumerate(timestamps):
        frame = memoryview(video)[index * size:(index + 1) * size]
        marker_start = (36 * WIDTH + 120) * 3
        marker = tuple(channel > 160 for channel in frame[marker_start:marker_start + 3])
        tracks = []
        for track_y, mirrored in [(80, False), (114, True)]:
            # Use the row with the largest dark run, away from the rounded track edge.
            samples = []
            for y in range(track_y - 3, track_y + 4):
                dark = [x for x in range(20, 220) if max(frame[(y * WIDTH + x) * 3:][:3]) < 65]
                if mirrored:
                    dark = [239 - x for x in dark]
                samples.append((len(dark), min(dark, default=-1)))
            tracks.append(max(samples))
        yield (float(timestamp["best_effort_timestamp_time"]), MARKERS.get(marker), tracks)


def verify(sequences, lane):
    def near(sample, width):
        return abs(sample[2][lane][0] - width) <= 4

    def anchored(sample):
        return abs(sample[2][lane][1] - 20) <= 4

    increase = next(samples for phase, samples in sequences if phase == "increase")
    assert all(anchored(sample) for sample in increase), "Moving Progress lost its starting edge"
    full = next(index for index, sample in enumerate(increase) if near(sample, 150))
    rise_ms = round((increase[full][0] - increase[0][0]) * 1000)
    assert any(60 <= sample[2][lane][0] <= 140 for sample in increase[:full]), "No visible intermediate width"
    assert 75 <= rise_ms <= 205, f"Progress settled outside the expected window: {rise_ms} ms"
    assert near(increase[-1], 150), "Progress did not hold its final width"

    candidates = []
    for (phase, rising), (next_phase, falling) in itertools.pairwise(sequences):
        if phase != "interruptible" or next_phase != "reverse":
            continue
        before = rising[-1][2][lane][0]
        if not 65 <= before <= 135 or falling[0][0] - rising[-1][0] > 0.05:
            continue
        widths = [sample[2][lane][0] for sample in falling]
        if abs(before - widths[0]) <= 30 and near(falling[-1], 50) and all(map(anchored, falling)):
            if any(54 < width < widths[0] - 4 for width in widths[1:]) and all(
                second <= first + 3 for first, second in itertools.pairwise(widths[1:])
            ):
                candidates.append({"lastWidthBeforeReversal": before, "firstWidthAfterReversal": widths[0]})
    assert candidates, "No recorded reversal returned from an intermediate visible width"
    return {"riseMs": rise_ms, "reversals": candidates}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("video", type=Path)
    args = parser.parse_args()
    sequences = [(phase, list(frames)) for phase, frames in itertools.groupby(sample_frames(args.video), lambda frame: frame[1])]
    results = {direction: verify(sequences, lane) for lane, direction in enumerate(("ltr", "rtl"))}
    print(json.dumps(results, indent=2))


if __name__ == "__main__":
    main()
