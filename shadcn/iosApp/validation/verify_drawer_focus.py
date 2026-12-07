"""Verify Drawer focus or touch slots on an iOS simulator."""

import argparse
import json
from pathlib import Path
import subprocess
import time

from simulator_audit_process import SimulatorAuditProcess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    parser.add_argument("--touch-slots", action="store_true", help="Verify the --drawer-slots fixture by touch")
    parser.add_argument("--device")
    parser.add_argument("--bundle")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    if args.touch_slots and not (args.device and args.bundle and args.output):
        parser.error("--touch-slots requires --device, --bundle, and --output")
    client = [args.idb, "--companion", args.companion, "ui"]
    process = SimulatorAuditProcess(args.device, args.bundle, args.output / "drawer") if args.touch_slots else None

    def expect(*present, absent=(), stable_target=None, timeout=4):
        deadline = time.monotonic() + timeout
        last_frame = None
        while True:
            if process is not None:
                process.require_running()
            payload = subprocess.check_output([*client, "describe-all", "--api", "ax"], timeout=10)
            if process is not None:
                process.require_running()
            rows = {row["AXLabel"]: row for row in json.loads(payload) if row.get("AXLabel")}
            if set(present) <= rows.keys() and not rows.keys() & absent:
                if stable_target is None:
                    return rows
                frame = rows[stable_target]["frame"]
                if frame == last_frame and frame["width"] > 0 and frame["height"] > 0:
                    return rows
                last_frame = frame
            else:
                last_frame = None
            if time.monotonic() >= deadline:
                raise AssertionError(f"Expected {present} and absent {absent}, got {tuple(rows)}")
            time.sleep(0.12)

    def send(*command):
        subprocess.run([*client, *map(str, command)], check=True, timeout=10)
        time.sleep(0.35)

    def center(row):
        frame = row["frame"]
        return round(frame["x"] + frame["width"] / 2), round(frame["y"] + frame["height"] / 2)

    if args.touch_slots:
        trigger = "Open delivery drawer"
        heading = "Pick a delivery time"
        close = "Cancel delivery"
        requests = "Drawer requests: {}"
        dismissals = "Drawer dismissals: {}"

        def open_drawer(request_count, dismissal_count):
            counters = (requests.format(request_count), dismissals.format(dismissal_count))
            rows = expect(trigger, *counters, absent=(heading, close), timeout=10)
            if request_count == 0:
                process.ready()
            send("tap", *center(rows[trigger]))
            return expect(heading, close, *counters, absent=(trigger,), stable_target=close)

        try:
            process.launch("--drawer-slots")
            rows = open_drawer(0, 0)
            send("tap", *center(rows[close]))
            rows = expect(heading, close, requests.format(1), dismissals.format(0),
                          absent=(trigger,), stable_target=close)
            send("tap", *center(rows[close]))
            open_drawer(2, 1)
        except (AssertionError, KeyError, subprocess.SubprocessError) as error:
            print(f"FAIL: Drawer touch slots: {error}", flush=True)
            process.capture_failure()
            raise SystemExit(1) from None
        print("PASS: DrawerTrigger opens by touch, DrawerClose honors the veto and dismisses once, and the trigger reopens")
        return

    def shown():
        return expect("Audit drawer", "Close", "Drawer content", absent=("Open drawer", "Background action"))

    def closed(count):
        focus = ("Trigger focused",) if count else ()
        return expect("Open drawer", f"Drawer dismissals: {count}", "Background activations: 0", *focus,
                      absent=("Audit drawer",))

    def reopen():
        send("key", 7, "--duration", 0.14)  # D is handled only by the focused fixture trigger.
        return shown()

    rows = closed(0)
    background = center(rows["Background action"])
    send("tap", *center(rows["Open drawer"]))
    shown()
    send("key", 40, "--duration", 0.14)  # Return
    closed(1)
    reopen()
    send("key", 41, "--duration", 0.14)  # Escape
    closed(2)
    reopen()
    send("tap", *background)  # Scrim absorbs the tap instead of activating the background.
    closed(3)

    rows = reopen()
    heading = rows["Audit drawer"]["frame"]
    container = next(row["frame"] for row in rows.values() if row["role"] == "AXApplication")
    x = round(container["width"] / 2)
    y = round(heading["y"] - 24)
    end = round(container["height"] - 10)
    send("swipe", x, y, x, end, "--duration", 0.35, "--delta", 4)
    closed(4)
    reopen()
    send("key", 41, "--duration", 0.14)
    closed(5)
    print("PASS: Drawer Return, Escape, scrim, drag, and trigger focus after every dismissal")


if __name__ == "__main__":
    main()
