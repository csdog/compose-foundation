"""Check native Sidebar and nested Resizable touch behavior on an installed iPhone audit app."""

import argparse
import json
from pathlib import Path
import subprocess
import time

from simulator_audit_process import SimulatorAuditProcess


def frame(row):
    rect = row.get("frame") or {}
    if not all(key in rect for key in ("x", "y", "width", "height")):
        return None
    if rect["width"] <= 0 or rect["height"] <= 0:
        return None
    return rect


def center(rect):
    return (round(rect["x"] + rect["width"] / 2), round(rect["y"] + rect["height"] / 2))


def unique(rows, label):
    matches = [row for row in rows if row.get("AXLabel") == label and frame(row)]
    if len(matches) != 1:
        raise AssertionError(f"Expected one visible {label!r}, got {len(matches)}")
    return matches[0]


def divider_frames(rows):
    dividers = [frame(row) for row in rows if row.get("AXLabel") == "Resize panels" and frame(row)]
    upright = [rect for rect in dividers if rect["height"] > 2 * rect["width"]]
    flat = [rect for rect in dividers if rect["width"] > 2 * rect["height"]]
    if len(upright) != 1 or len(flat) != 1:
        raise AssertionError(f"Expected one divider on each axis, got {dividers!r}")
    return upright[0], flat[0]


class Audit:
    def __init__(self, args, lane):
        self.folder = args.output / lane
        self.process = SimulatorAuditProcess(args.device, args.bundle, self.folder)
        self.client = [args.idb, "--companion", args.companion, "ui"]
        self.device = args.device

    def snapshot(self, description, wanted, absent=(), geometry=None, *, sidebar_startup=False):
        started = time.monotonic()
        deadline = started + (30 if sidebar_startup else 10)
        read_timeout = 10 if sidebar_startup else 4
        last = None
        rows = []
        witness_error = None
        while (budget := deadline - time.monotonic()) > 0:
            self.process.require_running()
            try:
                raw = subprocess.check_output([*self.client, "describe-all", "--api", "ax"],
                                              timeout=min(read_timeout, budget))
            except subprocess.TimeoutExpired:
                if sidebar_startup:
                    print(f"TRACE: Sidebar AX startup read timed out at {time.monotonic() - started:.2f}s", flush=True)
                continue
            rows = json.loads(raw)
            labels = {row.get("AXLabel") for row in rows}
            matches = set(wanted) <= labels and labels.isdisjoint(absent)
            if sidebar_startup:
                apps = [(row.get("AXLabel"), row.get("pid")) for row in rows if row.get("type") == "Application"]
                expected = [("Compose Foundation Audit", self.process.pid)]
                print(f"TRACE: Sidebar AX startup at {time.monotonic() - started:.2f}s, "
                      f"applications={apps!r}, expected={expected!r}, elements={len(rows)}", flush=True)
                matches = matches and apps == expected
            try:
                witness = geometry(rows) if matches and geometry else ()
            except AssertionError as error:
                witness_error = error
                matches = False
                witness = ()
            if matches and witness == last:
                self.save(description, rows)
                return rows
            last = witness if matches else None
            time.sleep(0.2)
        self.save(description + "-failure", rows)
        visible = [row.get("AXLabel") for row in rows if row.get("AXLabel")]
        suffix = f"; last geometry issue: {witness_error}" if witness_error else ""
        raise AssertionError(f"{description}: wanted {wanted!r}, absent {absent!r}; observed {visible!r}{suffix}")

    def save(self, description, value):
        (self.folder / f"{description}.json").write_text(json.dumps(value, indent=2) + "\n", encoding="utf-8")

    def input(self, command, *values):
        self.process.require_running()
        subprocess.run([*self.client, command, *map(str, values)], check=True, timeout=12)

    def tap(self, rows, label):
        row = unique(rows, label)
        if row.get("enabled") is not True:
            raise AssertionError(f"Touch target {label!r} is disabled")
        self.input("tap", *center(frame(row)))

    def screenshot(self, name):
        subprocess.run(
            ["xcrun", "simctl", "io", self.device, "screenshot", str(self.folder / f"{name}.png")],
            check=True, timeout=10,
        )

    def sidebar(self):
        self.process.launch("--layout-sidebar-touch")
        trigger, action = "Open touch sidebar", "Background action"
        close, panel = "Close sidebar", "Sidebar panel witness"
        main = (trigger, action, "Background actions: 0")
        shown = (close, panel)

        def main_frames(rows):
            return tuple(center(frame(unique(rows, label))) for label in (trigger, action))

        def panel_frame(rows):
            rect = frame(unique(rows, panel))
            if rect["width"] < 150:
                raise AssertionError("Sidebar rail witness is not wide enough")
            return rect

        initial = self.snapshot("01-closed", main, absent=shown, geometry=main_frames, sidebar_startup=True)
        self.process.ready()
        self.tap(initial, trigger)
        opened = self.snapshot("02-open", shown, absent=main, geometry=panel_frame)
        self.tap(opened, close)
        closed = self.snapshot("03-close-button", main, absent=shown, geometry=main_frames)
        self.tap(closed, trigger)
        opened = self.snapshot("04-reopen", shown, absent=main, geometry=panel_frame)

        target = center(frame(unique(closed, action)))
        rail = panel_frame(opened)
        if target[0] < rail["x"] + rail["width"] + 24:
            raise AssertionError(f"Backdrop target {target!r} is too close to the panel {rail!r}")
        self.input("tap", *target)
        closed = self.snapshot("05-backdrop-dismiss", main, absent=shown, geometry=main_frames)
        if center(frame(unique(closed, action))) != target:
            raise AssertionError("Background control moved after the backdrop was dismissed")
        self.input("tap", *target)
        closed = self.snapshot("06-background-reactivated", (trigger, action, "Background actions: 1"), absent=shown,
                               geometry=main_frames)
        self.tap(closed, trigger)
        self.snapshot("07-reopen-after-backdrop", shown, absent=(trigger, action, "Background actions: 1"),
                      geometry=panel_frame)
        self.save("touch-geometry", {"backdrop_and_background": target, "rail": rail})
        self.screenshot("reopened")

    def resizable(self, direction):
        arguments = ["--layout-resizable-touch"]
        if direction == "RTL":
            arguments.append("--layout-touch-rtl")
        self.process.launch(*arguments)
        title, action = f"Nested resize {direction}", "Adjacent action"
        before = (title, action, "Resize writes: 0/0", "Adjacent actions: 0", "Split fractions: 50/25")

        def layout(rows):
            outer, inner = divider_frames(rows)
            button = frame(unique(rows, action))
            return center(outer), center(inner), center(button)

        rows = self.snapshot("01-initial", before, geometry=layout)
        outer, inner, button = layout(rows)
        offset = button[0] - outer[0] if direction == "LTR" else outer[0] - button[0]
        if not (8 <= offset <= 21 and inner[1] - button[1] >= 18):
            raise AssertionError(f"Action and inner drag must start beside the outer divider; measured {layout(rows)!r}")
        self.process.ready()
        self.tap(rows, action)
        rows = self.snapshot("02-adjacent-tap", (title, action, "Resize writes: 0/0", "Adjacent actions: 1",
                                                "Split fractions: 50/25"), geometry=layout)
        if layout(rows) != (outer, inner, button):
            raise AssertionError("Adjacent tap moved one of the dividers")

        # The touch starts inside both hit bands. Only the vertical drag may update the inner split.
        start = (button[0], inner[1])
        hit_bands = divider_frames(rows)
        if not all(rect["x"] < start[0] < rect["x"] + rect["width"]
                   and rect["y"] < start[1] < rect["y"] + rect["height"] for rect in hit_bands):
            raise AssertionError(f"Drag origin {start!r} is outside a measured divider band {hit_bands!r}")
        travel = 38
        finish = (start[0], start[1] + travel)
        self.input("swipe", *start, *finish, "--duration", "0.5", "--delta", "4")
        rows = self.snapshot("03-nested-drag", (title, action, "Resize writes: 0/1", "Adjacent actions: 1"),
                             geometry=layout)
        outer_after, inner_after, _ = layout(rows)
        fractions = [row.get("AXLabel", "") for row in rows if (row.get("AXLabel") or "").startswith("Split fractions: ")]
        expected = [f"Split fractions: 50/{value}" for value in range(41, 46)]
        if (len(fractions) != 1 or fractions[0] not in expected
                or abs(outer_after[0] - outer[0]) > 2 or abs(inner_after[0] - inner[0]) > 2
                or abs(inner_after[1] - inner[1] - travel) > 5):
            raise AssertionError(f"Inner drag may only move the inner divider, got {layout(rows)!r} and {fractions!r}")
        self.save("touch-geometry", {"tap": button, "drag_start": start, "drag_end": finish,
                                     "start_hit_bands": hit_bands,
                                     "outer_before": outer, "outer_after": outer_after,
                                     "inner_before": inner, "inner_after": inner_after, "fractions": fractions})
        self.screenshot("after-nested-drag")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--lane", choices=("sidebar", "resizable-ltr", "resizable-rtl"),
                        help="Run only the selected touch lane")
    args = parser.parse_args()
    results = {}
    for lane, check in (("sidebar", lambda audit: audit.sidebar()),
                        ("resizable-ltr", lambda audit: audit.resizable("LTR")),
                        ("resizable-rtl", lambda audit: audit.resizable("RTL"))):
        if args.lane is not None and args.lane != lane:
            continue
        audit = Audit(args, lane)
        try:
            check(audit)
        except (AssertionError, KeyError, OSError, ValueError, subprocess.SubprocessError) as error:
            results[lane] = {"status": "FAIL", "detail": str(error)}
            print(f"FAIL: {lane}: {error}", flush=True)
            audit.process.capture_failure()
            try:
                audit.screenshot("failure")
            except (OSError, subprocess.SubprocessError):
                pass
        else:
            results[lane] = {"status": "PASS"}
            print(f"PASS: {lane} real simulator touch", flush=True)
    (args.output / "results.json").write_text(json.dumps({
        "scope": "Native iPhone touch",
        "full_keyboard_access": "not exercised",
        "voiceover": "not exercised",
        "cases": results,
    }, indent=2) + "\n", encoding="utf-8")
    return any(result["status"] != "PASS" for result in results.values())


if __name__ == "__main__":
    raise SystemExit(main())
