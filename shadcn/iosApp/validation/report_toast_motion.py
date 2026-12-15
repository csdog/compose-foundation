"""Read the Toast's real position inside its notification area from an iPhone recording."""

import json
from itertools import groupby
from pathlib import Path
import subprocess
import sys


WIDTH, HEIGHT = 1206, 2622


def read_times(video):
    data = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0",
        "-show_entries", "stream=width,height:frame=pts_time", "-of", "json", video,
    ], timeout=60))
    stream = data["streams"][0]
    if (stream["width"], stream["height"]) != (WIDTH, HEIGHT):
        raise ValueError("Expected an iPhone 17 Pro video at native resolution")
    return [float(frame["pts_time"]) * 1000 for frame in data["frames"]]


def samples(video, crop, count, stride):
    raw = subprocess.check_output([
        "ffmpeg", "-nostdin", "-v", "error", "-i", video, "-vf",
        f"format=rgb24,crop={crop},settb=1/600,setpts=N",
        "-fps_mode", "passthrough", "-enc_time_base", "1:600", "-f", "rawvideo", "-pix_fmt", "rgb24", "pipe:1",
    ], timeout=60)
    if len(raw) != count * stride:
        raise ValueError("Decoded pixels and recording timestamps differ")
    return [raw[index:index + stride] for index in range(0, len(raw), stride)]


def color(pixels):
    dominant = max(range(3), key=pixels.__getitem__)
    if pixels[dominant] <= 160 or max(value for index, value in enumerate(pixels) if index != dominant) >= 85:
        return None
    return ("idle", "open", "close")[dominant]


def rgb(pixel_row):
    return zip(pixel_row[::3], pixel_row[1::3], pixel_row[2::3])


def span(pixel_row, predicate):
    indices = [index for index, pixel in enumerate(rgb(pixel_row)) if predicate(*pixel)]
    return [indices[0], indices[-1] + 1] if len(indices) >= 6 else None


def viewport_bounds(column):
    def is_viewport(pixel):
        red, green, blue = pixel
        return 70 < green < 110 and abs(red - blue) < 12

    start = 0
    for matches, pixels in groupby(rgb(column), key=is_viewport):
        end = start + sum(1 for _ in pixels)
        if matches and start <= HEIGHT // 2 < end and 740 <= end - start <= 760:
            return [start, end]
        start = end
    return None


def measured_frames(video):
    times = read_times(video)
    markers = samples(video, "1:1:24:216", len(times), 3)
    columns = samples(video, f"1:{HEIGHT}:{WIDTH // 2}:0", len(times), 3 * HEIGHT)
    frames = [
        {"time": time, "marker": color(marker),
         "card": span(column, lambda red, green, blue: min(red, blue) - green > 110)}
        for time, marker, column in zip(times, markers, columns)
    ]
    viewport = next((bounds for frame, column in zip(frames, columns) if frame["marker"] == "idle"
                     and (bounds := viewport_bounds(column)) is not None), None)
    return frames, viewport


def validate(frames, viewport, scenario):
    assert viewport and 740 <= viewport[1] - viewport[0] <= 760, viewport
    open_index = next(index for index, frame in enumerate(frames) if frame["marker"] == "open")
    close_index = next(index for index, frame in enumerate(frames) if frame["marker"] == "close")
    visible_ms = frames[close_index]["time"] - frames[open_index]["time"]
    assert 800 <= visible_ms <= 1200, f"{scenario}: recorded marker interval was {visible_ms:.1f} ms"
    assert frames[open_index - 1]["marker"] == "idle" and frames[open_index - 1]["card"] is None
    assert frames[-1]["marker"] == "close" and frames[-1]["card"] is None
    stable = frames[close_index - 1]["card"]
    assert stable and stable[1] - stable[0] >= 120, stable
    if scenario == "queue-center":
        assert abs(sum(stable) - sum(viewport)) <= 16, "The settled toast must remain centered"
    light = [frame["card"] for frame in frames if frame["card"]]
    assert all(span[0] >= viewport[0] - 4 and span[1] <= viewport[1] + 4 for span in light), light

    def offsets(first, stop):
        window = frames[first:stop]
        if scenario == "queue-top":
            return [stable[1] - frame["card"][1] for frame in window if frame["card"]]
        return [frame["card"][0] - stable[0] for frame in window if frame["card"]]

    opening = offsets(open_index, close_index)
    closing = offsets(close_index, len(frames))
    if scenario in ("queue-center", "reduced"):
        assert all(abs(offset) <= 6 for offset in opening + closing), (opening, closing)
        for index in (open_index, close_index):
            nearby = frames[index - 1:index + 3]
            assert len(nearby) == 4 and all(
                second["time"] - first["time"] <= 90 for first, second in zip(nearby, nearby[1:])
            ), f"Insufficient recording density to verify the stationary {scenario} transition"
    else:
        for phase, offsets_px in (("opening", opening), ("closing", closing)):
            assert max(offsets_px, default=0) >= 18, f"No visible {phase} displacement in recording: {offsets_px}"
            assert min(offsets_px) >= -6, f"Wrong {phase} direction: {offsets_px}"
    return opening, closing


def main():
    directory, scenario = Path(sys.argv[1]), sys.argv[2]
    frames, viewport = measured_frames(directory / "recording.mov")
    timing = directory / "native-marker-ms.txt"
    native_ms = float(timing.read_text()) if timing.is_file() else None
    evidence = {"viewport": viewport, "nativeMarkerIntervalMs": native_ms, "frames": frames}
    (directory / "frames.json").write_text(json.dumps(evidence, indent=2))
    if native_ms is not None:
        print(f"{scenario}: native marker interval was {native_ms:.1f} ms", flush=True)
    opening, closing = validate(frames, viewport, scenario)
    print(f"PASS {scenario}: clipping and direction; peak visible displacements "
          f"{max(opening, default=0) / 3:.1f} pt opening, {max(closing, default=0) / 3:.1f} pt closing")


if __name__ == "__main__":
    main()
