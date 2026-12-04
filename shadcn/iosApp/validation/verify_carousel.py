"""Exercise continuous SwiftUI Carousel paging on an iOS simulator."""

import argparse
import json
from pathlib import Path
import subprocess
import time

from simulator_ax_startup import wait_for_initial_ax


def query_simulator(command, *, timeout=10):
    try:
        return subprocess.run(command, capture_output=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        print(f"Retrying timed-out simulator query: {' '.join(command)}", flush=True)
        return subprocess.run(command, capture_output=True, timeout=timeout)


def labeled_elements(nodes):
    for node in nodes:
        if node.get("label"):
            yield {**node, "AXLabel": node["label"]}
        yield from labeled_elements(node.get("children", ()))


def verify_side_status(client, args):
    describe = [*client, "ui", "describe-all", "--api", "ax"]
    describe_side = [*describe, "--client-type", "voiceOver", "--format", "complete"]

    def save_ax(stage, raw):
        if args.ax_output is None:
            return
        args.ax_output.mkdir(parents=True, exist_ok=True)
        prefix = args.ax_output / f"side-{'rtl' if args.rtl else 'ltr'}-{stage}"
        prefix.with_suffix(".voiceOver.json").write_bytes(raw)
        try:
            snapshot = subprocess.check_output(
                [*describe, "--client-type", "xctest", "--format", "complete"], timeout=10,
            )
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
            print(f"AX snapshot unavailable for xctest: {error}")
        else:
            prefix.with_suffix(".xctest.json").write_bytes(snapshot)

    def snapshot(startup_timeout=None):
        if startup_timeout is None:
            result = query_simulator(describe_side)
        else:
            result = subprocess.run(describe_side, capture_output=True, timeout=startup_timeout)
        if result.returncode and b"no frontmost application" in result.stderr:
            return b'{"elements":[]}', [], {}
        result.check_returncode()
        raw = result.stdout
        tree = json.loads(raw)
        entries = list(labeled_elements(tree["elements"]))
        return raw, [row["AXLabel"] for row in entries], {row["AXLabel"]: row for row in entries}

    def expect(*present, absent=(), ax_stage=None):
        deadline = time.monotonic() + 4

        def matches(rows):
            return set(present) <= rows.keys() and not rows.keys() & absent

        first_page = args.initial_ax_warmup and ax_stage == "page-1"
        while True:
            if first_page:
                raw, labels, rows = wait_for_initial_ax(snapshot, lambda result: matches(result[2]), "Carousel side page 1")
            else:
                raw, labels, rows = snapshot()
            if matches(rows):
                if ax_stage:
                    save_ax(ax_stage, raw)
                    assert all(labels.count(label) == 1 for label in present), "Expected distinct AX elements"
                return rows
            if time.monotonic() >= deadline:
                if ax_stage:
                    save_ax(ax_stage, raw)
                raise AssertionError(f"Expected {present} and absent {absent}, got {tuple(rows)}")
            time.sleep(0.12)

    def center(row, axis):
        frame = row["frame"]
        size = "width" if axis == "x" else "height"
        return round(frame[axis] + frame[size] / 2)

    def tap(label):
        row = expect(label)[label]
        subprocess.run([*client, "ui", "tap", str(center(row, "x")), str(center(row, "y"))], check=True, timeout=10)

    def side_page(page, stage=None):
        status = f"Page {page} of 3"
        label = f"Slide {page}"
        action = f"Activate slide {page}"
        before_row = f"Bound selection: {page}"
        after_row = "Carousel row end"
        expected_height = {1: 132, 2: 184, 3: 132}[page]
        rows = expect(
            status, label, action, before_row, after_row,
            "Previous", "Next",
            absent=tuple(
                name for other in (1, 2, 3) if other != page
                for name in (f"Slide {other}", f"Activate slide {other}", f"Page {other} of 3")
            ),
            ax_stage=stage or f"page-{page}",
        )
        assert "Adjustable" in rows[status]["traits"]
        assert rows[action]["enabled"]
        assert rows["Previous"]["enabled"] == (page > 1)
        assert rows["Next"]["enabled"] == (page < 3)
        arrows = center(rows["Next"], "x") - center(rows["Previous"], "x")
        assert (arrows < 0) == args.rtl
        assert abs(center(rows["Next"], "y") - center(rows[label], "y")) < 40, "Arrows must be beside the slide"
        assert abs(center(rows["Previous"], "y") - center(rows["Next"], "y")) <= 1, "Side arrows must stay aligned"
        frame = rows[status]["frame"]
        assert round(frame["width"], 2) >= 44 and round(frame["height"], 2) >= 44, (
            f"Page status needs a 44 × 44 pt frame: {frame}"
        )
        assert abs(center(rows[status], "x") - center(rows["Previous"], "x")) <= 1
        assert frame["y"] + frame["height"] <= rows["Previous"]["frame"]["y"] + 0.1, (
            "Page status must sit above Previous"
        )
        # Both markers are independent siblings of the row in the fixture's 12 pt VStack.
        stack_spacing = 12
        top_marker = rows[before_row]["frame"]
        row_top = top_marker["y"] + top_marker["height"] + stack_spacing
        row_bottom = rows[after_row]["frame"]["y"] - stack_spacing
        measured_height = row_bottom - row_top
        print(f"Side page {page}: measured {measured_height:.2f} pt from native AX siblings", flush=True)
        assert abs(measured_height - expected_height) <= 0.1, (
            f"Expected a {expected_height} pt row, measured {measured_height:.2f} pt"
        )
        assert abs(center(rows["Previous"], "y") - (row_top + row_bottom) / 2) <= 1, (
            "Side arrows must remain centered in the row"
        )
        for name in (status, "Previous", "Next", label, action):
            other = rows[name]["frame"]
            assert row_top - 0.1 <= other["y"] and other["y"] + other["height"] <= row_bottom + 0.1, (
                f"{name} lies outside the {expected_height} pt row: {other}"
            )
            if name == status:
                continue
            horizontal = min(frame["x"] + frame["width"], other["x"] + other["width"]) - max(frame["x"], other["x"])
            vertical = min(frame["y"] + frame["height"], other["y"] + other["height"]) - max(frame["y"], other["y"])
            assert horizontal <= 0.1 or vertical <= 0.1, f"Page status overlaps {name}"

    for page in (1, 2, 3):
        side_page(page)
        tap(f"Activate slide {page}")
        expect(f"Activated slide: {page}")
        if page < 3:
            tap("Next")
            time.sleep(0.35)
    tap("Previous")
    time.sleep(0.35)
    side_page(2, "page-2-return")
    print(f"PASS: 44 pt adjustable status and independent side controls ({'RTL' if args.rtl else 'LTR'}); "
          "the 84 pt slide sits in a 132 pt row while the other rows retain 132 and 184 pt")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    parser.add_argument("--rtl", action="store_true")
    parser.add_argument("--disabled", action="store_true")
    parser.add_argument("--capture-drag")
    parser.add_argument("--side-status", action="store_true", help="Check side layout accessibility and row dimensions")
    parser.add_argument("--ax-output", type=Path, help="Save complete side-layout AX snapshots")
    parser.add_argument("--initial-ax-warmup", action="store_true", help="Wait once for side page one after launch")
    args = parser.parse_args()
    if (args.ax_output is not None or args.initial_ax_warmup) and not args.side_status:
        parser.error("--ax-output and --initial-ax-warmup require --side-status")
    client = [args.idb, "--companion", args.companion]
    if args.side_status:
        verify_side_status(client, args)
        return

    def elements():
        rows = subprocess.check_output([*client, "ui", "describe-all", "--api", "ax"], timeout=10)
        return {row["AXLabel"]: row for row in json.loads(rows) if row.get("AXLabel")}

    def expect(*present, absent=()):
        deadline = time.monotonic() + 4
        while True:
            rows = elements()
            if set(present) <= rows.keys() and not rows.keys() & absent:
                return rows
            if time.monotonic() >= deadline:
                raise AssertionError(f"Expected {present} and absent {absent}, got {tuple(rows)}")
            time.sleep(0.12)

    def center(row, axis):
        frame = row["frame"]
        size = "width" if axis == "x" else "height"
        return round(frame[axis] + frame[size] / 2)

    def tap(label):
        row = expect(label)[label]
        subprocess.run([*client, "ui", "tap", str(center(row, "x")), str(center(row, "y"))], check=True, timeout=10)

    def swipe(x, y, end_x, end_y, duration):
        points = map(str, (x, y, end_x, end_y))
        return subprocess.Popen([*client, "ui", "swipe", *points, "--duration", str(duration), "--delta", "4"])

    def finish(process):
        assert process.wait(timeout=10) == 0
        time.sleep(0.35)

    rows = expect("Slide 1", "Bound selection: 1", "Previous", "Next", "Page 1 of 3", absent=("Slide 2", "Slide 3"))
    assert not rows["Previous"]["enabled"]
    arrows = center(rows["Next"], "x") - center(rows["Previous"], "x")
    assert (arrows < 0) == args.rtl
    original_x = center(rows["Slide 1"], "x")
    y = center(rows["Slide 1"], "y")
    original_next_y = center(rows["Next"], "y")
    direction = 1 if args.rtl else -1

    if args.disabled:
        rows = expect("Next", "Activate slide 1", "Activated slide: 0")
        assert not rows["Next"]["enabled"]
        assert not rows["Activate slide 1"]["enabled"]

        process = swipe(original_x - direction * 95, y, original_x + direction * 130, y, 2)
        sampled_during_drag = False
        deadline = time.monotonic() + 5
        try:
            while process.poll() is None and time.monotonic() < deadline:
                rows = elements()
                if process.poll() is not None:
                    break
                sampled_during_drag = True
                assert "Bound selection: 1" in rows and "Slide 1" in rows, "Disabled carousel changed page during touch"
                assert abs(center(rows["Slide 1"], "x") - original_x) <= 2, "Disabled carousel moved during touch"
                time.sleep(0.08)
        finally:
            finish(process)
        assert sampled_during_drag, "Expected to sample the slide while the touch was active"
        rows = expect("Slide 1", "Bound selection: 1", absent=("Slide 2", "Slide 3"))
        assert abs(center(rows["Slide 1"], "x") - original_x) <= 2, "Disabled carousel moved after touch"
        tap("Next")
        tap("Activate slide 1")
        expect("Slide 1", "Bound selection: 1", "Activated slide: 0", absent=("Slide 2", "Slide 3"))

        finish(swipe(original_x, y + 35, original_x, y - 75, 0.65))
        rows = expect("Slide 1", "Bound selection: 1", "Next")
        assert center(rows["Next"], "y") < original_next_y - 60, "Disabling Carousel must still allow parent scrolling"
        tap("Jump to last slide")
        expect("Slide 3", "Bound selection: 3", absent=("Slide 1", "Slide 2"))
        print(f"PASS: disabled drag, taps, parent scrolling, and external selection ({'RTL' if args.rtl else 'LTR'})")
        return

    assert "Adjustable" in rows["Page 1 of 3"]["traits"]
    finish(swipe(original_x, y, original_x - direction * 125, y, 0.65))  # Beyond the first page.
    expect("Slide 1", "Bound selection: 1")
    finish(swipe(original_x, y, original_x + direction * 28, y, 0.60))  # Too short to change pages.
    expect("Slide 1", "Bound selection: 1")

    process = swipe(original_x - direction * 95, y, original_x + direction * 130, y, 2)
    moved_during_drag = False
    deadline = time.monotonic() + 5
    while process.poll() is None and time.monotonic() < deadline:
        rows = elements()
        if "Bound selection: 1" in rows and "Slide 1" in rows:
            displacement = (center(rows["Slide 1"], "x") - original_x) * direction
            if 42 < displacement < 130 and process.poll() is None:
                moved_during_drag = True
                if args.capture_drag:
                    subprocess.run([*client, "screenshot", args.capture_drag], check=True, timeout=10)
                break
        time.sleep(0.08)
    finish(process)
    assert moved_during_drag, "The current slide did not move before the binding changed"
    rows = expect("Slide 2", "Bound selection: 2", "Next", "Page 2 of 3", absent=("Slide 1", "Slide 3"))
    assert "Adjustable" in rows["Page 2 of 3"]["traits"]
    assert abs(center(rows["Next"], "y") - original_next_y - 52) <= 2, "The viewport must fit the current page"
    tap("Activate slide 2")
    expect("Activated slide: 2")
    tap("Previous")
    expect("Slide 1", "Bound selection: 1")
    tap("Next")
    expect("Slide 2", "Bound selection: 2")
    tap("Jump to last slide")
    rows = expect("Slide 3", "Bound selection: 3", "Next", "Page 3 of 3", absent=("Slide 1", "Slide 2"))
    assert not rows["Next"]["enabled"]
    assert "Adjustable" in rows["Page 3 of 3"]["traits"]

    next_y = center(rows["Next"], "y")
    x = center(rows["Slide 3"], "x")
    y = center(rows["Slide 3"], "y") + 35
    finish(swipe(x, y, x, y - 110, 0.65))
    rows = expect("Slide 3", "Next", absent=("Slide 1", "Slide 2"))
    assert center(rows["Next"], "y") < next_y - 60, "A vertical gesture must still scroll the parent"
    print(f"PASS: continuous drag, size, snap, bounds, taps, vertical scroll ({'RTL' if args.rtl else 'LTR'})")


if __name__ == "__main__":
    main()
