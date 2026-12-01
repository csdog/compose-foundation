"""Verify Dialog and Sheet focus using hardware keys on the iOS simulator."""

import argparse
import json
from pathlib import Path
import subprocess
import time


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    args = parser.parse_args()
    client = [args.idb, "--companion", args.companion]

    def elements():
        rows = json.loads(
            subprocess.check_output([*client, "ui", "describe-all", "--api", "ax"], timeout=10)
        )
        return {row["AXLabel"]: row for row in rows if row.get("AXLabel")}

    def expect(*wanted):
        deadline = time.monotonic() + 8
        while True:
            actual = elements()
            if set(wanted) <= actual.keys():
                return actual
            if time.monotonic() >= deadline:
                raise AssertionError(f"Expected {wanted}, got {tuple(actual)}")
            time.sleep(0.25)

    def key(code):
        subprocess.run([*client, "ui", "key", str(code), "--duration", "0.14"], check=True, timeout=10)
        time.sleep(0.65)

    def tap(label):
        frame = expect(label)[label]["frame"]
        x = round(frame["x"] + frame["width"] / 2)
        y = round(frame["y"] + frame["height"] / 2)
        subprocess.run([*client, "ui", "tap", str(x), str(y)], check=True, timeout=10)
        time.sleep(0.65)

    def launch(observe_keys=False):
        arguments = ["--overlay-focus", "--overlay-focus-trace", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if observe_keys:
            arguments.append("--overlay-observe-activation")
        subprocess.run(
            ["xcrun", "simctl", "launch", "--terminate-running-process", args.device, args.bundle,
             *arguments],
            check=True,
            timeout=15,
        )
        expect("Open dialog", "Open sheet", "Open sheet by touch")

    def trace(label):
        try:
            container = subprocess.check_output(
                ["xcrun", "simctl", "get_app_container", args.device, args.bundle, "data"],
                text=True,
                timeout=10,
            ).strip()
            events = (Path(container) / "Documents/overlay-focus-trace.json").read_text()
        except (OSError, subprocess.SubprocessError) as error:
            print(f"TRACE {label}: unavailable: {error}", flush=True)
        else:
            print(f"TRACE {label}: {events}", flush=True)

    def sheet_trigger():
        tap("Open sheet by touch")
        expect("Audit sheet", "Done")
        tap("Done")
        expect("Sheet dismissals: 1")

    def restored_focus(trigger, title, close):
        tap(f"Open {trigger.lower()}")
        expect(title, close)
        key(40)  # Return should activate the initial focus on the close button.
        expect(f"{trigger} dismissals: 1", f"Trigger focus: {trigger}")
        key(44)  # Space must reopen from the restored trigger focus.
        try:
            expect(title, close)
        except AssertionError:
            key(40)  # Compare Return on the same restored focus without a new tap.
            if title in elements():
                print(f"DIAGNOSTIC: {trigger} reopened on Return after Space failed", flush=True)
            else:
                print(f"DIAGNOSTIC: {trigger} did not reopen on Return either", flush=True)
            raise
    def escape(trigger, title, close):
        tap(f"Open {trigger.lower()}")
        expect(title, close)
        key(41)
        expect(f"{trigger} dismissals: 1", f"Trigger focus: {trigger}")

    def cold_dialog():
        for _ in range(2):
            key(43)  # Tab
            key(44)  # Space
            if "Audit dialog" in elements():
                break
        expect("Audit dialog", "Close")

    cases = (
        ("SheetTrigger tap to open and Done tap to dismiss", sheet_trigger, False),
        ("Sheet reopens on Space without activation observer", lambda: restored_focus("Sheet", "Audit sheet", "Done"), False),
        ("Dialog reopens on Space without activation observer", lambda: restored_focus("Dialog", "Audit dialog", "Close"), False),
        ("Sheet reopens on Space with activation observer", lambda: restored_focus("Sheet", "Audit sheet", "Done"), True),
        ("Sheet Escape after touch opening", lambda: escape("Sheet", "Audit sheet", "Done"), False),
        ("Dialog Escape after touch opening", lambda: escape("Dialog", "Audit dialog", "Close"), False),
        ("Dialog cold Tab and Space without activation observer", cold_dialog, False),
    )
    failures = []
    for label, check, observe_keys in cases:
        try:
            launch(observe_keys)
            check()
        except (AssertionError, KeyError, subprocess.SubprocessError) as error:
            failures.append(f"{label}: {error}")
            print(f"FAIL: {failures[-1]}", flush=True)
        else:
            print(f"PASS: {label}", flush=True)
        finally:
            trace(label)
    if failures:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
