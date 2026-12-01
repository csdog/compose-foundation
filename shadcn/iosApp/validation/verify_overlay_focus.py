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
    args = parser.parse_args()
    client = [args.idb, "--companion", args.companion]

    def elements(timeout):
        rows = json.loads(
            subprocess.check_output([*client, "ui", "describe-all", "--api", "ax"], timeout=timeout)
        )
        return {row["AXLabel"]: row for row in rows if row.get("AXLabel")}

    def expect(*wanted, absent=(), timeout=12):
        deadline = time.monotonic() + timeout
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
        subprocess.run([*client, "ui", "tap", str(x), str(y)], check=True, timeout=10)
        time.sleep(0.65)

    def launch():
        # A fresh simulator can return an empty accessibility tree while SpringBoard
        # hands over to the audit app. Keep the longer wait scoped to startup.
        subprocess.run(
            ["xcrun", "simctl", "launch", "--terminate-running-process", args.device, args.bundle,
             "--overlay-focus", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
            check=True,
            timeout=45,
        )
        expect("Open dialog", "Open sheet", "Open sheet by touch", timeout=40)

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
