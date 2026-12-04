"""Exercise Popover focus across windows on the iOS simulator."""

import argparse
import json
from pathlib import Path
import subprocess
import time

from simulator_ax_startup import wait_for_initial_ax


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    parser.add_argument("--device")
    parser.add_argument("--bundle")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--trigger-touch", action="store_true", help="Exercise the public trigger with touch and Escape.")
    mode.add_argument("--trigger-space", action="store_true", help="Use a simulator with Full Keyboard Access enabled.")
    parser.add_argument("--initial-ax-warmup", action="store_true", help="Wait once for the touch fixture after launch")
    parser.add_argument("--ax-output", type=Path, help="Save known PopoverTrigger touch AX states")
    args = parser.parse_args()
    if (args.trigger_touch or args.trigger_space) and not (args.device and args.bundle):
        parser.error("Public trigger checks require --device and --bundle")
    if (args.initial_ax_warmup or args.ax_output is not None) and not args.trigger_touch:
        parser.error("--initial-ax-warmup and --ax-output require --trigger-touch")
    client = [args.idb, "--companion", args.companion, "ui"]

    def snapshot(timeout):
        raw = subprocess.check_output([*client, "describe-all", "--api", "ax"], timeout=timeout)
        return raw, {row["AXLabel"]: row for row in json.loads(raw) if row.get("AXLabel")}

    def save_ax(stage, raw):
        if stage is not None and args.ax_output is not None:
            args.ax_output.mkdir(parents=True, exist_ok=True)
            (args.ax_output / f"{stage}.ax.json").write_bytes(raw)

    def expect(*present, absent=(), ax_stage=None):
        deadline = time.monotonic() + 4
        while True:
            raw, rows = snapshot(10)
            if set(present) <= rows.keys() and not rows.keys() & absent:
                save_ax(ax_stage, raw)
                return rows
            if time.monotonic() >= deadline:
                save_ax(ax_stage, raw)
                raise AssertionError(f"Expected {present} and absent {absent}, got {tuple(rows)}")
            time.sleep(0.12)

    def send(*command):
        subprocess.run([*client, *map(str, command)], check=True, timeout=10)
        time.sleep(0.30)

    def tap(label):
        frame = expect(label)[label]["frame"]
        x = round(frame["x"] + frame["width"] / 2)
        y = round(frame["y"] + frame["height"] / 2)
        send("tap", x, y)

    def key(code):
        send("key", code, "--duration", 0.14)

    def opened(stage=None):
        expect("Popover content", "Close popover", "Panel focused", absent=("Open popover",), ax_stage=stage)

    def closed(count):
        expect("Open popover", f"Popover dismissals: {count}", "Trigger focused", absent=("Popover content",))

    def reopen():
        key(19)  # P is handled only by the focused fixture trigger.
        opened()

    def launch_trigger(flag):
        subprocess.run([
            "xcrun", "simctl", "launch", "--terminate-running-process", args.device, args.bundle,
            "--popover-focus", flag, "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ], check=True, timeout=30)
        if args.initial_ax_warmup:
            return wait_for_initial_ax(
                snapshot,
                lambda state: {"Open popover", "Popover dismissals: 0"} <= state[1].keys(),
                "PopoverTrigger touch",
            )
        deadline = time.monotonic() + 20
        while True:
            try:
                return expect("Open popover", "Popover dismissals: 0")
            except (AssertionError, subprocess.CalledProcessError):
                if time.monotonic() >= deadline:
                    raise
                time.sleep(0.3)

    def slot_closed(count, initial=None):
        if initial is None:
            rows = expect("Open popover", f"Popover dismissals: {count}", absent=("Popover content", "Close popover"),
                          ax_stage=f"closed-{count}")
        else:
            raw, rows = initial
            save_ax("closed-0", raw)
            assert {"Popover content", "Close popover"}.isdisjoint(rows), "Popover is already open on initial launch"
        assert rows["Open popover"].get("AXValue") == "Collapsed", "The native trigger must report its state"

    if args.trigger_touch or args.trigger_space:
        if args.trigger_space:
            launch_trigger("--popover-stock-trigger")
            key(43)  # Tab
            key(44)  # Space dispatches the stock Button action.
            opened()
            key(41)
            expect("Open popover", "Popover dismissals: 1", absent=("Popover content",))
            print("PASS: stock Button activated the same Popover with hardware Tab and Space")

        initial = launch_trigger("--popover-trigger")
        slot_closed(0, initial if args.initial_ax_warmup else None)
        if args.trigger_space:
            key(43)
            key(44)
        else:
            tap("Open popover")
        opened("opened-by-trigger")
        key(41)
        slot_closed(1)
        if args.trigger_space:
            key(44)  # Prove restoration to the trigger without tabbing or tapping.
        else:
            tap("Open popover")
        opened("reopened-by-trigger")
        tap("Close popover")
        slot_closed(2)
        print(f"PASS: PopoverTrigger opens and reopens by {'hardware Space' if args.trigger_space else 'touch'}, "
              "closes on Escape and button touch, and reports the collapsed state")
        return

    expect("Open popover", "Popover dismissals: 0")
    tap("Open popover")
    opened()
    key(40)  # Return reaches the focused control in the overlay window.
    closed(1)
    reopen()
    key(41)  # Escape
    closed(2)
    reopen()
    send("tap", 12, 650)  # Outside the anchored panel.
    closed(3)
    reopen()
    tap("Close popover")
    closed(4)
    print("PASS: panel focus, Return, Escape, outside touch, button touch, and trigger focus")


if __name__ == "__main__":
    main()
