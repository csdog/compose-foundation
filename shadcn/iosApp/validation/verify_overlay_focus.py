"""Verify touch opening and hardware-key dismissal on the iOS simulator."""

import argparse
from functools import partial
import json
import subprocess
import time


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    parser.add_argument("--sheet-no-close", action="store_true")
    parser.add_argument("--verify-keyboard-focus", action="store_true",
                        help="Check keyboard reopening with Full Keyboard Access on iOS 17 or later")
    args = parser.parse_args()
    if args.verify_keyboard_focus and not args.sheet_no_close:
        parser.error("--verify-keyboard-focus requires --sheet-no-close")
    client = [args.idb, "--companion", args.companion]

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

    def tap_frame(frame):
        x = round(frame["x"] + frame["width"] / 2)
        y = round(frame["y"] + frame["height"] / 2)
        subprocess.run([*client, "ui", "tap", str(x), str(y)], check=True, timeout=10)
        time.sleep(0.65)

    def tap(label):
        tap_frame(expect(label)[label]["frame"])

    def launch(fixture="--overlay-focus", *options):
        subprocess.run(
            ["xcrun", "simctl", "launch", "--terminate-running-process", args.device, args.bundle,
             fixture, *options, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
            check=True,
            timeout=15,
        )

    def sheet_no_close():
        launch("--sheet-no-close-focus", *(["--verify-keyboard-focus"] if args.verify_keyboard_focus else []))
        title = "No Close Button"
        description = "This sheet doesn't have a close button in the top-right corner. Click outside to close."
        close_controls = ("Close", "Done")
        host = expect("Open Sheet", "Host", "Sheet dismissals: 0")["Host"]["frame"]

        def shown():
            expect(title, description, absent=("Open Sheet", "Host", *close_controls))

        def closed(count):
            focus = ("Trigger focused",) if args.verify_keyboard_focus else ()
            expect("Open Sheet", f"Sheet dismissals: {count}", "Background activations: 0", *focus,
                   absent=(title, description, *close_controls))

        def reopen():
            if args.verify_keyboard_focus:
                key(7)  # D, handled only by the focused fixture trigger.
            else:
                tap("Open Sheet")
            shown()

        tap("Open Sheet")
        shown()
        key(40)  # Return must not invoke an invisible default button.
        shown()
        key(41)  # Escape
        closed(1)
        reopen()
        tap_frame(host)
        closed(2)
        reopen()
        key(41)
        closed(3)
        print("PASS: Sheet without a close button retains Escape and backdrop dismissal", flush=True)

    if args.sheet_no_close:
        sheet_no_close()
        return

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

    # SheetTrigger Space activation uses the separate Full Keyboard Access audit.
    cases = [("SheetTrigger tap to open and Done tap to dismiss", sheet_trigger)]
    for trigger, title, close in (("Sheet", "Audit sheet", "Done"), ("Dialog", "Audit dialog", "Close")):
        for key_name, key_code in (("Return", 40), ("Escape", 41)):
            cases.append((
                f"{trigger} {key_name} dismissal after touch opening",
                partial(dismiss, trigger, title, close, key_code),
            ))
    failures = []
    for label, check in cases:
        try:
            launch()
            expect("Open dialog", "Open sheet", "Open sheet by touch")
            check()
        except (AssertionError, KeyError, subprocess.SubprocessError) as error:
            failures.append(f"{label}: {error}")
            print(f"FAIL: {failures[-1]}", flush=True)
        else:
            print(f"PASS: {label}", flush=True)
    if failures:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
