"""Measure a Nova Carousel re-grab on a booted iOS simulator with idb and video."""

import argparse
import asyncio
import json
import logging
from pathlib import Path
import signal
import subprocess
import sys
import time

from verify_carousel import query_simulator


class InconclusiveTouchTiming(Exception):
    """UIKit did not receive the planned gesture within its measurement window."""


class InconclusiveRecording(Exception):
    """The simulator did not produce a readable recording."""


def hid_plan(types, coordinates, mode):
    x, y, width, direction = coordinates

    def press(position, phase):
        return types.HIDPress(types.HIDTouch(types.Point(position, y)), phase)

    def contact(start, end, positions, interval, before_up):
        down = types.HIDDirection.DOWN
        events = [press(start, down)]
        # idb 1.7.8 moves an active touch using another DOWN coordinate.
        # Keep both contacts in one stream without its swipe's duplicate endpoint.
        for position in positions:
            events.append(types.HIDDelay(interval))
            events.append(press(start + (end - start) * position, down))
        events.append(types.HIDDelay(before_up))
        events.append(press(end, types.HIDDirection.UP))
        return events

    start = x - direction * width * 0.31
    end = x + direction * width * 0.31
    # In LTR a large first move can be spent crossing UIPan's recognition threshold.
    # Preserve the same move count, distance and timing while starting with a shorter movement.
    seed_positions = (0.08, 0.54, 1) if direction < 0 else (1 / 3, 2 / 3, 1)
    events = contact(start, end, seed_positions, interval=0.045, before_up=0.025)
    events.append(types.HIDDelay(0.020))
    if mode == "hold":
        events.extend([
            press(x, types.HIDDirection.DOWN),
            types.HIDDelay(0.090),
            press(x, types.HIDDirection.UP),
        ])
    else:
        events.extend(contact(x, x - direction * 28, (0.5, 1), interval=0.070, before_up=0.040))
    return events

async def inject(companion, coordinates, mode):
    from idb.common import types
    from idb.grpc.client import Client

    host, port = companion.rsplit(":", 1)
    async with Client.build(types.TCPAddress(host, int(port)), logging.getLogger("carousel-hid")) as client:
        await asyncio.wait_for(client.send_events(hid_plan(types, coordinates, mode)), timeout=8)


def marker_stage(rgb):
    red, green, blue = rgb
    if red > 155 and green < 100 and blue > 155:
        return 1
    if red < 100 and green > 155 and blue > 155:
        return 2
    if red > 155 and green > 155 and blue < 100:
        return 3
    if red < 100 and green > 155 and blue < 100:
        return 4
    return 0


def blue_width(row):
    return sum(
        blue > 145 and red < 115 and green < 145 and blue - max(red, green) > 55
        for red, green, blue in zip(row[::3], row[1::3], row[2::3])
    )


def measure_video(video, trace, sample_y):
    probe = subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0", "-show_frames", "-show_streams",
        "-show_entries", "stream=width,height:frame=best_effort_timestamp_time", "-of", "json", str(video),
    ], timeout=30)
    metadata = json.loads(probe)
    width, height = round(trace["width"]), round(trace["height"])
    stream = metadata["streams"][0]
    assert abs(stream["width"] / stream["height"] - width / height) < 0.02, "Recording orientation changed"
    marker = 3 * (round(trace["markerY"]) * width + round(trace["markerX"]))
    scanline = 3 * (round(sample_y) * width)
    samples = []
    command = [
        "ffmpeg", "-nostdin", "-v", "error", "-i", str(video), "-an", "-sn",
        "-vf", f"scale={width}:{height}:flags=area", "-fps_mode", "passthrough",
        "-pix_fmt", "rgb24", "-f", "rawvideo", "pipe:1",
    ]
    with subprocess.Popen(command, stdout=subprocess.PIPE) as reader:
        frame_size = 3 * width * height
        for frame in metadata["frames"]:
            pixels = reader.stdout.read(frame_size)
            assert len(pixels) == frame_size, "Decoded video has fewer frames than its timestamps"
            samples.append({
                "pts_ms": 1000 * float(frame["best_effort_timestamp_time"]),
                "stage": marker_stage(pixels[marker:marker + 3]),
                "blue_pt": blue_width(pixels[scanline:scanline + 3 * width]),
            })
        assert not reader.stdout.read(1), "Decoded video has more frames than its timestamps"
        assert reader.wait(timeout=10) == 0, "ffmpeg failed"
    return samples


def verify_trace(trace, samples, direction, mode):
    down, up, regrab, lifted = trace["milestones"]
    handoff_ms = (regrab["uptime"] - up["uptime"]) * 1000
    duration_ms = (lifted["uptime"] - regrab["uptime"]) * 1000
    reverse_pt = (regrab["x"] - lifted["x"]) * direction
    viewport = trace["width"] - 48  # Existing fixture's 24 pt inset on each side.
    if not 0 < handoff_ms < 100:
        raise InconclusiveTouchTiming(f"UIKit handoff: {handoff_ms:.1f} ms")
    assert (up["x"] - down["x"]) * direction > viewport * 0.54, "UIKit did not receive the first full swipe"
    shortest = 55 if mode == "hold" else 135
    longest = 450 if mode == "hold" else 550
    if not shortest < duration_ms <= longest:
        raise InconclusiveTouchTiming(f"Second contact outside the sampling window: {duration_ms:.1f} ms")
    seed_ms = (up["uptime"] - down["uptime"]) * 1000
    if not 250 <= seed_ms <= 750:
        raise InconclusiveTouchTiming(f"First swipe outside the sampling window: {seed_ms:.1f} ms")
    seed_moves, regrab_moves = trace["moves"]
    seed_positions = {round((move["x"] - down["x"]) * direction) for move in seed_moves
                      if down["uptime"] < move["uptime"] < up["uptime"]}
    if len(seed_positions) < 3 or max(seed_positions) < viewport * 0.48:
        raise InconclusiveTouchTiming("UIKit did not receive the first swipe as a series of moves before lift")
    if mode == "reverse":
        reverse_positions = {round((regrab["x"] - move["x"]) * direction) for move in regrab_moves
                             if regrab["uptime"] < move["uptime"] < lifted["uptime"]}
        if len(reverse_positions) < 2 or max(reverse_positions) < 20:
            raise InconclusiveTouchTiming("UIKit did not receive the reverse moves before lift")
    released = [row for row in samples if row["stage"] == 2]
    contact = [row for row in samples if row["stage"] == 3]
    settled = [row for row in samples if row["stage"] == 4]
    if (not samples or samples[0]["stage"] != 0 or not released or len(contact) < 3 or not settled):
        raise InconclusiveRecording("Video did not sample the initial state and all UIKit contact stages")
    before, first, last, final = released[-1], contact[0], contact[-1], settled[-1]
    assert before["pts_ms"] < first["pts_ms"] < last["pts_ms"] < final["pts_ms"], "Video timestamps are out of order"
    assert 0.52 * viewport <= before["blue_pt"] <= 0.96 * viewport, "Page two was not visibly settling at re-grab"
    assert first["pts_ms"] - before["pts_ms"] <= 60, "No video frame close enough to the second DOWN"
    assert abs(first["blue_pt"] - before["blue_pt"]) <= 16, "The track jumped when receiving the second DOWN"
    assert final["blue_pt"] >= viewport - 5, "The track did not settle onto page two"
    if mode == "hold":
        assert abs(reverse_pt) <= 2, "UIKit reported motion for a stationary second contact"
        assert last["pts_ms"] - first["pts_ms"] >= 38, "Video did not cover enough of the stationary hold"
        assert max(row["blue_pt"] for row in contact) - min(row["blue_pt"] for row in contact) <= 5, (
            "The track continued moving while the finger held it"
        )
    else:
        assert 20 <= reverse_pt <= 35, "UIKit did not receive the intended short reverse"
        assert last["pts_ms"] - first["pts_ms"] >= 100, "Video did not cover enough of the reverse drag"
        assert 7 <= first["blue_pt"] - last["blue_pt"] <= 45, "The short reverse did not move from the held position"
    print(f"{mode} trace; UIKit handoff {handoff_ms:.1f} ms, contact {duration_ms:.1f} ms; "
          f"page two exposure {before['blue_pt']} → {first['blue_pt']} → {last['blue_pt']} → {final['blue_pt']} pt")


def wait_for_recording(process, log_path):
    deadline = time.monotonic() + 10
    while time.monotonic() < deadline:
        if process.poll() is not None:
            raise InconclusiveRecording(f"simctl recordVideo exited before starting: {process.returncode}")
        if "Recording started" in log_path.read_text(errors="replace"):
            return
        time.sleep(0.05)
    raise InconclusiveRecording("simctl recordVideo did not announce that it started")


def run_case(args, mode, motion_file, attempt):
    simctl = ["xcrun", "simctl"]
    client = [args.idb, "--companion", args.companion]
    launch = [*simctl, "launch", "--terminate-running-process", args.device, args.bundle, "--carousel-interaction"]
    rtl = ["--carousel-rtl"] if args.rtl else []
    prefix = args.output / f"{'rtl' if args.rtl else 'ltr'}-{mode}-{attempt}"

    def expect(*labels, absent=()):
        deadline = time.monotonic() + 5
        rows = {}
        while time.monotonic() < deadline:
            result = query_simulator([*client, "ui", "describe-all", "--api", "ax"])
            result.check_returncode()
            rows = {row["AXLabel"]: row["frame"] for row in json.loads(result.stdout) if row.get("AXLabel")}
            if set(labels) <= rows.keys() and not rows.keys() & set(absent):
                return rows
            time.sleep(0.12)
        raise AssertionError(f"Expected AX {labels}; saw {list(rows)}")

    motion_file.unlink(missing_ok=True)
    subprocess.run([*launch, *rtl, "--carousel-regrab"], check=True, timeout=15)
    rows = expect("Slide 1", "Bound selection: 1")
    frame = rows["Slide 1"]
    initial_x = frame["x"] + frame["width"] / 2
    center_y = frame["y"] + frame["height"] / 2
    screen_width = args.screen_width
    coordinates = (initial_x, center_y - 24, screen_width - 48, 1 if args.rtl else -1)
    video = prefix.with_suffix(".mov")
    log_path = prefix.with_suffix(".record.log")
    with log_path.open("w") as recording_log:
        recording = subprocess.Popen([
            *simctl, "io", args.device, "recordVideo", "--codec=h264", "--force", str(video),
        ], stdout=recording_log, stderr=subprocess.STDOUT)
        try:
            wait_for_recording(recording, log_path)
            try:
                asyncio.run(inject(args.companion, coordinates, mode))
            except TimeoutError as error:
                if not motion_file.is_file():
                    raise InconclusiveTouchTiming("idb timed out before UIKit reported both contacts") from error
                print("idb timed out after reporting complete UIKit contacts; checking the native trace")
            time.sleep(1.3)
        finally:
            if recording.poll() is None:
                recording.send_signal(signal.SIGINT)
                try:
                    recording.wait(timeout=12)
                except subprocess.TimeoutExpired:
                    recording.kill()
                    recording.wait(timeout=5)

    assert motion_file.is_file(), "UIKit did not report two complete contacts"
    raw_trace = motion_file.read_text()
    prefix.with_suffix(".touch.json").write_text(raw_trace)
    trace = json.loads(raw_trace)
    assert abs(trace["width"] - screen_width) < 1, "--screen-width must match the logical width of the simulator"
    if not video.is_file() or video.stat().st_size == 0:
        raise InconclusiveRecording("simctl recordVideo did not write the video")
    try:
        samples = measure_video(video, trace, coordinates[1])
    except subprocess.CalledProcessError as error:
        raise InconclusiveRecording(f"Unable to decode the simulator recording: {error}") from error
    prefix.with_suffix(".frames.json").write_text(json.dumps(samples, indent=2))
    verify_trace(trace, samples, direction=coordinates[3], mode=mode)
    expect("Slide 2", "Bound selection: 2", "Activated slide: 0", absent=("Slide 1", "Slide 3"))
    print(f"PASS: {mode}; selected slide, binding, and activation match the recorded gesture")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True, help="Booted portrait simulator with the audit app installed")
    parser.add_argument("--companion", required=True, help="Running idb-companion address host:port")
    parser.add_argument("--idb", default=str(Path(sys.executable).with_name("idb")))
    parser.add_argument("--bundle", default="com.toutiaoyan.compose.foundation.audit")
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--rtl", action="store_true")
    parser.add_argument("--case", choices=("hold", "reverse"), help="Run only this handoff case")
    parser.add_argument("--attempts", type=int, default=2, help="Attempts per case if recording or input timing is inconclusive")
    parser.add_argument("--screen-width", default=402, type=int, help="Logical simulator width in points")
    args = parser.parse_args()
    if args.attempts < 1:
        parser.error("--attempts must be at least 1")
    args.output.mkdir(parents=True, exist_ok=True)
    simctl = ["xcrun", "simctl"]
    result = query_simulator([
        *simctl, "get_app_container", args.device, args.bundle, "data",
    ])
    result.check_returncode()
    container = result.stdout.decode().strip()
    motion_file = Path(container) / "Documents" / "carousel-touch.json"
    failures = []
    if args.case is None:
        rtl = ["--carousel-rtl"] if args.rtl else []
        subprocess.run([
            *simctl, "launch", "--terminate-running-process", args.device, args.bundle,
            "--carousel-interaction", "--carousel-nova", *rtl,
        ], check=True, timeout=15)
        existing = subprocess.run([
            sys.executable, str(Path(__file__).with_name("verify_carousel.py")),
            "--idb", args.idb, "--companion", args.companion, "--settle-seconds", "1.0",
            *(["--rtl"] if args.rtl else []),
        ], timeout=100)
        if existing.returncode:
            failures.append("existing tap/scroll/ordinary drag checks")
    for mode in (args.case,) if args.case else ("hold", "reverse"):
        for attempt in range(1, args.attempts + 1):
            try:
                run_case(args, mode, motion_file, attempt)
                break
            except (InconclusiveTouchTiming, InconclusiveRecording) as error:
                print(f"Inconclusive {mode}, attempt {attempt}: {error}")
                if attempt == args.attempts:
                    failures.append(f"{mode}: {error}")
            except (AssertionError, subprocess.SubprocessError) as error:
                failures.append(f"{mode}: {error}")
                break
    assert not failures, "; ".join(failures)


if __name__ == "__main__":
    main()
