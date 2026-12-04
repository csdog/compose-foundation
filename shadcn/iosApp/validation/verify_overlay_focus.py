"""Verify touch opening and hardware-key dismissal on the iOS simulator."""

import argparse
from functools import partial
import json
from pathlib import Path
import subprocess
import time

from simulator_launch_diagnostics import (
    capture_debugger_reproduction, capture_launch, resolve_audit_container, symbolicate_sheet_launch,
)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    parser.add_argument("--dialog-touch", action="store_true",
                        help="Verify the original system and centered Dialog with simulator touch only.")
    parser.add_argument("--sheet-close-touch", action="store_true",
                        help="Verify a stock close button and SheetClose in the native system Sheet.")
    parser.add_argument("--sheet-launch-controls", action="store_true",
                        help="Use the standalone UIKit, SwiftUI .sheet and product Sheet launch fixture.")
    parser.add_argument("--launch-diagnostics", type=Path, help="Keep bounded launch evidence for each SheetClose role.")
    parser.add_argument("--sheet-launch-symbols", type=Path,
                        help="Narrow the launch controls and resolve matching .ips frames with the exact app dSYM.")
    args = parser.parse_args()
    if args.sheet_launch_controls and (
        args.launch_diagnostics is None or args.sheet_close_touch or args.dialog_touch
    ):
        parser.error("Standalone launch controls need --launch-diagnostics and their own audit bundle.")
    if args.sheet_launch_symbols and not args.sheet_launch_controls:
        parser.error("Sheet launch symbols require the standalone launch controls.")
    client = [args.idb, "--companion", args.companion]
    container = (resolve_audit_container(args.device, args.bundle, args.launch_diagnostics)
                 if args.sheet_launch_controls else None)

    def elements(timeout):
        rows = json.loads(
            subprocess.check_output([*client, "ui", "describe-all", "--api", "ax"], timeout=timeout)
        )
        return {row["AXLabel"]: row for row in rows if row.get("AXLabel")}

    def expect(*wanted, absent=()):
        deadline = time.monotonic() + 12
        actual = {}
        while (remaining := deadline - time.monotonic()) > 0:
            try:
                actual = elements(timeout=min(5, remaining))
            except subprocess.TimeoutExpired:
                continue
            if set(wanted) <= actual.keys() and set(absent).isdisjoint(actual):
                return actual
            time.sleep(0.25)
        raise AssertionError(f"Expected {wanted} and absent {absent}, got {tuple(actual)}")

    def key(code):
        subprocess.run([*client, "ui", "key", str(code), "--duration", "0.14"], check=True, timeout=10)
        time.sleep(0.65)

    def tap(label):
        frame = expect(label)[label]["frame"]
        x = round(frame["x"] + frame["width"] / 2)
        y = round(frame["y"] + frame["height"] / 2)
        tap_point(x, y)

    def tap_point(x, y):
        subprocess.run([*client, "ui", "tap", str(x), str(y)], check=True, timeout=10)
        time.sleep(0.65)

    def launch(*flags):
        subprocess.run(
            ["xcrun", "simctl", "launch", "--terminate-running-process", args.device, args.bundle,
             *(flags or ("--overlay-focus",)), "-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
            check=True,
            timeout=15,
        )
        if not flags:
            expect("Open dialog", "Open sheet", "Open sheet by touch")

    def original_system_dialog():
        launch("--dialog-touch")
        trigger = "Open system dialog"
        panel = ("Audit system dialog", "System dialog content", "Close")
        expect(trigger, "System dismissals: 0", absent=panel)
        for count in (1, 2):
            tap(trigger)
            expect(*panel, absent=(trigger,))
            tap("Close")
            expect(trigger, f"System dismissals: {count}", absent=panel)

    def centered_dialog_touch():
        launch("--dialog-touch", "--centered-dialog-touch")
        trigger = "Open centered dialog"
        panel = ("Audit centered dialog", "Done editing")
        expect(trigger, "Centered dismissals: 0", "Centered close requests: 0", absent=panel)
        tap(trigger)
        rows = expect(*panel, "Panel close requests: 0", "Panel dismissals: 0", absent=(trigger, "Close"))
        screen = next(row["frame"] for row in rows.values() if row.get("type") == "Application")
        # The centered panel preserves a 16pt side inset. Tap its backdrop halfway down the screen.
        backdrop = (round(screen["x"] + 8), round(screen["y"] + screen["height"] / 2))
        tap_point(*backdrop)
        expect(*panel, "Panel close requests: 1", "Panel dismissals: 0", absent=(trigger,))
        tap_point(*backdrop)
        expect(trigger, "Centered close requests: 2", "Centered dismissals: 1", absent=panel)
        tap(trigger)
        expect(*panel, "Panel close requests: 2", "Panel dismissals: 1", absent=(trigger,))
        tap("Done editing")
        expect(trigger, "Centered close requests: 3", "Centered dismissals: 2", absent=panel)

    def system_sheet_close_touch(stock):
        flags = ("--sheet-close-touch", *(("--stock-sheet-close",) if stock else ()))
        if args.launch_diagnostics is None:
            launch(*flags)
            verify_sheet_close_touch()
        else:
            role = "stock" if stock else "slot"
            with capture_launch(args.device, args.bundle, (*flags, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"),
                                args.launch_diagnostics / role):
                verify_sheet_close_touch()

    def verify_sheet_close_touch():
        trigger = "Open system sheet"
        close = "Close from content"
        panel = ("Audit system SheetClose", close)
        expect(trigger, "System sheet close requests: 0", "System sheet dismissals: 0", absent=panel)
        tap(trigger)
        expect(*panel, "Sheet content close requests: 0", "Sheet content dismissals: 0")
        tap(close)
        expect(*panel, "Sheet content close requests: 1", "Sheet content dismissals: 0")
        tap(close)
        expect(trigger, "System sheet close requests: 2", "System sheet dismissals: 1", absent=panel)
        tap(trigger)
        expect(*panel, "Sheet content close requests: 2", "Sheet content dismissals: 1")
        tap(close)
        expect(trigger, "System sheet close requests: 3", "System sheet dismissals: 2", absent=panel)

    def launch_flags(role):
        return (f"--sheet-launch-{role}", "-AppleLanguages", "(en)", "-AppleLocale", "en_US")

    startup_markers = {
        "uikit": "UIKit launch control ready",
        "swiftui": "SwiftUI launch control ready",
        "attachment": "Closed product Sheet attachment ready",
    }

    def sheet_launch_control(role):
        with capture_launch(args.device, args.bundle, launch_flags(role), args.launch_diagnostics / role,
                            checkpoint_role=role, container=container):
            if role in startup_markers:
                expect(startup_markers[role], absent=("Audit system SheetClose",))
            else:
                verify_sheet_close_touch()

    def diagnose_first_no_report_exit():
        for role in ("swiftui", "stock", "attachment", "contents", "trigger", "slot"):
            output = args.launch_diagnostics / role
            process_path = output / "process.json"
            if (output / "crash.json").exists() or not process_path.is_file():
                continue
            process = json.loads(process_path.read_text())
            if process.get("launchPID") is not None and process.get("auditProcessAlive") is False:
                print(f"DIAGNOSTIC: attempting one debugger relaunch of {role} after PID "
                      f"{process['launchPID']} exited without an .ips report", flush=True)
                capture_debugger_reproduction(args.device, args.bundle, launch_flags(role), output)
                break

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

    touch_only = args.dialog_touch or args.sheet_close_touch or args.sheet_launch_controls
    cases = []
    if not touch_only:
        # SheetTrigger Space activation uses the separate Full Keyboard Access audit.
        cases.append(("SheetTrigger tap to open and Done tap to dismiss", sheet_trigger))
        for trigger, title, close in (("Sheet", "Audit sheet", "Done"), ("Dialog", "Audit dialog", "Close")):
            for key_name, key_code in (("Return", 40), ("Escape", 41)):
                cases.append((
                    f"{trigger} {key_name} dismissal after touch opening",
                    partial(dismiss, trigger, title, close, key_code),
                ))
    if args.dialog_touch:
        cases.extend([
            ("Original system Dialog opens, closes, and reopens with touch", original_system_dialog),
            ("Centered Dialog rejects backdrop touch, accepts a second touch, and reopens", centered_dialog_touch),
        ])
    if args.sheet_close_touch:
        cases.extend([
            ("Stock Sheet content button honors veto and closes after reopening", partial(system_sheet_close_touch, True)),
            ("Native SheetClose honors veto and closes after reopening", partial(system_sheet_close_touch, False)),
        ])
    if args.sheet_launch_controls:
        launch_cases = {
            "uikit": "Standalone UIKit app reaches an active window",
            "swiftui": "Neutral SwiftUI root reaches an active window",
            "stock": "Standalone SwiftUI .sheet opens, vetoes and closes",
            "attachment": "Constant-false product Sheet attachment renders a closed host",
            "contents": "Product Sheet with stock trigger and close opens, vetoes and closes",
            "trigger": "Product Sheet with public trigger and stock close opens, vetoes and closes",
            "slot": "Standalone product Sheet and SheetClose open, veto and close",
        }
        roles = ("stock", "attachment", "contents") if args.sheet_launch_symbols else launch_cases
        cases.extend((launch_cases[role], partial(sheet_launch_control, role)) for role in roles)
    failures = []
    for label, check in cases:
        try:
            if not touch_only:
                launch()
            check()
        except (AssertionError, KeyError, OSError, subprocess.SubprocessError) as error:
            failures.append(f"{label}: {error}")
            print(f"FAIL: {failures[-1]}", flush=True)
        else:
            print(f"PASS: {label}", flush=True)
    if failures:
        if args.sheet_launch_controls:
            if args.sheet_launch_symbols:
                try:
                    symbolicate_sheet_launch(args.bundle, container, args.launch_diagnostics, args.sheet_launch_symbols)
                except (OSError, ValueError, subprocess.SubprocessError) as error:
                    print(f"DIAGNOSTIC: exact Sheet launch symbolication could not complete: {error}", flush=True)
            diagnose_first_no_report_exit()
        raise SystemExit(1)


if __name__ == "__main__":
    main()
