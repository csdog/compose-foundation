"""Report the native Nova side Sheet, without deciding visual parity."""

import argparse
import json
import math
from pathlib import Path
from statistics import median
import subprocess

from PIL import Image, ImageChops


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


def swatch_sample(row, stable_width, axis="x"):
    contrast = [min(r, b) - g for r, g, b in zip(row[::3], row[1::3], row[2::3])]
    peak = max(contrast)
    if peak <= 12:
        return None
    # The visible swatch must span most of its steady width before its center is usable.
    active = [index for index, value in enumerate(contrast) if value >= peak * 0.65]
    if len(active) < 0.85 * stable_width:
        return None
    return {
        f"center_{axis}_pt": round(median(active) / 3, 3),
        "contrast": round(median(contrast[index] for index in active), 3),
    }


def panel_edge(row, layout):
    brightness = [sum(channels) / 3 for channels in zip(row[::3], row[1::3], row[2::3])]
    backdrop = median(brightness[48:72])
    panel = median(brightness[-72:-24])
    contrast = panel - backdrop
    if contrast < 4:
        return None
    # The trailing panel fills the strip to the right. Scale its midpoint threshold
    # per frame so changing opacity does not in itself move the detected edge.
    threshold = backdrop + 0.5 * contrast
    right = len(brightness) - 48
    left = right
    while left - 1 >= 0 and brightness[left - 1] >= threshold:
        left -= 1
    if left < 72 or right - left < 24:
        return None
    # Sampling normalizes the strip to a panel at the right. Restore physical X
    # for the right boundary of the panel when the fixture is right-to-left.
    x = len(brightness) - left if layout == "rtl" else left
    return {"x_pt": round(x / 3, 3), "panel_backdrop_contrast": round(contrast, 3)}


def panel_edge_summary(samples):
    readable = [(sample["ms_from_marker"], sample["panel_edge"]["x_pt"])
                for sample in samples if sample["panel_edge"] is not None]
    if not readable:
        return {"readable_samples": 0}
    first, last = readable[0], readable[-1]
    positions = [x for _, x in readable]
    return {
        "readable_samples": len(readable),
        "first_sample_ms_and_x_pt": list(first),
        "last_sample_ms_and_x_pt": list(last),
        "min_and_max_x_pt": [min(positions), max(positions)],
        "measured_span_pt": round(max(positions) - min(positions), 3),
        "net_shift_pt": round(last[1] - first[1], 3) if len(readable) > 1 else None,
        "largest_readable_sample_gap_ms": max(
            (round(second[0] - first[0], 3) for first, second in zip(readable, readable[1:])), default=None
        ),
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


def frame_times(video, metadata_path):
    metadata = subprocess.check_output(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_frames", "-show_streams",
         "-show_entries", "frame=pts_time:stream=width,height", "-of", "json", str(video)]
    )
    metadata_path.write_bytes(metadata)
    decoded = json.loads(metadata)
    stream = decoded["streams"][0]
    width, height = stream["width"], stream["height"]
    if (width, height) != (1206, 2622):
        raise ValueError("The probe expects the iPhone 17 Pro at native scale")
    return [round(float(frame["pts_time"]) * 1000, 3) for frame in decoded["frames"]]


def video_report(directory, layout):
    video = directory / "recording.mov"
    width = 1206
    pts = frame_times(video, directory / "pts.json")
    markers = rgb_samples(video, "format=rgb24,crop=1:1:24:216", len(pts))
    red = find_trigger(markers, 0, 0)
    opened = None if red is None else find_trigger(markers, 1, red + 1)
    closed = None if opened is None else find_trigger(markers, 2, opened + 1)
    if opened is None or closed is None:
        return {"observed": False, "reason": "The video did not contain the red, green, and blue markers in order"}

    backdrop_x = width - 48 - 24 if layout == "rtl" else 48
    backdrop_rect = [backdrop_x, 426, 24, 24]
    backdrop = rgb_samples(video, f"format=rgb24,crop=24:24:{backdrop_x}:426,scale=1:1:flags=area", len(pts))
    luminance = [round(sum(rgb) / 3, 3) for rgb in backdrop]
    edge_rect = [0, 1500, width, 96]
    edge_filter = f"format=rgb24,crop={width}:96:0:1500,scale={width}:1:flags=area"
    if layout == "rtl":
        edge_filter += ",hflip"
    edge_strip = rgb_samples(video, edge_filter,
                             len(pts), width=width)
    edges = [panel_edge(row, layout) for row in edge_strip]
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
        "panel_edge_strip_xywh_px": edge_rect,
        "physical_panel_boundary": "right" if layout == "rtl" else "left",
        "panel_edge_note": "This is a pixel estimate for frames with readable bright panel/backdrop contrast.",
        "swatch_note": "Chroma contrast describes effective pixel fade only when most of the swatch is inside the viewport.",
    }
    for phase, index, initial, final in (("opening", opened, clean, settled), ("closing", closed, settled, clean)):
        marker_pts = pts[index]
        samples = [
            {"ms_from_marker": round(t - marker_pts, 3), "backdrop_brightness": luminance[i],
             "panel_swatch": panel[i] if panel else None, "panel_edge": edges[i]}
            for i, t in enumerate(pts) if marker_pts - 100 <= t <= marker_pts + 700
        ]
        report[phase] = {
            "marker_pts_ms": marker_pts,
            "marker_bracket_ms": [round(pts[index - 1] - marker_pts, 3), 0],
            "backdrop_transition": backdrop_transition(pts, luminance, index, initial, final),
            "panel_edge": panel_edge_summary(samples),
            "samples": samples,
        }
    return report


def screenshot_report(directory, layout):
    required = [directory / name for name in ("before.png", "opened.png", "closed.png")]
    if not all(path.is_file() for path in required):
        return {"observed": False}
    with Image.open(required[0]) as initial, Image.open(required[1]) as steady, Image.open(required[2]) as final:
        before, opened, closed = initial.convert("RGB"), steady.convert("RGB"), final.convert("RGB")
    crop = (0, 246, before.width, before.height)
    edge_strip = opened.crop((0, 1500, opened.width, 1596)).resize((opened.width, 1), Image.Resampling.BOX)
    if layout == "rtl":
        edge_strip = edge_strip.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
    return {
        "observed": True,
        "closed_matches_initial_below_markers": ImageChops.difference(before.crop(crop), closed.crop(crop)).getbbox() is None,
        "opened_panel_edge": panel_edge(edge_strip.tobytes(), layout),
    }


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
    opening = trace["openSeconds"]
    preceding = None
    for sample in trace["samples"]:
        elapsed = sample["callbackSeconds"] - opening
        if elapsed >= 0 and sample.get("presentationX") is not None:
            report["opening"]["first_observed_presentation_sample"] = {
                "ms_from_trigger": round(elapsed * 1000, 3),
                "presentation_x_pt": sample["presentationX"],
                "presentation_layer_opacity": sample.get("presentationOpacity"),
                "preceding_callback_gap_ms": round((sample["callbackSeconds"] - preceding) * 1000, 3)
                if preceding is not None else None,
            }
            break
        preceding = sample["callbackSeconds"]
    return report




def vertical_edge(row, side):
    values = [sum(pixel) / 3 for pixel in zip(row[::3], row[1::3], row[2::3])]
    if side == "bottom":
        values.reverse()
    middle = len(values) // 2
    panel = median(values[320:390])
    backdrop = median(values[middle + 160:middle + 240])
    contrast = panel - backdrop
    if contrast < 4:
        return None
    threshold = backdrop + contrast / 2
    # Scan from inside the capped panel until the strip has left its border.
    outside = next((y for y in range(390, middle) if max(values[y:y + 18]) < threshold), None)
    if outside is None:
        return None
    y = len(values) - outside if side == "bottom" else outside
    return {"y_pt": round(y / 3, 3), "panel_backdrop_contrast": round(contrast, 3)}


def visible_panel(path, side):
    with Image.open(path) as source:
        image = source.convert("RGB")
    width, height = image.size
    # Center strip gives the actual panel boundary. The isolated magenta
    # content gives a second spatial signal on a different part of the panel.
    edge_x = width // 2 - 24
    strip = image.crop((edge_x, 0, edge_x + 48, height)).resize((1, height), Image.Resampling.BOX)
    marker = [(index % width, index // width) for index, (r, g, b) in enumerate(image.getdata())
              if min(r, b) - g >= 140]
    if not marker:
        return {}, vertical_edge(strip.tobytes(), side)
    marker_x, marker_y = zip(*marker)
    swatch_x = round(median(marker_x)) - 8
    return {
        "swatch_y_pt": round(median(marker_y) / 3, 3),
        "screen_height_pt": height / 3,
        "swatch_height": max(marker_y) - min(marker_y) + 1,
        "swatch_x": swatch_x,
    }, vertical_edge(strip.tobytes(), side)


def heading_template(path, swatch_y_pt):
    # Profile is a SwiftUI Text. Its raster position can differ from the
    # UIViewRepresentable's layer during the insertion transition.
    x, width = 42, 198
    y = round(swatch_y_pt * 3) - 240
    with Image.open(path) as source:
        region = source.convert("L").crop((x, y, x + width, y + 210))
    dark_rows = [row for row in range(region.height)
                 if min(region.crop((0, row, width, row + 1)).getextrema()) < 160]
    if not dark_rows:
        return None
    top = y + dark_rows[0] - 2
    top -= top % 2
    bottom = y + dark_rows[-1] + 3
    bottom += bottom % 2
    height = bottom - top
    with Image.open(path) as source:
        heading = source.convert("L").crop((x, top, x + width, bottom))
    template = heading_contrast(heading.resize((width // 3, height), Image.Resampling.BOX).tobytes(), width // 3)
    template_norm = math.sqrt(sum(value * value for value in template))
    if not template_norm or not 12 <= height <= 72:
        return None
    return (x, top, width, height), template, template_norm


def heading_contrast(pixels, width):
    result = []
    for index in range(0, len(pixels), width):
        row = pixels[index:index + width]
        background = median(row)
        result.extend(value - background for value in row)
    return result


def rendered_heading(video, opened, marker, pts, green, blue):
    result = {}
    source = heading_template(opened, marker["swatch_y_pt"])
    if source is None:
        return None, result
    (x, y, width, height), template, template_norm = source
    radius = 128
    windows = [(start, next((index for index in range(start, end) if pts[index] - pts[start] > 450), end))
               for start, end in ((green, blue), (blue, len(pts)))]
    selection = "+".join(f"between(n,{start},{end - 1})" for start, end in windows)
    frame_height = height + 2 * radius
    filters = (f"select='{selection}',format=gray,crop={width}:{frame_height}:{x}:{y - radius},"
               f"scale={width // 3}:{frame_height}:flags=area")
    # Read one channel from the common RGB decoder output after grayscale matching.
    indices = [index for start, end in windows for index in range(start, end)]
    frames = rgb_samples(video, filters, len(indices), width=width // 3 * frame_height)
    center = (y + (height - 1) / 2) / 3
    for index, frame in zip(indices, frames):
        contrast = heading_contrast(frame[::3], width // 3)
        score, match = 0, None
        for offset in range(2 * radius + 1):
            start = offset * (width // 3)
            patch = contrast[start:start + len(template)]
            norm = math.sqrt(sum(value * value for value in patch))
            if norm < 0.02 * template_norm:
                continue
            correlation = sum(a * b for a, b in zip(template, patch)) / (template_norm * norm)
            if correlation > score:
                score, match = correlation, offset
        if score >= 0.8:
            result[index] = {"y_pt": round(center + (match - radius) / 3, 3), "correlation": round(score, 4)}
    return {"template_xywh_px": [x, y, width, height], "resting_center_y_pt": round(center, 3)}, result


def vertical_video_report(directory, side, marker, resting_edge):
    video = directory / "recording.mov"
    if not video.is_file() or not marker:
        return {"observed": False}
    pts = frame_times(video, directory / "pts.json")
    if any(first > second for first, second in zip(pts, pts[1:])):
        return {"observed": False, "reason": "The video frame timestamps were not in presentation order"}
    colors = rgb_samples(video, "format=rgb24,crop=1:1:24:216", len(pts))
    red = find_trigger(colors, 0, 0)
    green = None if red is None else find_trigger(colors, 1, red + 1)
    blue = None if green is None else find_trigger(colors, 2, green + 1)
    if green is None or blue is None:
        return {"observed": False, "reason": "The video did not show ordered open and close markers"}

    swatch_rows = rgb_samples(video, f"format=rgb24,crop=16:2622:{marker['swatch_x']}:0,scale=1:2622:flags=area",
                              len(pts), width=2622)
    edge_rows = rgb_samples(video, "format=rgb24,crop=48:2622:579:0,scale=1:2622:flags=area",
                            len(pts), width=2622)
    heading, heading_frames = rendered_heading(video, directory / "opened.png", marker, pts, green, blue)
    direction = -1 if side == "top" else 1
    result = {"observed": True, "swiftui_heading": heading}
    for phase, start, end in (("opening", green, blue), ("closing", blue, len(pts))):
        sources = {"edge": [], "swatch": []}
        heading_edge_matches = []
        for i in range(start, end):
            edge = vertical_edge(edge_rows[i], side)
            swatch = swatch_sample(swatch_rows[i], marker["swatch_height"], axis="y")
            if resting_edge is not None and edge is not None:
                edge_delta = direction * (edge["y_pt"] - resting_edge["y_pt"])
                sources["edge"].append((i, edge_delta))
                if i in heading_frames:
                    heading_frame = heading_frames[i]
                    heading_delta = direction * (heading_frame["y_pt"] - heading["resting_center_y_pt"])
                    if abs(heading_delta - edge_delta) <= 4:
                        heading_edge_matches.append({
                            "ms_from_trigger": round(pts[i] - pts[start], 3),
                            "heading": heading_frame,
                            "edge_y_pt": edge["y_pt"],
                            "heading_signed_offset_pt": round(heading_delta, 3),
                            "edge_signed_offset_pt": round(edge_delta, 3),
                        })
            if swatch is not None:
                sources["swatch"].append((i, direction * (swatch["center_y_pt"] - marker["swatch_y_pt"])))
        result[phase] = {
            source: {
                "readable_frames": len(positions),
                "first_readable_ms": round(pts[positions[0][0]] - pts[start], 3) if positions else None,
                "signed_range_pt": [round(min(delta for _, delta in positions), 3),
                                    round(max(delta for _, delta in positions), 3)] if positions else None,
                # Ignore subpixel H.264 and edge-estimation variation.
                "outward_frames": sum(delta >= 2 for _, delta in positions),
                "opposite_frames": sum(delta <= -2 for _, delta in positions),
            }
            for source, positions in sources.items()
        }
        outward = [{index for index, delta in positions if delta >= 2} for positions in sources.values()]
        result[phase]["corroborating_outward_frames"] = len(outward[0] & outward[1])
        result[phase]["heading_edge_samples"] = heading_edge_matches
    return result


def vertical_report(directory, side):
    path = directory / "layer-trace.json"
    if not path.is_file():
        return {"status": "unobserved", "reason": "The app did not write a native layer trace"}
    trace = json.loads(path.read_text())
    if trace.get("verticalEdge") != side:
        return {"status": "failed", "reason": "The recorded Sheet edge does not match this case"}
    opened, closed = trace["openSeconds"], trace["closeSeconds"]
    opening = [s for s in trace["samples"] if opened <= s["callbackSeconds"] < closed]
    closing = [s for s in trace["samples"] if s["callbackSeconds"] >= closed]
    steady = [s.get("presentationY") for s in opening[-3:] if s.get("presentationOpacity", 0) >= 0.99]
    if len(steady) < 3 or None in steady or max(steady) - min(steady) >= 0.25:
        return {"status": "unobserved", "reason": "No steady, visible open position before close"}

    resting_y = median(steady)
    outward = -1 if side == "top" else 1
    result = {
        "side": side,
        "open_y_pt": round(resting_y, 3),
        "expected_physical_motion": {
            "opening": "down" if side == "top" else "up",
            "closing": "up" if side == "top" else "down",
        },
    }
    for phase, frames, trigger in (("opening", opening, opened), ("closing", closing, closed)):
        visible = [(s["callbackSeconds"], s["presentationY"])
                   for s in frames if s.get("presentationY") is not None and s.get("presentationOpacity", 0) > 0.02]
        offsets = [(when, (y - resting_y) * outward) for when, y in visible]
        result[phase] = {
            "visible_frames": len(visible),
            "visible_y_range_pt": [round(min(y for _, y in visible), 3), round(max(y for _, y in visible), 3)]
            if visible else None,
            "outward_samples": [
                {"ms_from_trigger": round((when - trigger) * 1000, 3), "distance_pt": round(distance, 3)}
                for when, distance in offsets if distance > 0.5
            ],
            "opposite_samples": sum(distance < -0.5 for _, distance in offsets),
        }

    initial, visible, final = (directory / name for name in ("before.png", "opened.png", "closed.png"))
    if not all(p.is_file() for p in (initial, visible, final)):
        return dict(result, status="unobserved", reason="One or more endpoint screenshots are missing")
    marker, edge = visible_panel(visible, side)
    result["open_edge"] = edge
    result["open_swatch_y_pt"] = marker.get("swatch_y_pt")
    result["video"] = vertical_video_report(directory, side, marker, edge)

    missing = []
    for phase in ("opening", "closing"):
        if result[phase]["opposite_samples"]:
            return dict(result, status="failed", reason=f"A visible native sample moved in the wrong {phase} direction")
        video = result["video"].get(phase)
        if video and all(video[source]["opposite_frames"] for source in ("edge", "swatch")):
            return dict(result, status="failed", reason=f"The video edge and swatch moved in the wrong {phase} direction")
        heading_matches = video["heading_edge_samples"] if video else ()
        if any(sample["heading_signed_offset_pt"] <= -2 and sample["edge_signed_offset_pt"] <= -2
               for sample in heading_matches):
            return dict(result, status="failed", reason=f"The rendered heading and panel edge moved in the wrong {phase} direction")
        if result[phase]["outward_samples"]:
            result[phase]["evidence"] = "native"
        elif any(sample["heading_signed_offset_pt"] >= 2 and sample["edge_signed_offset_pt"] >= 2
                 for sample in heading_matches):
            result[phase]["evidence"] = "video_edge_and_swiftui_heading"
        elif (video and video["corroborating_outward_frames"]
              and all(not video[source]["opposite_frames"] for source in ("edge", "swatch"))):
            result[phase]["evidence"] = "video_edge_and_swatch"
        else:
            missing.append(phase)
    if missing:
        return dict(result, status="unobserved", reason=f"No native displacement or corroborating video for {', '.join(missing)}")
    if len(closing) < 3 or any(s.get("presentationY") is not None for s in closing[-3:]):
        return dict(result, status="unobserved", reason="The native trace did not show stable panel removal after closing")

    if not edge or not marker or ((marker["swatch_y_pt"] < marker["screen_height_pt"] / 2) != (side == "top")):
        return dict(result, status="unobserved", reason="The open screenshot did not show the capped panel at the requested edge")
    if swatch_band(initial) is not None or swatch_band(final) is not None:
        return dict(result, status="failed", reason="The initial or final screenshot still shows the panel")
    return dict(result, status="passed")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--layout", choices=("ltr", "rtl"), default="ltr")
    parser.add_argument("--vertical", action="store_true")
    args = parser.parse_args()
    if args.vertical:
        result = {side: vertical_report(args.directory / side, side) for side in ("top", "bottom")}
        (args.directory / "vertical-motion.json").write_text(json.dumps(result, indent=2) + "\n")
        for side, report in result.items():
            print(f"{report['status'].upper()}: {side} Sheet {report.get('reason', 'entered, exited, and closed')}")
        if any(report["status"] != "passed" for report in result.values()):
            raise SystemExit(1)
        return

    rtl = args.layout == "rtl"
    result = {
        "fixture": f"iPhone 17 Pro, Nova light, trailing side, {args.layout.upper()}",
        "expected_physical_motion": {"opening": "right" if rtl else "left", "closing": "left" if rtl else "right"},
        "upstream_expectation": UPSTREAM,
        "video": video_report(args.directory, args.layout),
        "endpoints": screenshot_report(args.directory, args.layout),
        "layers": layer_report(args.directory / "layer-trace.json"),
    }
    (args.directory / "motion.json").write_text(json.dumps(result, indent=2) + "\n")
    print(f"Video markers observed in presentation order: {result['video']['observed']}")
    for phase in ("opening", "closing"):
        print(f"{phase}: presentation X changes observed: "
              f"{result['layers'].get(phase, {}).get('observed_position_change', False)}, "
              f"video panel edge: {result['video'].get(phase, {}).get('panel_edge', {})}, "
              f"backdrop: {result['video'].get(phase, {}).get('backdrop_transition', {})}")


if __name__ == "__main__":
    main()
