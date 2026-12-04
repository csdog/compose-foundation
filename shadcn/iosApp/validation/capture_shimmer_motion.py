"""Record or replay the gray Shimmer strip and retained-tab interaction on iPhone."""

import argparse
from contextlib import contextmanager
import json
import math
import os
from pathlib import Path
import plistlib
import signal
import subprocess
import time

from PIL import Image


SCALE = 3
STRIP_WIDTH = 180 * SCALE
MAX_FRAME_GAP_MS = 100
SAMPLE_WINDOW_MS = 2100
FIRST_AX_READ_TIMEOUT = 18
FIRST_SIMULATOR_LAUNCH_TIMEOUT = 75
# Leave headroom inside the fixture's 90-second window for the command to be consumed.
FIRST_COMMAND_DEADLINE = 75
FIRST_RECORDING_RESERVE = 12
FIRST_IDB_READY_HOLD = 2.5


def run(*args, timeout=30):
    return subprocess.check_output(args, text=True, timeout=timeout).strip()


def wait_until(predicate, message, timeout=20):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if predicate():
            return
        time.sleep(0.1)
    raise AssertionError(message)


def wait_for_first_scene(client, app_names, timeout):
    deadline = time.monotonic() + timeout
    applications = []
    while (remaining := deadline - time.monotonic()) > 0:
        try:
            response = subprocess.run([*client, "describe-all", "--api", "ax"], check=True,
                                      capture_output=True, text=True, timeout=min(FIRST_AX_READ_TIMEOUT, remaining))
            rows = json.loads(response.stdout)
            if not isinstance(rows, list) or not all(isinstance(row, dict) for row in rows):
                raise ValueError("Expected a flat frontmost accessibility tree")
        except (ValueError, subprocess.SubprocessError) as error:
            print(f"Waiting for the first Shimmer AX tree ({type(error).__name__})", flush=True)
        else:
            applications = [row.get("AXLabel") for row in rows if row.get("type") == "Application"]
            labels = [row.get("AXLabel") for row in rows]
            if (len(applications) == 1 and applications[0] in app_names and labels.count("Shimmer ready") == 1
                    and "Shimmer active" not in labels and "Other page" not in labels):
                print(f"Verified the foreground Shimmer ready scene in {applications[0]}", flush=True)
                return rows
        time.sleep(min(0.35, max(0, deadline - time.monotonic())))
    raise AssertionError(f"Could not verify the foreground Shimmer ready scene. AX applications: {applications}")


def first_command_deadline(command):
    age = max(0, time.time() - command.with_name("shimmer-settings.json").stat().st_mtime)
    return time.monotonic() + FIRST_COMMAND_DEADLINE - age


class CaptureUnavailable(AssertionError):
    """Recorder or source timing failure, rather than a failed Shimmer assertion."""


@contextmanager
def first_simulator_launch(launch_command, settings, command, directory):
    """Observe one launch while CoreSimulator may still be waiting to return its PID."""
    if settings.exists() or command.exists():
        raise CaptureUnavailable("The first Shimmer launch requires a clean app container")
    started = time.monotonic()
    with (directory / "launch.log").open("w") as log:
        launcher = subprocess.Popen(launch_command, stdout=log, stderr=subprocess.STDOUT)
        observed = None
        try:
            while time.monotonic() - started < FIRST_SIMULATOR_LAUNCH_TIMEOUT:
                if settings.is_file():
                    observed = round(time.monotonic() - started, 3)
                    print(f"Observed the first Shimmer settings after {observed:.3f} seconds "
                          f"(launch status={launcher.poll()})", flush=True)
                    yield
                    return
                if launcher.poll() not in (None, 0):
                    raise CaptureUnavailable(f"The original Shimmer launch exited with status {launcher.returncode}")
                time.sleep(0.1)
            raise CaptureUnavailable("The original Shimmer launch never exposed its settings before the startup deadline")
        finally:
            # Reap only the simctl command. Its timeout does not prove the app was never started.
            status = launcher.poll()
            if status is None:
                launcher.terminate()
                try:
                    launcher.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    launcher.kill()
                    launcher.wait(timeout=3)
            (directory / "startup.json").write_text(json.dumps({
                "launch_attempts": 1,
                "settings_observed_after_seconds": observed,
                "simctl_status_before_cleanup": status,
            }, indent=2) + "\n")


def signal_recorder(recorder, sig):
    try:
        os.killpg(recorder.pid, sig)
    except ProcessLookupError:
        pass


def finish_recording(recorder, log, movie, *, uses_idb):
    if recorder.poll() is None:
        signal_recorder(recorder, signal.SIGINT)
        try:
            recorder.wait(timeout=20)
        except subprocess.TimeoutExpired as error:
            signal_recorder(recorder, signal.SIGKILL)
            recorder.wait(timeout=5)
            raise CaptureUnavailable("Recorder timed out while finalizing after SIGINT") from error
    completion_log = log.read_text()
    if uses_idb:
        # fb-idb 1.7.8 runs signal_handler_event("video") and requests an orderly RPC stop.
        if recorder.returncode != 0 or "Stopping video" not in completion_log.splitlines():
            raise CaptureUnavailable(f"The idb recorder did not finish its stop request ({recorder.returncode})")
        if "did not report which encode options it applied" in completion_log:
            raise CaptureUnavailable("The idb companion did not confirm its requested capture settings")
        if not movie.is_file() or not movie.stat().st_size:
            raise CaptureUnavailable("The idb recorder did not deliver an MP4")
    else:
        if recorder.returncode not in (0, 130, -signal.SIGINT):
            raise CaptureUnavailable(f"The iPhone recorder failed with {recorder.returncode}")
        if "Wrote video to:" not in completion_log:
            raise CaptureUnavailable("Recorder did not confirm the movie was written")


@contextmanager
def recording(device, destination, *, idb_record_command=None, ready_hold=0.5):
    destination.mkdir(parents=True, exist_ok=True)
    log = destination / "recording.log"
    uses_idb = idb_record_command is not None
    if uses_idb:
        movie = destination / "recording.mp4"
        command = [*idb_record_command, "--fps", "60", str(movie)]
        requested = "Running video until ^C"
    else:
        movie = destination / "recording.mov"
        codec = os.environ.get("SHIMMER_CAPTURE_CODEC", "h264")
        command = ["xcrun", "simctl", "io", device, "recordVideo", f"--codec={codec}", str(movie)]
        requested = "Recording started"
    with log.open("w") as stream:
        recorder = subprocess.Popen(command, stdout=stream, stderr=subprocess.STDOUT, start_new_session=True)
        try:
            try:
                wait_until(lambda: requested in log.read_text() or recorder.poll() is not None,
                           "The iPhone recorder did not start")
            except AssertionError as error:
                raise CaptureUnavailable(str(error)) from error
            if recorder.poll() is not None:
                raise CaptureUnavailable("The iPhone recorder exited before the capture")
            time.sleep(ready_hold)
            yield
        except BaseException:
            try:
                finish_recording(recorder, log, movie, uses_idb=uses_idb)
            except CaptureUnavailable as error:
                print(f"Recorder cleanup after the case failed: {error}", flush=True)
            raise
        else:
            finish_recording(recorder, log, movie, uses_idb=uses_idb)


def is_cyan(rgb):
    r, g, b = rgb
    return r < 65 and min(g, b) > 185


def is_green(rgb):
    r, g, b = rgb
    return g > 185 and max(r, b) < 80


def is_red(rgb):
    r, g, b = rgb
    return r > 185 and max(g, b) < 80


def crop_origin(path):
    with Image.open(path) as source:
        if source.size != (1206, 2622):
            raise AssertionError("The Shimmer fixture expects an iPhone 17 Pro at native scale")
        image = source.convert("RGB")
    center = image.width // 2
    y = next((y for y in range(image.height // 4, image.height * 3 // 4)
              if is_cyan(image.getpixel((center, y)))), None)
    if y is None:
        raise AssertionError("The cyan Shimmer fixture ruler is absent")
    right = next((x for x in range(center, image.width) if not is_cyan(image.getpixel((x, y + 4)))), None)
    if right is None:
        raise AssertionError("The Shimmer fixture ruler has no trailing edge")
    return right - STRIP_WIDTH, y


def frames_and_times(directory, x, ruler_y, movie="recording.mov", *, report_dir=None):
    video = directory / movie
    metadata = run("ffprobe", "-v", "error", "-select_streams", "v:0", "-show_frames",
                   "-show_streams", "-show_entries", "frame=pts_time:stream=width,height,time_base",
                   "-of", "json", str(video))
    ((report_dir or directory) / "pts.json").write_text(metadata + "\n")
    metadata = json.loads(metadata)
    stream = metadata["streams"][0]
    if (stream["width"], stream["height"]) != (1206, 2622):
        raise AssertionError("The iPhone recording did not retain the native pixel dimensions")
    time_base = stream.get("time_base", "")
    ticks = time_base.split("/")
    if len(ticks) != 2 or not all(tick.isdecimal() and int(tick) > 0 for tick in ticks):
        raise CaptureUnavailable("The original recording has no valid video stream time base")
    times = [float(frame["pts_time"]) * 1000 for frame in metadata["frames"]]
    if len(times) < 2 or any(a >= b for a, b in zip(times, times[1:])):
        raise CaptureUnavailable("Original Shimmer recording timestamps are not strictly increasing")
    above, below = 24 * SCALE, 14 * SCALE
    crop_height = above + below + 1
    data = subprocess.check_output(
        ["ffmpeg", "-nostdin", "-v", "error", "-i", str(video),
         "-vf", f"format=rgb24,crop={STRIP_WIDTH}:{crop_height}:{x}:{ruler_y - above}",
         # Preserve the input time base for the raw output, which carries only pixel bytes.
         "-fps_mode", "passthrough", "-enc_time_base:v", time_base,
         "-f", "rawvideo", "-pix_fmt", "rgb24", "pipe:1"],
        timeout=40,
    )
    stride = STRIP_WIDTH * crop_height * 3
    if len(data) != stride * len(times):
        raise CaptureUnavailable("Original Shimmer timestamps do not align with decoded pixels")
    for index, timestamp in enumerate(times):
        offset = index * stride
        ruler = offset + (above + 4) * STRIP_WIDTH * 3
        flag = ruler + 18 * 3
        center = ruler + STRIP_WIDTH // 2 * 3
        marker = data[flag:flag + 3]
        ruler_visible = is_cyan(data[center:center + 3])
        if not ruler_visible or not is_green(marker):
            state = "ready" if ruler_visible and is_red(marker) else "unavailable"
            yield (timestamp, state, None, None)
            continue
        gray = offset + (crop_height - 1) * STRIP_WIDTH * 3
        # Compare the measured strip with a plain gray patch drawn in the same
        # frame using the same source color. Ignore the outer 6 px on each side.
        contrast = [
            (sum(data[gray + i:gray + i + 3]) - sum(data[offset + i:offset + i + 3])) / 3
            for i in range(18, (STRIP_WIDTH - 6) * 3, 9)
        ]
        peak = max(contrast)
        used = [(2 + i, value) for i, value in enumerate(contrast) if value >= max(5, peak * 0.65)]
        center_pt = (sum(x * value for x, value in used) / sum(value for _, value in used)
                     if len(used) >= 6 else None)
        yield (timestamp, "active", center_pt, max(map(abs, contrast)))


def marker_positions(video, metadata):
    stream = metadata["streams"][0]
    width = stream["width"]
    # The validation marker is centered at 110 pt, outside the Shimmer crop.
    raw = subprocess.check_output(
        ["ffmpeg", "-nostdin", "-v", "error", "-i", str(video),
         "-vf", f"format=rgb24,crop={width}:1:0:{110 * SCALE}", "-fps_mode", "passthrough",
         "-enc_time_base:v", stream["time_base"], "-f", "rawvideo", "-pix_fmt", "rgb24", "pipe:1"],
        timeout=30,
    )
    row_size = width * 3
    if len(raw) != row_size * len(metadata["frames"]):
        raise CaptureUnavailable("Calibration pixels do not align with original video PTS")
    for index, frame in enumerate(metadata["frames"]):
        row = memoryview(raw)[index * row_size:(index + 1) * row_size]
        hits = [x for x in range(16 * SCALE, 352 * SCALE)
                if row[3 * x] > 180 and row[3 * x + 1] < 110 and row[3 * x + 2] > 180]
        # Reject clipped, ambiguous or unrelated color samples.
        if 24 <= len(hits) <= 40 and hits[-1] - hits[0] <= 41:
            yield float(frame["pts_time"]) * 1000, (hits[0] + hits[-1] + 1) / (2 * SCALE)


def marker_phase_ms(x):
    # The independent Core Animation marker moves from 24 to 344 pt in 4 seconds.
    return (x - 24) * 12.5


def clock_gap_evidence(frames, first_video_ms, markers, trace):
    gap_ms, left_ms, right_ms = max(
        (b["ms"] - a["ms"], a["ms"], b["ms"]) for a, b in zip(frames, frames[1:])
    )
    left, right = (first_video_ms + delta for delta in (left_ms, right_ms))
    report = {"video_gap_ms": round(gap_ms, 3), "video_edge_pts_ms": [left, right],
              "status": "unresolved", "shimmer_pixels_inside_gap": "unobserved"}
    optical = [next((x for pts, x in markers if abs(pts - edge) < 0.01), None) for edge in (left, right)]
    if any(x is None or not 26 < x < 342 for x in optical):
        report["reason"] = "Missing usable optical clock at a video gap edge"
        return report
    start, end = map(marker_phase_ms, optical)
    drift = abs((end - start) - gap_ms)
    report.update(optical_marker_x=optical, optical_edge_ms=[start, end], optical_gap_error_ms=round(drift, 3))
    if end <= start or drift > 50:
        report["reason"] = "Optical clock did not calibrate against the recorder's video gap"
        return report

    callbacks = [row["callbackMS"] for row in trace]
    if not all(math.isfinite(t) for t in callbacks) or any(a >= b for a, b in zip(callbacks, callbacks[1:])):
        raise CaptureUnavailable("App callback times are invalid or out of order")
    before = next((i for i in reversed(range(len(callbacks))) if callbacks[i] <= start), None)
    after = next((i for i, t in enumerate(callbacks) if t >= end), None)
    if before is None or after is None or after <= before:
        report["reason"] = "In-process trace does not bracket both optically measured edges"
        return report
    local = trace[before:after + 1]
    observed = [(row["callbackMS"], marker_phase_ms(row["markerX"])) for row in local
                if row.get("markerX") is not None and math.isfinite(row["markerX"])]
    local_gaps = [b["callbackMS"] - a["callbackMS"] for a, b in zip(local, local[1:])]
    progressing = [b[1] for a, b in zip(observed, observed[1:]) if b[1] - a[1] >= 4]
    report.update(callback_count=len(local), app_max_callback_gap_ms=round(max(local_gaps), 3),
                  intermediate_ca_phases=sum(start < phase < end for phase in progressing))
    if (max(local_gaps) <= MAX_FRAME_GAP_MS and len(observed) == len(local)
            and all(abs(t - phase) <= 65 for t, phase in observed)
            and report["intermediate_ca_phases"] >= 2):
        report["status"] = "app-clock-and-ca-presentation-values-progressed"
    else:
        report["reason"] = "App clock or independent Core Animation progress could not cover the video gap"
    return report


def save_clock_analysis(case, movie):
    try:
        motion = json.loads((case / "motion.json").read_text())
        activation = json.loads((case / "activation.json").read_text())
        metadata = json.loads((case / "pts.json").read_text())
        trace = json.loads((case / "shimmer-frame-clock.json").read_text())
        markers = list(marker_positions(case / movie, metadata))
        report = clock_gap_evidence(motion["frames"], activation["first_active_pts_ms"], markers, trace)
    except (AssertionError, OSError, ValueError, TypeError, KeyError, subprocess.SubprocessError) as error:
        report = {"status": "unresolved", "reason": str(error), "shimmer_pixels_inside_gap": "unobserved"}
    (case / "frame-clock-analysis.json").write_text(json.dumps(report, indent=2) + "\n")
    print(f"App frame clock {case.name}: {report['status']}", flush=True)


def direction_evidence(points, sign):
    advances, span = 0, 0.0
    largest = (0, 0.0)
    for (time_a, _, a, _), (time_b, _, b, _) in zip(points, points[1:]):
        if a is None or b is None or time_b - time_a > MAX_FRAME_GAP_MS or abs(b - a) > 36:
            advances, span = 0, 0.0
            continue
        delta = sign * (b - a)
        if delta < -1.5:
            advances, span = 0, 0.0
        elif delta > 1.5:
            advances += 1
            span += delta
            if advances >= 3 and span > largest[1]:
                largest = advances, span
    return largest


def verify(directory, x, y, direction, reduced, movie="recording.mov", *, report_dir=None, require_activation=False):
    samples = list(frames_and_times(directory, x, y, movie, report_dir=report_dir))
    start = next((i for i, sample in enumerate(samples) if sample[1] == "active"), None)
    if require_activation:
        previous = samples[start - 1] if start else None
        first_active = samples[start][0] if start is not None else None
        gap = first_active - previous[0] if previous is not None else None
        activation = {
            "ready_frames": sum(state == "ready" for _, state, _, _ in samples),
            "active_frames": sum(state == "active" for _, state, _, _ in samples),
            "first_active_pts_ms": first_active,
            "previous_frame": {"pts_ms": previous[0], "marker": previous[1]} if previous else None,
            "activation_gap_ms": gap,
        }
        ((report_dir or directory) / "activation.json").write_text(json.dumps(activation, indent=2) + "\n")
        if start is not None:
            if previous is None or previous[1] != "ready":
                raise CaptureUnavailable("The original recording did not contain a red frame immediately before activation")
            if gap > MAX_FRAME_GAP_MS:
                raise CaptureUnavailable(f"The filmed red-to-green activation gap {gap:.1f} ms "
                                         f"exceeded {MAX_FRAME_GAP_MS} ms")
    if start is None:
        raise AssertionError("No active Shimmer marker in the recording")
    first = samples[start][0]
    end = next((i for i in range(start + 1, len(samples)) if samples[i][0] - first >= SAMPLE_WINDOW_MS), None)
    if end is None:
        raise AssertionError("Recording did not retain the active Shimmer page for a full cycle")
    observed = samples[start:end + 1]
    gaps = [b[0] - a[0] for a, b in zip(observed, observed[1:])]
    summary = {
        "max_gap_ms": round(max(gaps), 3),
        "frames": [{"ms": round(t - first, 3), "center_pt": center, "contrast": contrast}
                   for t, _, center, contrast in observed],
    }
    if require_activation:
        summary["activation_gap_ms"] = round(first - samples[start - 1][0], 3)
    sign = 1 if direction == "ltr" else -1
    count, span = direction_evidence(observed, sign)
    reverse_count, reverse_span = direction_evidence(observed, -sign)
    summary.update({"direction_steps": count, "direction_span_pt": span,
                    "reverse_steps": reverse_count, "reverse_span_pt": reverse_span})
    ((report_dir or directory) / "motion.json").write_text(json.dumps(summary, indent=2) + "\n")
    if max(gaps) > MAX_FRAME_GAP_MS:
        raise CaptureUnavailable(f"Shimmer cadence gap {max(gaps):.1f} ms exceeded {MAX_FRAME_GAP_MS} ms")
    if not all(item[1] == "active" for item in observed):
        raise AssertionError("The active Shimmer marker was lost during the measurement window")
    if reduced:
        if any(center is not None or abs(contrast) > 3 for _, _, center, contrast in observed):
            raise AssertionError("Reduced-motion Shimmer did not match the simultaneous unmodified gray control")
    elif span < 24 or reverse_span >= 24:
        raise AssertionError(f"Expected consecutive {direction} motion, measured {span:.1f} pt "
                             f"with {reverse_span:.1f} pt in the wrong direction")
    print(f"PASS {directory.name}: direction={direction}, reduced={reduced}, "
          f"movement={span:.1f} pt over {count} steps, max gap={max(gaps):.1f} ms", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    native_arguments = ("device", "bundle", "idb", "companion")
    for argument in native_arguments:
        parser.add_argument(f"--{argument}")
    parser.add_argument("--replay", type=Path, help="Replay an existing .mp4 or .mov recording")
    parser.add_argument("--replay-first-activation", action="store_true",
                        help="Require the filmed ready-to-active edge when replaying a first-run recording")
    parser.add_argument("--replay-origin", type=Path,
                        help="Directory with inactive.png and settings.json (default: beside the recording)")
    parser.add_argument("--replay-output", type=Path, help="New directory for replay verification JSON")
    args = parser.parse_args()
    if args.replay:
        if any(getattr(args, argument) is not None for argument in native_arguments):
            parser.error("--replay cannot be combined with the native capture arguments")
        if args.replay_output is None or args.replay.suffix not in (".mp4", ".mov") or not args.replay.is_file():
            parser.error("--replay requires an existing .mp4 or .mov and --replay-output")
        origin = args.replay_origin or args.replay.parent
        try:
            settings = json.loads((origin / "settings.json").read_text())
            direction = settings.get("layout") if isinstance(settings, dict) else None
            if (direction not in ("ltr", "rtl") or settings.get("swiftUIReduceMotion") is not False
                    or settings.get("uiKitReduceMotion") is not False):
                raise AssertionError("Replay requires recorded LTR or RTL settings with system Reduce Motion off")
            x, y = crop_origin(origin / "inactive.png")
            args.replay_output.mkdir(parents=True)
            verify(args.replay.parent, x, y, direction, False, args.replay.name, report_dir=args.replay_output,
                   require_activation=args.replay_first_activation)
        except (AssertionError, OSError, ValueError, subprocess.SubprocessError) as error:
            raise SystemExit(f"FAIL {args.replay.parent.name}: {error}") from error
        return
    if args.replay_origin or args.replay_output or args.replay_first_activation:
        parser.error("Replay options require --replay")
    missing = [f"--{argument}" for argument in native_arguments if getattr(args, argument) is None]
    if missing:
        parser.error("the following arguments are required: " + ", ".join(missing))
    output = Path(os.environ["SHIMMER_MOTION_OUTPUT"])
    sim = ["xcrun", "simctl"]
    companion = [args.idb, "--companion", args.companion]
    client = [*companion, "ui"]
    returned_idb_scope = os.environ.get("SHIMMER_RETURNED_IDB_ONLY")
    returned_idb_only = returned_idb_scope in ("1", "ltr")
    first_idb_only = os.environ.get("SHIMMER_FIRST_IDB_LTR") == "1"
    frame_clock = os.environ.get("SHIMMER_FIRST_FRAME_CLOCK") == "1"
    if frame_clock and not first_idb_only:
        parser.error("The frame clock requires the single first-run LTR recording")
    if returned_idb_only and first_idb_only:
        parser.error("Select either the first-run or returned idb recording")
    idb_recorder = [*companion, "record-video"] if first_idb_only or returned_idb_only else None
    first_app_names = set()
    if first_idb_only:
        application = Path(run(*sim, "get_app_container", args.device, args.bundle, "app"))
        info = plistlib.loads((application / "Info.plist").read_bytes())
        if info["CFBundleIdentifier"] != args.bundle:
            raise AssertionError("The installed Shimmer bundle does not match the requested application")
        first_app_names = {info[key] for key in ("CFBundleName", "CFBundleDisplayName", "CFBundleExecutable") if info.get(key)}

    def read_settings(settings, direction, reduced):
        value = json.loads(settings.read_text())
        expected = {"layout": direction, "swiftUIReduceMotion": reduced, "uiKitReduceMotion": reduced}
        if value != expected:
            raise AssertionError(f"Unexpected system motion state: {value}, expected: {expected}")
        return value

    def launch(direction, reduced):
        documents = Path(run(*sim, "get_app_container", args.device, args.bundle, "data")) / "Documents"
        documents.mkdir(exist_ok=True)
        settings = documents / "shimmer-settings.json"
        command = documents / "start-shimmer"
        settings.unlink(missing_ok=True)
        command.unlink(missing_ok=True)
        command_line = (*sim, "launch", "--terminate-running-process", args.device, args.bundle, f"--shimmer-{direction}")
        try:
            run(*command_line, timeout=60 if reduced else 30)
        except subprocess.TimeoutExpired:
            if not reduced:
                raise
            print("Retrying the app launch after the system Reduce Motion reboot", flush=True)
            run(*command_line, timeout=60)
        wait_until(settings.is_file, "The SwiftUI/UIKit motion snapshot was not written")
        return command, read_settings(settings, direction, reduced)

    def visible_labels():
        query_args = (*client, "describe-all", "--api", "ax")
        try:
            query = subprocess.run(query_args, capture_output=True, text=True, timeout=12)
        except subprocess.TimeoutExpired:
            print("Retrying the accessibility query after a simulator timeout", flush=True)
            query = subprocess.run(query_args, capture_output=True, text=True, timeout=12)
        if query.returncode:
            if "accessibility service named no frontmost application" in query.stderr:
                return set()
            raise RuntimeError(query.stderr)
        return {item.get("AXLabel") for item in json.loads(query.stdout)}

    def wait_label(label):
        wait_until(lambda: label in visible_labels(), f"The active tab did not present {label}")

    def save_inactive(directory, settings):
        (directory / "settings.json").write_text(json.dumps(settings) + "\n")
        run(*sim, "io", args.device, "screenshot", str(directory / "inactive.png"))

    def record_case(directory, trigger=None, *, settings=None):
        directory.mkdir(parents=True, exist_ok=True)
        if settings is not None:
            save_inactive(directory, settings)
        # The idb notification is a request acknowledgement, which can precede actual video frames.
        ready_hold = FIRST_IDB_READY_HOLD if first_idb_only else 0.5
        with recording(args.device, directory, idb_record_command=idb_recorder, ready_hold=ready_hold):
            if trigger is not None:
                trigger()
            # idb logs the start request, not when the companion emits its first frame.
            # The report still requires 2.1 seconds of original motion evidence.
            time.sleep(4.25 if idb_recorder else 3.25)

    failures = []
    origins = {}

    def check_case(name, prepare, direction, reduced):
        for attempt in (1, 2):
            case = output / (name if attempt == 1 else f"{name}-retry")
            case.mkdir(parents=True, exist_ok=True)
            try:
                origin = prepare(case)
                movie = "recording.mp4" if idb_recorder else "recording.mov"
                try:
                    verify(case, *crop_origin(origin / "inactive.png"), direction, reduced, movie,
                           require_activation=first_idb_only)
                finally:
                    if frame_clock:
                        save_clock_analysis(case, movie)
                return
            except (AssertionError, OSError, ValueError, subprocess.SubprocessError) as error:
                (case / "failure.txt").write_text(f"{error}\n")
                status = "INCONCLUSIVE" if first_idb_only and isinstance(error, CaptureUnavailable) else "FAIL"
                print(f"{status} {case.name}: {error}", flush=True)
                if first_idb_only or not isinstance(error, CaptureUnavailable) or attempt == 2:
                    failures.append(name)
                    return
                print(f"Retrying only {name} after a recorder or source timing failure", flush=True)

    def record_first(case, direction, reduced):
        if first_idb_only:
            try:
                documents = Path(run(*sim, "get_app_container", args.device, args.bundle, "data")) / "Documents"
            except subprocess.SubprocessError as error:
                raise CaptureUnavailable("Could not observe a data container before the first Shimmer launch") from error
            documents.mkdir(exist_ok=True)
            settings_path = documents / "shimmer-settings.json"
            command = documents / "start-shimmer"
            launch_command = (*sim, "launch", args.device, args.bundle, f"--shimmer-{direction}")
            trace_path = documents / "shimmer-frame-clock.json"
            if frame_clock:
                launch_command += ("--shimmer-frame-clock",)
                if trace_path.exists():
                    raise CaptureUnavailable("The first Shimmer frame clock requires a clean app container")
            with first_simulator_launch(launch_command, settings_path, command, case):
                settings = read_settings(settings_path, direction, reduced)
                deadline = first_command_deadline(command)
                try:
                    ready = wait_for_first_scene(client, first_app_names,
                                                 deadline - time.monotonic() - FIRST_RECORDING_RESERVE)
                except AssertionError as error:
                    raise CaptureUnavailable("The first Shimmer scene was not AX-ready in its original activation window") from error
                (case / "ax-ready.json").write_text(json.dumps(ready, indent=2) + "\n")

                def activate():
                    remaining = deadline - time.monotonic()
                    if remaining <= 0:
                        raise CaptureUnavailable("The recording did not start within the original Shimmer command window")
                    print(f"Starting Shimmer with {remaining:.1f}s left in the original command window", flush=True)
                    command.touch(exist_ok=False)

                try:
                    record_case(case, activate, settings=settings)
                finally:
                    if frame_clock and trace_path.is_file():
                        (case / trace_path.name).write_bytes(trace_path.read_bytes())
            return case

        command, settings = launch(direction, reduced)
        try:
            record_case(case, command.touch, settings=settings)
        finally:
            if (case / "inactive.png").is_file():
                origins[direction] = case
        return case

    def record_return(case, direction):
        if direction not in origins:
            raise AssertionError("Missing the inactive reference from this direction's first launch")
        # Ensure a previous recorder failure did not leave us on the Other tab.
        # Both operations are real taps and the active flag must survive the page change.
        if "Other page" in visible_labels():
            run(*client, "tap", "158", "836")
        wait_label("Shimmer active")
        run(*client, "tap", "244", "836")
        wait_label("Other page")
        run(*client, "tap", "158", "836")
        wait_label("Shimmer active")
        record_case(case)
        return origins[direction]

    def just_record_return(case, direction):
        # This test starts a new known process but never relaunches it between tabs.
        command, settings = launch(direction, False)
        wait_label("Shimmer ready")
        save_inactive(case, settings)
        origins[direction] = case
        command.touch()
        wait_label("Shimmer active")
        if command.exists():
            raise AssertionError("The one-shot activation command was not consumed")
        return record_return(case, direction)

    if first_idb_only or returned_idb_only:
        if first_idb_only:
            check_case("ltr-first", lambda case: record_first(case, "ltr", False), "ltr", False)
        else:
            returned_directions = ("ltr",) if returned_idb_scope == "ltr" else ("ltr", "rtl")
            for direction in returned_directions:
                check_case(f"{direction}-returned", lambda case: just_record_return(case, direction), direction, False)
        if failures:
            raise SystemExit(f"Shimmer cases without verified evidence: {', '.join(failures)}")
        return

    for direction in ("ltr", "rtl"):
        check_case(f"{direction}-first", lambda case: record_first(case, direction, False), direction, False)
        check_case(f"{direction}-returned", lambda case: record_return(case, direction), direction, False)

    if os.environ.get("SHIMMER_NORMAL_MOTION_ONLY") != "1":
        try:
            run(*sim, "spawn", args.device, "defaults", "write", "com.apple.Accessibility",
                "ReduceMotionEnabled", "-bool", "YES")
            run(*sim, "shutdown", args.device)
            run(*sim, "boot", args.device)
            run(*sim, "bootstatus", args.device, "-b", timeout=120)
            run(*sim, "ui", args.device, "appearance", "light")
        except (OSError, subprocess.SubprocessError) as error:
            failures.append("rtl-reduced")
            (output / "reduced-settings-failure.txt").write_text(f"{error}\n")
            print(f"FAIL rtl-reduced system setting: {error}", flush=True)
        else:
            check_case("rtl-reduced", lambda case: record_first(case, "rtl", True), "rtl", True)
    if failures:
        raise SystemExit(f"Shimmer cases without verified evidence: {', '.join(failures)}")


if __name__ == "__main__":
    main()
