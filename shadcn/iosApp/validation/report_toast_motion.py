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


def is_magenta(red, green, blue):
    return min(red, blue) - green > 110


def card_runs(column):
    runs = []
    start = 0
    for matches, pixels in groupby(rgb(column), key=lambda pixel: is_magenta(*pixel)):
        end = start + sum(1 for _ in pixels)
        if matches and end - start >= 12:
            runs.append([start, end])
        start = end
    return runs


def measure_cyan_tag(pixels, width, top):
    stride = width * 3
    rows = []
    area = 0
    for offset in range(0, len(pixels), stride):
        count = sum(red < 90 and min(green, blue) > 145
                    for red, green, blue in rgb(pixels[offset:offset + stride]))
        if count >= 3:
            rows.append(top + offset // stride)
            area += count
    return ([rows[0], rows[-1] + 1], area) if len(rows) >= 4 else (None, 0)


def cyan_core(pixels, width, top):
    # The cyan square is 18 px wide. Its opaque 8×8 core survives edge
    # antialiasing and filters out thin or partially occluded shapes.
    stride = width * 3
    left = width // 2 - 4
    rows = []
    for offset in range(0, len(pixels), stride):
        start = offset + left * 3
        rows.append(min(min(green - red, blue - red)
                        for red, green, blue in rgb(pixels[start:start + 24])))
    cores = [min(rows[index:index + 8]) for index in range(len(rows) - 7)]
    best = max(range(len(cores)), key=cores.__getitem__)
    return [top + best + 4, cores[best]]


def measured_frames(video, track_tag=False, measure_fade=False):
    times = read_times(video)
    markers = samples(video, "1:1:24:216", len(times), 3)
    columns = samples(video, f"1:{HEIGHT}:{WIDTH // 2}:0", len(times), 3 * HEIGHT)
    frames = [
        {"time": time, "marker": color(marker),
         "card": span(column, is_magenta)}
        for time, marker, column in zip(times, markers, columns)
    ]
    viewport = next((bounds for frame, column in zip(frames, columns) if frame["marker"] == "idle"
                     and (bounds := viewport_bounds(column)) is not None), None)
    if track_tag and viewport:
        # The leading icon starts 32pt inside the centered 350pt fixture.
        left, width = (WIDTH - 350 * 3) // 2 + 32 * 3 - 4, 56
        top, bottom = viewport[0] - 4, viewport[1] + 4
        tags = samples(video, f"{width}:{bottom - top}:{left}:{top}", len(times), 3 * width * (bottom - top))
        for frame, column, tag in zip(frames, columns, tags):
            bounds, area = measure_cyan_tag(tag, width, top)
            frame.update(cards=card_runs(column), middleTag=bounds, middleTagArea=area)
            if measure_fade:
                frame["cyanCore"] = cyan_core(tag, width, top)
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


def diagnose_middle_exit(frames, viewport):
    evidence = {"status": "inconclusive"}
    close = next((index for index, frame in enumerate(frames) if frame["marker"] == "close"), 0)
    if not viewport or not close:
        return evidence | {"reason": "No verified viewport or dismissal marker"}
    before, after = frames[close - 1], frames[-1]
    tagged = [index for index in range(close, len(frames)) if frames[index]["middleTag"]]
    if not tagged:
        return evidence | {"reason": "Middle tag could not be tracked after dismissal"}
    last = tagged[-1]
    absent = last + 1 if last + 1 < len(frames) else None
    evidence.update(lastVisibleFrame=last, firstAbsentFrame=absent)
    edge = viewport[1]
    inset = edge - 16 * 3
    if (len(before["cards"]) != 3 or not before["middleTag"] or len(after["cards"]) != 2
            or after["marker"] != "close" or any(end > inset + 4 for _, end in after["cards"])):
        return evidence | {"reason": "Could not verify the initial stack and both surviving cards"}
    middle_top, middle_bottom = before["cards"][1]
    if not middle_top <= before["middleTag"][0] <= before["middleTag"][1] <= middle_bottom:
        return evidence | {"reason": "The cyan tag did not identify the settled middle card"}
    nearby = frames[last - 2:last + 2]
    if (last < close + 2 or len(nearby) != 4 or after["time"] - frames[last]["time"] < 200
            or any(second["time"] - first["time"] > 80 for first, second in zip(nearby, nearby[1:]))):
        return evidence | {"reason": "Insufficient recording density around the last visible middle tag"}
    bounds = [frame["middleTag"] for frame in nearby[:3]]
    elapsed = frames[last]["time"] - frames[close]["time"]
    evidence.update(lastVisibleTag=bounds[-1], lastVisibleMilliseconds=elapsed)
    if not (360 <= elapsed <= 650
            and all(bound and inset + 6 <= bound[0] <= bound[1] <= edge - 6 for bound in bounds)
            and max(bound[0] for bound in bounds) - min(bound[0] for bound in bounds) <= 6):
        return evidence | {"reason": "The recording does not distinguish clipping or occlusion from removal"}
    settled_area = before.get("middleTagArea", 0)
    visible_areas = [frame.get("middleTagArea", 0) for frame in nearby[:3]]
    evidence.update(settledTagArea=settled_area, finalTagAreas=visible_areas)
    if not settled_area or any(area < 0.9 * settled_area for area in visible_areas):
        return evidence | {"reason": "The middle tag may already have been partially occluded"}

    # Both full-width stack survivors must stay above the last measured tag
    # throughout the disappearance, including the first frame without it.
    tag_top = min(bound[0] for bound in bounds)
    survivors = after["cards"]
    for frame in nearby:
        above_tag = [run for run in frame["cards"] if run[1] <= tag_top - 4]
        if len(above_tag) != len(survivors) or any(
            abs(endpoint - settled) > 4
            for run, expected in zip(above_tag, survivors)
            for endpoint, settled in zip(run, expected)
        ):
            return evidence | {"reason": "A surviving card may have moved across the middle tag"}
    return evidence | {"status": "visible-tag-disappeared-inside-viewport"}


def save_middle_frames(video, directory, diagnosis):
    for key, name in (("lastVisibleFrame", "last-visible"), ("firstAbsentFrame", "first-absent")):
        index = diagnosis.get(key)
        if index is not None:
            subprocess.run([
                "ffmpeg", "-nostdin", "-v", "error", "-i", video, "-vf", f"select=eq(n\\,{index})",
                "-frames:v", "1", "-y", directory / f"middle-{name}.png",
            ], check=True, timeout=30)


def fade_samples(frames, viewport, close, toward_top=False):
    settled_y, settled_chroma = frames[close - 1]["cyanCore"]
    empty_chroma = frames[-1]["cyanCore"][1]
    assert settled_chroma >= 180 and empty_chroma <= 30, "Invalid cyan marker calibration"
    direction = -1 if toward_top else 1
    samples = []
    for index in range(close, len(frames)):
        frame = frames[index]
        elapsed = frame["time"] - frames[close]["time"]
        if elapsed > 440:
            break
        y, chroma = frame["cyanCore"]
        relative_chroma = (chroma - empty_chroma) / (settled_chroma - empty_chroma)
        if (direction * (y - settled_y) >= 6 and viewport[0] + 8 <= y <= viewport[1] - 8
                and 0.25 <= relative_chroma <= 0.85):
            samples.append({"frame": index, "milliseconds": elapsed, "y": y, "relativeChroma": relative_chroma})
    for first in samples:
        for second in samples:
            if (8 <= second["milliseconds"] - first["milliseconds"] <= 140
                    and direction * (second["y"] - first["y"]) >= 3
                    and second["relativeChroma"] <= first["relativeChroma"] - 0.06):
                return [first, second]
    return []


def verify_discrete_stack(frames, opened, close):
    settled = frames[close - 1]
    compacted = frames[-1]
    assert settled["cyanCore"][1] >= 180, "The visible cyan witness is missing"

    def same_cards(actual, expected):
        return len(actual) == len(expected) and all(
            abs(a - b) <= 4 for span, reference in zip(actual, expected) for a, b in zip(span, reference)
        )

    states = []
    for index, frame in enumerate(frames):
        y, chroma = frame["cyanCore"]
        if not frame["cards"] and chroma <= 30:
            state = "empty"
        elif (same_cards(frame["cards"], settled["cards"]) and abs(y - settled["cyanCore"][0]) <= 5
                and chroma >= settled["cyanCore"][1] - 20):
            state = "settled"
        elif same_cards(frame["cards"], compacted["cards"]) and chroma <= 30:
            state = "compacted"
        else:
            raise AssertionError(f"Reduced Motion still has an intermediate stack frame at {index}: {frame}")
        if not states or states[-1][0] != state:
            states.append((state, index))
    assert [state for state, _ in states] == ["empty", "settled", "compacted"], states

    for (_, index), marker in zip(states[1:], (opened, close)):
        elapsed = frames[index]["time"] - frames[index - 1]["time"]
        assert 0 < elapsed <= 90 and abs(frames[index]["time"] - frames[marker]["time"]) <= 90, (
            f"Insufficient video evidence around marker {marker} for stack change {index} ({elapsed} ms)"
        )
    return dict(states[1:])


def validate_exit_fade(frames, viewport, native_ms, middle, toward_top=False, reduced=False):
    assert viewport, "Could not find the Toast viewport"
    close = next(index for index, frame in enumerate(frames) if frame["marker"] == "close")
    opened = next(index for index, frame in enumerate(frames) if frame["marker"] == "open")
    before, after = frames[close - 1], frames[-1]
    assert 0 < opened < close and native_ms is not None and 800 <= native_ms <= 1200, "Invalid native marker interval"
    assert frames[close - 2]["cards"] == before["cards"], "The open stack did not settle"
    assert not frames[opened - 1]["cards"], "The stack was not initially empty"
    assert after["marker"] == "close" and after["time"] - frames[close]["time"] >= 600
    assert len(before["cards"]) == (3 if middle else 1) and before["middleTag"]
    target_top, target_bottom = before["cards"][1 if middle else 0]
    assert target_top <= before["middleTag"][0] <= before["middleTag"][1] <= target_bottom
    assert after["cyanCore"][1] <= 30 and not after["middleTag"], "The target is still visible"
    if not middle:
        assert not after["cards"], "The single Toast did not fully disappear"
        samples = fade_samples(frames, viewport, close, toward_top)
        assert len(samples) == 2, "No two distinct, partially faded frames while moving toward the edge"
        return {"fadeSamples": samples}

    # The middle tag can pass behind the Toast at the aligned edge, so its
    # disappearance alone cannot distinguish fading from occlusion.
    assert len(after["cards"]) == 2, "Both surviving Toasts must remain visible"
    upper, target, lower = before["cards"]
    offset = lower[0] - target[0]
    if toward_top:
        anchored, moved = after["cards"]
        anchor, traveler, offset = upper, lower, -offset
    else:
        moved, anchored = after["cards"]
        anchor, traveler = lower, upper
    assert all(abs(end - start) <= 4 for end, start in zip(anchored, anchor)), "The aligned edge Toast moved"
    assert all(abs(end - start - offset) <= 4 for end, start in zip(moved, traveler)), "The other Toast did not compact"
    result = {"initialCards": before["cards"], "compactedCards": after["cards"]}
    if reduced:
        result["discreteStateFrames"] = verify_discrete_stack(frames, opened, close)
    return result


def main():
    directory, scenario = Path(sys.argv[1]), sys.argv[2]
    video = directory / "recording.mov"
    toward_top = scenario in ("stack-top-single", "stack-top-middle")
    reduced = scenario == "stack-reduced-middle"
    exit_fade = toward_top or reduced or scenario in ("stack-fade-single", "stack-fade-middle")
    frames, viewport = measured_frames(video, track_tag=exit_fade or scenario == "stack-middle", measure_fade=exit_fade)
    timing = directory / "native-marker-ms.txt"
    native_ms = float(timing.read_text()) if timing.is_file() else None
    evidence = {"viewport": viewport, "nativeMarkerIntervalMs": native_ms, "frames": frames}
    motion = directory / "motion-setting.json"
    if motion.is_file():
        evidence["motionSetting"] = json.loads(motion.read_text())
    if scenario == "stack-middle":
        evidence["middleExit"] = diagnose_middle_exit(frames, viewport)
    (directory / "frames.json").write_text(json.dumps(evidence, indent=2))
    if exit_fade:
        if toward_top or reduced:
            assert evidence.get("motionSetting") == {"swiftUI": reduced, "uiKit": reduced}, "Unverified system Reduce Motion"
        result = validate_exit_fade(frames, viewport, native_ms, middle=scenario.endswith("-middle"),
                                    toward_top=toward_top, reduced=reduced)
        (directory / "exit-fade.json").write_text(json.dumps(result, indent=2))
        print(f"PASS {scenario}: {result}", flush=True)
        return
    if scenario == "stack-middle":
        diagnosis = evidence["middleExit"]
        save_middle_frames(video, directory, diagnosis)
        print(f"{scenario}: {diagnosis['status']}. {diagnosis.get('reason', '')}".strip(), flush=True)
        return
    if native_ms is not None:
        print(f"{scenario}: native marker interval was {native_ms:.1f} ms", flush=True)
    opening, closing = validate(frames, viewport, scenario)
    print(f"PASS {scenario}: clipping and direction; peak visible displacements "
          f"{max(opening, default=0) / 3:.1f} pt opening, {max(closing, default=0) / 3:.1f} pt closing")


if __name__ == "__main__":
    main()
