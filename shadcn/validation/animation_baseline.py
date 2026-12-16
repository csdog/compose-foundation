"""Compare animation keyframes and render a synchronized review GIF."""

import argparse
from bisect import bisect_left, bisect_right
from collections import Counter
from itertools import zip_longest
import json
from pathlib import Path
from statistics import median
import subprocess
from tempfile import TemporaryDirectory

from PIL import Image, ImageChops, ImageDraw

from report import differences


PLAN = json.loads(Path(__file__).with_name("animation-plan.json").read_text())


def baseline_case_path(platform, case_id):
    return Path(platform) / PLAN["cases"][case_id]["component"] / case_id


def sampling_timeline(platform, case_id, *, from_video=False):
    case = PLAN["cases"][case_id]
    if from_video or PLAN["platforms"][platform] == "recording":
        case = {**case, **case["recording"]}
    times = list(range(0, case["endMs"] + 1, case["stepMs"]))
    names = ["before", *(f"{time:03}" for time in times)]
    return case, times, names


class InvalidDisplayTimestamps(ValueError):
    pass


def presentation_times(video):
    probe = subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0", "-show_frames",
        "-show_entries", "frame=pts_time", "-of", "json", str(video),
    ])
    frames = json.loads(probe).get("frames", [])
    if len(frames) < 2 or any("pts_time" not in frame for frame in frames):
        raise InvalidDisplayTimestamps("Recording must contain display frame timestamps")
    try:
        times = [round(float(frame["pts_time"]) * 1_000_000) for frame in frames]
    except (TypeError, ValueError, OverflowError) as error:
        raise InvalidDisplayTimestamps("Recording contains an invalid display timestamp") from error
    if any(first > second for first, second in zip(times, times[1:])):
        raise InvalidDisplayTimestamps("Recording display timestamps are out of order")
    return times


def longest_display_gap(times, start_us, end_us):
    first = max(0, bisect_left(times, start_us) - 1)
    last = bisect_left(times, end_us)
    display_frames = times[first:last + 1]
    return max((after - before for before, after in zip(display_frames, display_frames[1:])), default=0) / 1000


def find_trigger(video, times, marker):
    x, y = marker
    probe = subprocess.run(
        [
            "ffmpeg", "-nostdin", "-v", "error", "-i", str(video), "-map", "0:v:0",
            "-vf", f"format=rgb24,crop=1:1:{x}:{y},settb=1/600,setpts=N",
            "-enc_time_base", "1:600", "-fps_mode", "passthrough",
            "-f", "rawvideo", "-pix_fmt", "rgb24", "pipe:1",
        ],
        capture_output=True,
        check=True,
    ).stdout
    armed = False
    pixels = list(zip(probe[::3], probe[1::3], probe[2::3]))
    if len(pixels) != len(times):
        raise ValueError("Decoded trigger markers and display timestamps have different frame counts")
    for index, (red, green, blue) in enumerate(pixels):
        if red > 180 and max(green, blue) < 80:
            armed = True
        if armed and green > 180 and max(red, blue) < 80:
            return times[index]
    colors = Counter(pixels).most_common(6)
    raise ValueError(f"No red-to-green trigger at ({x}, {y}). Observed RGB colors: {colors}")


def extract_frames(video, times, trigger_us, offsets, names, output, crop_top=0):
    before = bisect_left(times, trigger_us) - 1
    if before < 0 or crop_top < 0:
        raise ValueError("Recording needs a pre-trigger frame and a nonnegative crop")
    required = [trigger_us + offset * 1000 for offset in offsets]
    if required[-1] > times[-1]:
        raise ValueError("Recording ends before the last required sample")
    # Each sample uses the frame actually on display at that time. Preserve
    # repeats rather than re-timestamping variable-rate simulator frames.
    indices = [before, *(bisect_right(times, time) - 1 for time in required)]
    unique = sorted(set(indices))
    select = "+".join(f"eq(n,{index})" for index in unique)
    filters = f"select='{select}',crop=iw:ih-{crop_top}:0:{crop_top},settb=1/600,setpts=N"
    with TemporaryDirectory() as scratch:
        scratch = Path(scratch)
        subprocess.run(
            [
                "ffmpeg", "-nostdin", "-v", "error",
                "-i", str(video), "-map", "0:v:0", "-vf", filters,
                "-enc_time_base", "1:600", "-fps_mode", "passthrough",
                "-frames:v", str(len(unique)), "-start_number", "0", str(scratch / "%03d.png"),
            ],
            check=True,
        )
        sources = sorted(scratch.glob("*.png"))
        if len(sources) != len(unique):
            raise ValueError(f"Recording has {len(sources)} of {len(unique)} required display frames")
        sources_by_index = dict(zip(unique, sources))
        output.mkdir(parents=True, exist_ok=True)
        for index, name in zip(indices, names):
            (output / f"{name}.png").write_bytes(sources_by_index[index].read_bytes())
    print(f"Display trigger at {(trigger_us - times[0]) / 1000:.3f} ms; "
          f"previous display frame {(trigger_us - times[before]) / 1000:.3f} ms earlier")


def load_frames(directory, names, crop_top=0):
    missing = [name for name in names if not (directory / f"{name}.png").is_file()]
    if missing:
        raise ValueError(f"{directory} is missing PNG frames: {', '.join(missing)}")
    frames = []
    for name in names:
        with Image.open(directory / f"{name}.png") as image:
            frame = image.convert("RGBA")
            if crop_top:
                frame = frame.crop((0, crop_top, frame.width, frame.height))
            frames.append(frame)
    return frames


def changed_pixels(expected, actual, threshold=0):
    if expected.size != actual.size:
        return max(expected.width * expected.height, actual.width * actual.height)
    channels = ImageChops.difference(expected, actual).split()
    mask = channels[0]
    for channel in channels[1:]:
        mask = ImageChops.lighter(mask, channel)
    return expected.width * expected.height - sum(mask.histogram()[: threshold + 1])


def settled_at(frames, times, threshold, budget):
    # Find the first sample after the last change, including changes near the end.
    for time, frame in reversed(list(zip(times[1:], frames[1:-1]))):
        if changed_pixels(frame, frames[-1], threshold) > budget:
            return time
    return 0


def has_intermediate_frame(frames, threshold, budget):
    return any(
        changed_pixels(frames[0], frame, threshold) > budget
        and changed_pixels(frames[-1], frame, threshold) > budget
        for frame in frames[1:-1]
    )


def sheet_panel_top(frame):
    # The SwiftUI fixture presents a vertically moving light panel. Sample the
    # center below the cropped system bar to avoid rounded corners and shadows.
    center = frame.width // 2
    band = frame.crop((center - 1, 0, center + 2, frame.height)).convert("L").tobytes()
    backdrop = median(band[:3])
    return next((row // 3 for row in range(3, len(band), 3)
                 if median(band[row:row + 3]) >= backdrop + 4), None)


def sheet_panel_text(frame):
    # The system Sheet's body text stays visible when the panel fills the crop.
    # Use its central ink as a landmark, away from the rounded corners and footer.
    top = frame.height // 3
    text = frame.crop((frame.width // 4, top, frame.width * 3 // 4, frame.height * 2 // 3))
    # The 50% linear-light midpoint encodes as 188 in sRGB. Include antialiased
    # pixels darker than that midpoint so the landmark survives subpixel motion.
    dark = text.convert("L").point(lambda value: 255 if value < 188 else 0).tobytes()
    minimum_ink = text.width // 40
    if not dark:
        return None
    rows = [offset for offset in range(0, len(dark), text.width)
            if dark[offset:offset + text.width].count(255) > minimum_ink]
    if not rows or rows[0] == 0 or rows[-1] + text.width == len(dark):
        return None
    return top + rows[0] // text.width, dark[rows[0]:rows[-1] + text.width]


def matching_sheet_text(reference, candidate, width):
    if candidate is None:
        return None
    position, ink = candidate
    # The first ink row can differ by one pixel due to antialiasing or encoding.
    blank_row = bytes(width)
    for correction in (0, 1, -1):
        expected = blank_row + reference if correction > 0 else reference
        observed = blank_row + ink if correction < 0 else ink
        overlap = expected_ink = observed_ink = 0
        for a, b in zip_longest(expected, observed, fillvalue=0):
            overlap += bool(a and b)
            expected_ink += bool(a)
            observed_ink += bool(b)
        # Antialiasing can remove and add different edge pixels between refreshes.
        # Require 90% coverage in both masks before comparing the registered frames.
        if overlap * 10 >= max(expected_ink, observed_ink) * 9:
            return position + correction
    return None


def shifted_sheet_pixels(reference, candidate, shift, threshold):
    if shift == 0:
        return changed_pixels(reference, candidate, threshold)
    width, height = reference.size
    first = max(0, -shift)
    last = min(height, height - shift)
    delta = changed_pixels(reference.crop((0, first, width, last)),
                           candidate.crop((0, first + shift, width, last + shift)), threshold)
    # Keep both unpaired border strips in the pixel budget as well.
    for strip in ((0, 0, width, abs(shift)), (0, height - abs(shift), width, height)):
        delta += changed_pixels(reference.crop(strip), candidate.crop(strip), threshold)
    return delta


def aligned_clipped_sheet_pixels(reference, neighbors, threshold):
    text = sheet_panel_text(reference)
    if text is None:
        return reference.width * reference.height
    anchor, ink = text
    text_width = reference.width * 3 // 4 - reference.width // 4
    # The samples that bracket a clipped reference can straddle the crop edge.
    # The text landmark remains visible on both sides of that transition.
    positions = [
        matching_sheet_text(ink, sheet_panel_text(frame), text_width)
        if frame.size == reference.size else None
        for frame in neighbors
    ]
    clipped = [sheet_panel_top(frame) is None for frame in neighbors]
    scores = []
    for index, (before, after) in enumerate(zip(positions, positions[1:])):
        if before is None or after is None or before == after or not after <= anchor <= before:
            continue
        if not clipped[index + 1]:
            continue
        if not clipped[index]:
            # Confirm the clipped pose on the next sample inside the timing window.
            # A single frame at the window boundary cannot confirm this transition.
            following = index + 2
            if (following >= len(neighbors) or not clipped[following]
                    or positions[following] is None or positions[following] > after):
                continue
        for frame, position in zip(neighbors[index:index + 2], (before, after)):
            scores.append(shifted_sheet_pixels(reference, frame, position - anchor, threshold))
    return min(scores, default=reference.width * reference.height)


def aligned_sheet_pixels(reference, neighbors, threshold):
    edge = sheet_panel_top(reference)
    if edge is None:
        return aligned_clipped_sheet_pixels(reference, neighbors, threshold)
    positions = [(frame, sheet_panel_top(frame)) for frame in neighbors if frame.size == reference.size]
    scores = []
    for (upper, upper_edge), (lower, lower_edge) in zip(positions, positions[1:]):
        if upper_edge is None or lower_edge is None or not lower_edge <= edge <= upper_edge:
            continue
        # Check the pose's timing by requiring the candidate panel to cross the
        # same edge between two samples inside the existing time tolerance.
        for frame, position in [(upper, upper_edge), (lower, lower_edge)]:
            backdrop = (0, 0, frame.width, min(edge, position))
            height = frame.height - max(edge, position)
            scores.append(
                changed_pixels(reference.crop(backdrop), frame.crop(backdrop), threshold)
                + changed_pixels(
                    reference.crop((0, edge, frame.width, edge + height)),
                    frame.crop((0, position, frame.width, position + height)),
                    threshold,
                )
            )
    return min(scores, default=reference.width * reference.height)


def render_gif(expected, actual, scores, times, output):
    width = max(image.width for image in expected + actual)
    height = max(image.height for image in expected + actual)
    greatest = max(range(len(scores)), key=scores.__getitem__)
    review = []
    for index, (baseline, candidate) in enumerate(zip(expected, actual)):
        canvas = Image.new("RGB", (2 * width + 8, height + 42), "#20252b")
        draw = ImageDraw.Draw(canvas)
        draw.text((8, 5), "Baseline", fill="white")
        draw.text((width + 16, 5), "Candidate", fill="white")
        time = "Before click" if index == 0 else f"{times[index - 1]} ms"
        peak = " (largest difference)" if index == greatest and scores[index] else ""
        draw.text((8, 22), f"{time} | {scores[index]} changed pixels{peak}", fill="white")
        canvas.paste(baseline, (0, 42), baseline)
        canvas.paste(candidate, (width + 8, 42), candidate)
        review.append(canvas)

    # GIF delays are in centiseconds. Round cumulative time to keep both sides in sync.
    durations = [350] + [
        10 * (round(end / 10) - round(start / 10)) for start, end in zip(times, times[1:])
    ] + [650]
    review[0].save(output, save_all=True, append_images=review[1:], duration=durations, loop=0)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("platform", choices=PLAN["platforms"])
    parser.add_argument("case", choices=PLAN["cases"])
    parser.add_argument("--baselines", type=Path, help="Root of platform baseline directories")
    parser.add_argument("--output", type=Path, required=True, help="Root of platform capture directories")
    parser.add_argument("--video", type=Path, help="Import a live recording for visual review")
    parser.add_argument("--trigger-ms", type=int, help="Timestamp of the trigger in the recording")
    parser.add_argument("--trigger-marker", type=int, nargs=2, metavar=("X", "Y"))
    parser.add_argument("--crop-top", type=int, default=0, help="Pixels to crop from the recorded status area")
    parser.add_argument("--capture-only", action="store_true", help="Import frames without comparing")
    parser.add_argument("--strict", action="store_true", help="Apply the platform comparison limits")
    parser.add_argument("--gif", action="store_true", help="Also write the review GIF on a match")
    args = parser.parse_args()
    if not args.capture_only and args.baselines is None:
        parser.error("Comparison requires --baselines")
    case, times, names = sampling_timeline(args.platform, args.case, from_video=args.video is not None)
    recorded = args.video is not None or PLAN["platforms"][args.platform] == "recording"
    step = case["stepMs"]
    keyframes = {"before", *(f"{time:03}" for time in case["keyframes"])}
    lane = Path(args.platform) / args.case
    output = args.output / lane
    actual_dir = output / "actual"
    gap_limit = None
    if args.video:
        if (args.trigger_ms is None) == (args.trigger_marker is None):
            parser.error("--video requires either --trigger-ms or --trigger-marker")
        if args.strict:
            parser.error("Live recordings are for visual review. Use test-clock PNGs with --strict.")
        if args.trigger_marker is not None:
            gap_limit = case.get("maxDisplayGapMsByPlatform", {}).get(args.platform)
        try:
            display_times = presentation_times(args.video)
        except InvalidDisplayTimestamps as error:
            if args.capture_only and gap_limit is not None:
                print(error)
                return 75
            raise
        if args.trigger_marker is None:
            trigger_us = display_times[0] + args.trigger_ms * 1000
        else:
            trigger_us = find_trigger(args.video, display_times, args.trigger_marker)
            if args.capture_only and gap_limit is not None:
                largest_gap = longest_display_gap(display_times, trigger_us, trigger_us + 1)
                if largest_gap > gap_limit:
                    print(f"Recording has a {largest_gap:.3f} ms display gap next to the trigger "
                          f"(limit {gap_limit} ms)")
                    return 75  # Retry this incomplete simulator capture, not a comparison failure.
        extract_frames(args.video, display_times, trigger_us, times, names, actual_dir, args.crop_top)
    elif args.trigger_ms is not None or args.trigger_marker or args.crop_top or args.capture_only:
        parser.error("Recording options require --video")
    if args.capture_only:
        captured = load_frames(actual_dir, names)
        threshold = case.get("channelTolerance", 0)
        budget = int(captured[-1].width * captured[-1].height * case.get("changedPixelFraction", 0))
        actual_end = settled_at(captured, times, threshold, budget)
        if gap_limit is not None:
            largest_gap = longest_display_gap(display_times, trigger_us, trigger_us + actual_end * 1000)
            if largest_gap > gap_limit:
                print(f"Recording has a {largest_gap:.3f} ms display gap during the opening "
                      f"(limit {gap_limit} ms)")
                return 75
            print(f"Largest display gap through the {actual_end} ms opening: {largest_gap:.3f} ms")
        if (changed_pixels(captured[0], captured[-1], threshold) <= budget
                or not has_intermediate_frame(captured, threshold, budget)
                or actual_end == times[-1]):
            message = "Recording must capture opening in progress and a settled frame"
            if gap_limit is not None:
                print(message)
                return 75
            raise ValueError(message)
        print(f"Imported {len(names)} frames into {actual_dir}")
        return 0

    baseline = args.baselines / baseline_case_path(args.platform, args.case)
    legacy_baseline = args.baselines / lane
    if not baseline.exists() and legacy_baseline.is_dir():
        baseline = legacy_baseline
    crop_top = case.get("cropTopByPlatform", {}).get(args.platform, 0)
    expected = load_frames(baseline, names, crop_top)
    actual = load_frames(actual_dir, names, crop_top)
    threshold = case.get("channelTolerance", 0)
    budget = int(expected[-1].width * expected[-1].height * case.get("changedPixelFraction", 0))
    timing_tolerance = case.get("timingToleranceMs", 0)
    scores = [changed_pixels(first, second, threshold) for first, second in zip(expected, actual)]
    expected_end = settled_at(expected, times, threshold, budget)
    actual_end = settled_at(actual, times, threshold, budget)
    failures = []

    for index, (name, score) in enumerate(zip(names, scores)):
        # A simulator recording may sample a neighboring display refresh.
        start = max(1, index - timing_tolerance // step)
        end = min(len(names) - 1, index + timing_tolerance // step + 1)
        if recorded and 1 < index < len(names) - 1 and name in keyframes and score > budget:
            neighbors = actual[start:end]
            score = min(changed_pixels(expected[index], frame, threshold) for frame in neighbors)
            if score > budget and args.platform == "swiftui-ios" and args.case == "sheet-open":
                registered_score = aligned_sheet_pixels(expected[index], neighbors, threshold)
                if registered_score <= budget:
                    print(f"{name}: panel crossed the reference position in the time window "
                          f"and matched the registered pixels ({registered_score} changed)")
                    score = registered_score
        if name in keyframes and score > budget:
            delta = differences(
                baseline / f"{name}.png",
                actual_dir / f"{name}.png",
                output / f"{name}-diff.png",
            )
            if delta:
                failures.append(f"{name}: {delta}")
    if abs(expected_end - actual_end) > timing_tolerance:
        failures.append(f"Settled at {actual_end} ms, baseline {expected_end} ms")
    if actual_end in (0, times[-1]) or changed_pixels(actual[0], actual[-1], threshold) <= budget:
        failures.append("Capture must show an opening animation followed by a settled frame")

    if failures or args.gif:
        render_gif(expected, actual, scores, times, output / "comparison.gif")
    if failures:
        print("\n".join(failures))
        return int(args.strict)

    print(f"Matched {len(keyframes)} animation keyframes and settled at {actual_end} ms")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        raise SystemExit(str(error)) from error
