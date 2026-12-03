"""Verify touch opening and hardware-key dismissal on the iOS simulator."""

import argparse
from functools import partial
import json
from pathlib import Path
import subprocess
import time

from simulator_audit_process import SimulatorAuditProcess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    parser.add_argument("--slots", action="store_true", help="exercise the Dialog and Popover slot APIs")
    parser.add_argument("--slot-case", choices=("dialog-system",), help="run only the named slot case")
    parser.add_argument("--compare-popover-roots", action="store_true", help="also mount the Popover without a Dialog modifier")
    parser.add_argument("--output", type=Path, help="keep simulator evidence for each slot scenario")
    args = parser.parse_args()
    if args.slots and args.output is None:
        parser.error("--slots requires --output")
    if args.compare_popover_roots and not args.slots:
        parser.error("--compare-popover-roots requires --slots")
    if args.slot_case and (not args.slots or args.compare_popover_roots):
        parser.error("--slot-case requires --slots and cannot be combined with --compare-popover-roots")
    client = [args.idb, "--companion", args.companion]
    process = None

    def system_dialog_is_foreground():
        try:
            lines = (process.output / "app-stdout.log").read_text(errors="replace").splitlines()
        except FileNotFoundError:
            return False
        prefix = f"SYSTEM_DIALOG_FOREGROUND: {process.pid} "
        return next((line == prefix + "active" for line in reversed(lines) if line.startswith(prefix)), False)

    def expect(*wanted, absent=(), system_dialog_startup=False):
        normal_deadline = time.monotonic() + 12
        deadline = normal_deadline
        extending_for_transport = False
        actual = {}
        while (remaining := deadline - time.monotonic()) > 0:
            if process is not None:
                process.require_running()
            try:
                timeout = min(10 if extending_for_transport else 5, remaining)
                rows = json.loads(subprocess.check_output(
                    [*client, "ui", "describe-all", "--api", "ax"],
                    stderr=subprocess.PIPE if system_dialog_startup else None, timeout=timeout,
                ))
            except subprocess.TimeoutExpired:
                rows = []
            except subprocess.CalledProcessError as error:
                if not system_dialog_startup or b"CancellationError" not in (error.stderr or b""):
                    if error.stderr:
                        print(error.stderr.decode(errors="replace"), flush=True)
                    raise
                rows = []
            if process is not None:
                process.require_running()
            if rows:
                actual = {row["AXLabel"]: row for row in rows if row.get("AXLabel")}
                if set(wanted) <= actual.keys() and set(absent).isdisjoint(actual):
                    return actual
                # With a readable tree, evaluate the ordinary content deadline.
                system_dialog_startup = False
                extending_for_transport = False
                deadline = normal_deadline
            elif system_dialog_startup:
                if system_dialog_is_foreground():
                    if not extending_for_transport:
                        print("System Dialog is foreground. Waiting for the initial accessibility response.", flush=True)
                        extending_for_transport = True
                        deadline = normal_deadline + 18
                else:
                    extending_for_transport = False
                    deadline = normal_deadline
            time.sleep(0.25)
        raise AssertionError(f"Expected {wanted} and absent {absent}, got {tuple(actual)}")

    def key(code):
        subprocess.run([*client, "ui", "key", str(code), "--duration", "0.14"], check=True, timeout=10)
        time.sleep(0.65)

    def tap(label):
        frame = expect(label)[label]["frame"]
        x = round(frame["x"] + frame["width"] / 2)
        y = round(frame["y"] + frame["height"] / 2)
        subprocess.run([*client, "ui", "tap", str(x), str(y)], check=True, timeout=10)
        time.sleep(0.65)

    def launch(*arguments):
        if process is not None:
            process.launch(*arguments)
            return
        subprocess.run(
            ["xcrun", "simctl", "launch", "--terminate-running-process", args.device, args.bundle,
             *arguments, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
            check=True,
            timeout=15,
        )

    def dialog_slots(centered):
        switches = ["--centered-dialog-slots" if centered else "--trace-system-dialog-foreground"]
        launch("--overlay-slots", *switches)
        trigger, title, done = "Open dialog slots", "Dialog slot content", "Done with dialog slots"
        expect(trigger, "Dialog slot dismissals: 0", system_dialog_startup=not centered)
        process.ready()
        tap(trigger)
        expect(title, done, "Dialog slot close requests: 0", absent=("Close", trigger))
        tap(done)
        expect(title, done, "Dialog slot close requests: 1", absent=(trigger,))
        tap(done)
        expect(trigger, "Dialog slot dismissals: 1", absent=(title, done))
        tap(trigger)
        expect(title, done, "Dialog slot close requests: 2", absent=(trigger,))

    def popover_slots(standalone=False):
        launch("--standalone-popover-slots" if standalone else "--overlay-slots")
        trigger, title, close = "Open popover slots", "Popover slot content", "Close popover slots"
        expect(trigger, "Popover slot dismissals: 0")
        process.ready()
        tap(trigger)
        expect(title, close)
        tap(close)
        expect(trigger, "Popover slot dismissals: 1", absent=(title, close))
        tap(trigger)
        expect(title, close)

    def sheet_trigger():
        tap("Open sheet by touch")
        expect("Audit sheet", "Done")
        tap("Done")
        expect("Sheet dismissals: 1", absent=("Audit sheet", "Done"))

    def dismiss(trigger, title, close, key_code):
        tap(f"Open {trigger.lower()}")
        expect(title, close)
        key(key_code)
        expect(f"{trigger} dismissals: 1", f"Trigger focus: {trigger}", absent=(title, close))

    if args.slots:
        cases = [
            ("System Dialog slots veto a touch dismissal, then close and reopen", partial(dialog_slots, False), "dialog-system"),
            ("Centered Dialog slots veto a touch dismissal, then close and reopen", partial(dialog_slots, True), "dialog-centered"),
            ("PopoverTrigger opens, dismisses, and reopens by touch", popover_slots, "popover"),
        ]
        if args.slot_case:
            cases = [case for case in cases if case[2] == args.slot_case]
        elif args.compare_popover_roots:
            cases.append(("PopoverTrigger opens in a standalone root without mounting Dialog",
                          partial(popover_slots, True), "popover-standalone"))
    else:
        # SheetTrigger Space activation uses the separate Full Keyboard Access audit.
        cases = [("SheetTrigger tap to open and Done tap to dismiss", sheet_trigger, None)]
        for trigger, title, close in (("Sheet", "Audit sheet", "Done"), ("Dialog", "Audit dialog", "Close")):
            for key_name, key_code in (("Return", 40), ("Escape", 41)):
                cases.append((
                    f"{trigger} {key_name} dismissal after touch opening",
                    partial(dismiss, trigger, title, close, key_code),
                    None,
                ))
    failures = []
    for label, check, scenario in cases:
        if scenario is not None:
            process = SimulatorAuditProcess(args.device, args.bundle, args.output / scenario)
        try:
            if not args.slots:
                launch("--overlay-focus")
                expect("Open dialog", "Open sheet", "Open sheet by touch")
            check()
        except (AssertionError, KeyError, subprocess.SubprocessError) as error:
            failures.append(f"{label}: {error}")
            print(f"FAIL: {failures[-1]}", flush=True)
            if process is not None:
                process.capture_failure()
        else:
            print(f"PASS: {label}", flush=True)
    if failures:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
