"""Verify the visible iPhone recording of the standard Vega edge Sheet opening."""

import argparse
import json
import math
import subprocess
from pathlib import Path
from statistics import median

from PIL import Image


WIDTH, HEIGHT, SCALE = 1206, 2622, 3
STRIP_XS, STRIP_WIDTH = (252, 579, 1098), 48
HEADING_X, HEADING_WIDTH = 42, 198
SAMPLE_WINDOW_MS = 240
MAX_FRAME_GAP_MS = 40


class MissingEvidence(ValueError):
    pass


class IncompleteTiming(MissingEvidence):
    pass


def frame_times(video, metadata_path):
    metadata = subprocess.check_output(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_frames", "-show_streams",
         "-show_entries", "frame=pts_time:stream=width,height", "-of", "json", str(video)]
    )
    metadata_path.write_bytes(metadata)
    decoded = json.loads(metadata)
    stream = decoded["streams"][0]
    if (stream["width"], stream["height"]) != (WIDTH, HEIGHT):
        raise MissingEvidence("The probe expects the iPhone 17 Pro at native scale")
    times = [float(frame["pts_time"]) * 1000 for frame in decoded["frames"]]
    if any(first >= second for first, second in zip(times, times[1:])):
        raise IncompleteTiming("Video frame timestamps are not strictly increasing")
    return times


def rgb_samples(video, filters, frame_count, pixel_count=1):
    # Give the pipe monotonic indices without changing the recorded PTS.
    raw = subprocess.check_output(
        ["ffmpeg", "-nostdin", "-v", "error", "-i", str(video), "-vf", f"{filters},settb=1/600,setpts=N",
         "-fps_mode", "passthrough", "-enc_time_base", "1:600", "-f", "rawvideo", "-pix_fmt", "rgb24", "pipe:1"]
    )
    stride = pixel_count * 3
    if len(raw) != frame_count * stride:
        raise MissingEvidence("Recorded timestamps and decoded samples do not align")
    return [raw[index:index + stride] for index in range(0, len(raw), stride)]


def marker_color(rgb, channel):
    return rgb[channel] > 180 and max(rgb[index] for index in range(3) if index != channel) < 80


def panels(rows):
    # Only the fixture uses this saturated yellow. Require a solid vertical run
    # rather than smoothed border/shadow pixels.
    start = None
    for row, (r, g, b) in enumerate(zip(rows[::3], rows[1::3], rows[2::3])):
        if min(r, g) - b >= 100:
            if start is None:
                start = row
        elif start is not None:
            if row - start >= 9:
                yield start, row
            start = None
    if start is not None and HEIGHT - start >= 9:
        yield start, HEIGHT


def panel_color_run(rows):
    return max(panels(rows), key=lambda run: run[1] - run[0], default=None)


def corroborated_boundary(positions):
    # A real panel edge crosses the canvas. Dynamic Island and text can split
    # one color run, so require matching positions across independent strips.
    observed = sorted(position for position in positions if position is not None)
    if len(observed) < 2:
        return None
    boundary = observed[len(observed) // 2]
    return boundary if sum(abs(position - boundary) <= 3 * SCALE for position in observed) >= 2 else None


def panel_from_screenshot(path):
    with Image.open(path) as source:
        if source.size != (WIDTH, HEIGHT):
            raise MissingEvidence("Endpoint screenshot has the wrong resolution")
        image = source.convert("RGB")
        runs = [
            panel_color_run(image.crop((x, 0, x + STRIP_WIDTH, HEIGHT))
                            .resize((1, HEIGHT), Image.Resampling.BOX).tobytes())
            for x in STRIP_XS
        ]
    boundaries = tuple(corroborated_boundary([run[edge] if run else None for run in runs]) for edge in (0, 1))
    return boundaries if None not in boundaries else None


def heading_contrast(pixels, width):
    contrast = []
    for index in range(0, len(pixels), width):
        row = pixels[index:index + width]
        background = median(row)
        contrast.extend(value - background for value in row)
    return contrast


def norm(values):
    return math.sqrt(sum(value * value for value in values))


def heading_template(path, panel):
    with Image.open(path) as source:
        grayscale = source.convert("L")
        start = panel[0]
        region = grayscale.crop((HEADING_X, start + 24, HEADING_X + HEADING_WIDTH, start + 126))
        rows = [y for y in range(region.height)
                if min(region.crop((0, y, region.width, y + 1)).getextrema()) < 115]
        if not rows:
            raise MissingEvidence("The settled screenshot does not contain a readable SwiftUI heading")
        y = (start + 24 + rows[0] - 3) & ~1
        bottom = (start + 24 + rows[-1] + 5) & ~1
        patch = grayscale.crop((HEADING_X, y, HEADING_X + HEADING_WIDTH, bottom))
        width = HEADING_WIDTH // SCALE
        template = heading_contrast(patch.resize((width, patch.height), Image.Resampling.BOX).tobytes(), width)
    if not 12 <= patch.height <= 72 or not norm(template):
        raise MissingEvidence("The settled SwiftUI heading template is ambiguous")
    return y, patch.height, template


def heading_matches(video, select, frame_count, template, panel_height, outward):
    y, height, heading = template
    left = max(0, y - panel_height - 9) if outward < 0 else y - 9
    right = y + 9 if outward < 0 else min(HEIGHT - height, y + panel_height + 9)
    left -= left % 2
    search_height = right - left + height
    search_height += search_height % 2
    width = HEADING_WIDTH // SCALE
    filters = (f"{select},format=gray,crop={HEADING_WIDTH}:{search_height}:{HEADING_X}:{left},"
               f"scale={width}:{search_height}:flags=area")
    frames = rgb_samples(video, filters, frame_count, width * search_height)
    template_norm = norm(heading)
    result = []
    for frame in frames:
        contrast = heading_contrast(frame[::3], width)
        best, matched = 0.0, None
        for offset in range(search_height - height + 1):
            start = offset * width
            patch = contrast[start:start + len(heading)]
            patch_norm = norm(patch)
            if patch_norm < 0.02 * template_norm:
                continue
            score = sum(a * b for a, b in zip(heading, patch)) / (template_norm * patch_norm)
            if score > best:
                best, matched = score, offset
        result.append(None if best < 0.8 else outward * (left + matched - y) / SCALE)
    return result


def measure(directory, side):
    opened = directory / "opened.png"
    if panel_from_screenshot(directory / "before.png") is not None:
        raise MissingEvidence("The initial screenshot already shows the Sheet")
    settled = panel_from_screenshot(opened)
    if settled is None:
        raise MissingEvidence("No settled panel color in the open screenshot")
    panel_height = (settled[1] - settled[0]) / SCALE
    if not 60 <= panel_height < HEIGHT / SCALE / 3 or (settled[0] < HEIGHT / 2) != (side == "top"):
        raise MissingEvidence("The settled screenshot did not show a short panel at the requested edge")

    video = directory / "recording.mov"
    times = frame_times(video, directory / "pts.json")
    markers = rgb_samples(video, "format=rgb24,crop=1:1:24:216", len(times))
    trigger = next((i for i, marker in enumerate(markers) if marker_color(marker, 1)), None)
    if trigger is None or trigger == 0 or not marker_color(markers[trigger - 1], 0):
        raise MissingEvidence("The video does not show an ordered red-to-green trigger")
    end = next((i for i in range(trigger + 1, len(times))
                if times[i] - times[trigger] >= SAMPLE_WINDOW_MS), None)
    if end is None:
        raise MissingEvidence("Recording ended before the opening sampling window")
    gaps = [times[i] - times[i - 1] for i in range(trigger, end + 1)]
    if max(gaps) > MAX_FRAME_GAP_MS:
        raise IncompleteTiming(f"Opening frame cadence was insufficient, with a {max(gaps):.1f} ms gap")

    # Compare the inner panel edge against its final physical position. The heading
    # is tracked independently and must corroborate the edge while they are both visible.
    inner = 1 if side == "top" else 0
    outward = -1 if side == "top" else 1
    select = f"select='between(n,{trigger},{end})'"
    frame_count = end - trigger + 1
    sampled_strips = [
        rgb_samples(video, f"{select},format=rgb24,crop={STRIP_WIDTH}:{HEIGHT}:{x}:0,"
                           f"scale=1:{HEIGHT}:flags=area", frame_count, HEIGHT)
        for x in STRIP_XS
    ]
    heading = heading_matches(video, select, frame_count, heading_template(opened, settled),
                              settled[1] - settled[0], outward)
    frames = []
    for i, (*strips, heading_offset) in enumerate(zip(*sampled_strips, heading), start=trigger):
        runs = [panel_color_run(strip) for strip in strips]
        positions = [run[inner] if run else None for run in runs]
        boundary = corroborated_boundary(positions)
        edge_offset = None if boundary is None else outward * (boundary - settled[inner]) / SCALE
        frames.append({"ms_from_trigger": round(times[i] - times[trigger], 3),
                       "edge_outward_pt": edge_offset, "heading_outward_pt": heading_offset,
                       "strip_inner_y_px": positions})

    result = {"panel_height_pt": panel_height, "largest_gap_ms": round(max(gaps), 3), "frames": frames}
    edges = [frame["edge_outward_pt"] for frame in frames if frame["edge_outward_pt"] is not None]
    paired = [(frame["ms_from_trigger"], frame["edge_outward_pt"], frame["heading_outward_pt"]) for frame in frames
              if frame["edge_outward_pt"] is not None and frame["heading_outward_pt"] is not None
              and abs(frame["edge_outward_pt"] - frame["heading_outward_pt"]) <= 4]
    settled_in_video = any(time >= 180 and max(abs(edge), abs(title)) <= 3 for time, edge, title in paired)
    if len(edges) < 3 or len(paired) < 3 or not settled_in_video:
        return dict(result, status="unobserved", reason="Video did not corroborate the panel and heading at the settled dock")
    if min(edges) < -3 or any(max(edge, title) < -3 for _, edge, title in paired):
        return dict(result, status="failed", reason="The panel edge or heading moved toward the wrong side")
    peak = max(edges)
    if not panel_height * 0.6 <= peak <= panel_height + 8:
        return dict(result, status="failed", reason=f"Visible edge travel {peak:.1f} pt did not follow the measured panel")
    moving = [edge for _, edge, title in paired if min(edge, title) >= 2]
    if len(moving) < 2 or max(moving) - min(moving) < 2:
        return dict(result, status="unobserved", reason="No independently corroborated intermediate heading and edge positions")
    return dict(result, status="passed", peak_visible_edge_pt=peak, corroborating_frames=len(moving))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--edge", choices=("both", "top"), default="both")
    args = parser.parse_args()
    result = {}
    for side in (("top", "bottom") if args.edge == "both" else ("top",)):
        try:
            result[side] = measure(args.directory / side, side)
        except IncompleteTiming as error:
            result[side] = {"status": "unobserved", "reason": str(error), "retryable_timing": True}
        except (OSError, ValueError, subprocess.CalledProcessError) as error:
            result[side] = {"status": "unobserved", "reason": str(error)}
        report = result[side]
        print(f"{report['status'].upper()}: standard Vega Sheet {side} opening "
              f"{report.get('reason', 'showed corroborated panel edge and heading movement')}")
    (args.directory / "standard-sheet-opening.json").write_text(json.dumps(result, indent=2) + "\n")
    if args.edge == "top" and result["top"].get("retryable_timing"):
        raise SystemExit(75)
    if any(report["status"] != "passed" for report in result.values()):
        raise SystemExit(1)


if __name__ == "__main__":
    main()
