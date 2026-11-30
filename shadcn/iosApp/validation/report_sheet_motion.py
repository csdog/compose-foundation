"""Measure the trigger and visible Sheet edge using the original recording timestamps."""

import argparse
import json
from pathlib import Path
from statistics import median
import subprocess


def sample(video, filter_chain, pixel_format):
    # Give the raw pixel pipe monotonic sample indices. Measured timing comes from ffprobe.
    return subprocess.run(
        ["ffmpeg", "-nostdin", "-v", "error", "-i", str(video), "-vf",
         f"{filter_chain},settb=1/600,setpts=N",
         "-fps_mode", "passthrough", "-enc_time_base", "1:600",
         "-f", "rawvideo", "-pix_fmt", pixel_format, "pipe:1"],
        stdout=subprocess.PIPE,
        check=True,
    ).stdout


def diagnose(video):
    metadata = subprocess.check_output(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_frames", "-show_streams",
         "-show_entries", "frame=pts_time,best_effort_timestamp_time:stream=width,height,avg_frame_rate",
         "-of", "json", str(video)],
    )
    video.with_name("pts.json").write_bytes(metadata)
    decoded = json.loads(metadata)
    frames, stream = decoded["frames"], decoded["streams"][0]
    if (stream["width"], stream["height"]) != (1206, 2622):
        raise ValueError("The probe expects an iPhone 17 Pro recording at native scale")
    pts = [round(float(frame["pts_time"]) * 1000, 3) for frame in frames]
    best_effort = [round(float(frame["best_effort_timestamp_time"]) * 1000, 3) for frame in frames]
    # Use the decoded samples in presentation order without generating a new frame rate.
    markers = sample(video, "format=rgb24,crop=1:1:24:216", "rgb24")
    if len(markers) != len(pts) * 3:
        raise ValueError("Video marker samples and frame timestamps have different lengths")
    report = {
        "samples": len(pts),
        "pts_nondecreasing": all(first <= second for first, second in zip(pts, pts[1:])),
        "best_effort_regressions": sum(first > second for first, second in zip(best_effort, best_effort[1:])),
        "marker_xy": [24, 216],
        "edge_probe": {"crop_top": 246, "center_columns": [500, 709], "luminance_threshold": 4},
    }
    red_seen = False
    for index, (red, green, blue) in enumerate(zip(markers[::3], markers[1::3], markers[2::3])):
        if red > 180 and max(green, blue) < 80:
            red_seen = True
        if red_seen and green > 180 and max(red, blue) < 80:
            break
    else:
        return {**report, "observation": "No red-to-green marker detected"}

    trigger = pts[index]
    # Include an interval that crosses either bound even when its start is outside the window.
    nearby_intervals = [
        round(second - first, 3) for first, second in zip(pts, pts[1:])
        if first <= trigger + 768 and second >= trigger - 100
    ]
    report.update({
        "trigger_pts_ms": trigger,
        "trigger_best_effort_ms": best_effort[index],
        "trigger_sample_interval_ms_from_trigger": [round(pts[index - 1] - trigger, 3), 0.0],
        "near_trigger_intervals_ms": nearby_intervals,
        "near_trigger_sampling": {
            "interval_count": len(nearby_intervals),
            "median_interval_ms": round(median(nearby_intervals), 3),
            "max_interval_ms": max(nearby_intervals),
            "intervals_over_50_ms": sum(interval > 50 for interval in nearby_intervals),
        },
    })

    # Reduce each 210-pixel center row to one luminance sample. Exclude both audit markers.
    height = stream["height"] - 246
    strip = sample(video, f"format=gray,crop=210:{height}:500:246,scale=1:{height}:flags=area", "gray")
    if len(strip) != len(pts) * height:
        raise ValueError("Video edge samples and frame timestamps have different lengths")
    for sample_index in range(index, len(pts)):
        rows = strip[sample_index * height:(sample_index + 1) * height]
        edge = next((row for row, light in enumerate(rows) if light >= rows[0] + 4), None)
        if edge is not None:
            previous = round(pts[sample_index - 1] - trigger, 3)
            visible = round(pts[sample_index] - trigger, 3)
            previous_rows = strip[(sample_index - 1) * height:sample_index * height]
            report.update({
                "first_visible_edge_row": edge,
                "first_visible_edge_ms_from_trigger": visible,
                "previous_sample_ms_from_trigger": previous,
                "edge_sample_interval_ms_from_trigger": [previous, visible],
                "edge_visible_in_previous_sample": any(light >= previous_rows[0] + 4 for light in previous_rows),
                "edge_visible_on_marker_frame": sample_index == index,
            })
            break
    else:
        report["observation"] = "No visible panel edge detected"
    return report


def diagnose_layer_trace(path):
    if not path.is_file():
        return {"observed": False, "reason": "The audit did not write a native layer trace"}
    trace = json.loads(path.read_text())
    trigger = trace["triggerSeconds"]
    frames = trace["samples"]
    opening = [frame for frame in frames if 0 <= frame["callbackSeconds"] - trigger <= 1]
    report = {
        "observed": False,
        "opening_callbacks": len(opening),
        "callbacks_with_model_y": sum(frame.get("modelY") is not None for frame in opening),
        "callbacks_with_presentation_y": sum(frame.get("presentationY") is not None for frame in opening),
    }
    if len(opening) > 1:
        pairs = list(zip(opening, opening[1:]))
        gaps = [second["callbackSeconds"] - first["callbackSeconds"] for first, second in pairs]
        report["callback_interval_ms"] = {"median": round(median(gaps) * 1000, 3),
                                          "maximum": round(max(gaps) * 1000, 3)}
    tail = [frame.get("presentationY") for frame in frames if frame["callbackSeconds"] - trigger >= 1.5]
    if len(tail) < 5 or any(y is None for y in tail) or max(tail) - min(tail) > 0.5:
        return {**report, "reason": "No stable presentation-layer endpoint was observed"}
    endpoint = median(tail)
    report["settled_y_pt"] = round(endpoint, 3)

    longest = []
    streak = []
    for frame in opening:
        y = frame.get("presentationY")
        if y is None or y <= endpoint + 1:
            streak = []
            continue
        if streak:
            previous = streak[-1]
            expected = max(item["targetSeconds"] - item["displaySeconds"] for item in (previous, frame))
            display_gap = frame["displaySeconds"] - previous["displaySeconds"]
            callback_gap = frame["callbackSeconds"] - previous["callbackSeconds"]
            # A gap longer than 1.5 expected display intervals breaks consecutiveness.
            if (previous["presentationY"] - y <= 0.25 or not 0 < display_gap <= expected * 1.5
                    or not 0 < callback_gap <= expected * 1.5):
                streak = []
        streak.append(frame)
        if len(streak) > len(longest):
            longest = streak.copy()

    report["intermediate_positions"] = [
        {"ms_from_trigger": round((frame["callbackSeconds"] - trigger) * 1000, 3),
         "y_pt": round(frame["presentationY"], 3)}
        for frame in longest
    ]
    report["observed"] = len(longest) >= 3
    if not report["observed"]:
        report["reason"] = "Fewer than three consecutive moving presentation-layer samples were observed"
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("video", type=Path)
    parser.add_argument("--layer-trace", type=Path)
    args = parser.parse_args()
    report = diagnose(args.video)
    if args.layer_trace:
        try:
            report["layer_motion"] = diagnose_layer_trace(args.layer_trace)
        except (OSError, KeyError, TypeError, ValueError) as error:
            report["layer_motion"] = {"observed": False, "reason": f"Invalid native layer trace: {error}"}
    rendered = json.dumps(report, indent=2) + "\n"
    args.video.with_name("motion.json").write_text(rendered)
    print(rendered, end="")


if __name__ == "__main__":
    main()
