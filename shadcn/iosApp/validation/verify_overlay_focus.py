"""Verify Dialog and Sheet interaction using native HID on the iOS simulator."""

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
    parser.add_argument("--nova-dialog-touch", type=Path, metavar="ARTIFACT_DIRECTORY")
    args = parser.parse_args()
    client = [args.idb, "--companion", args.companion]

    def read_rows():
        return json.loads(subprocess.check_output([*client, "ui", "describe-all", "--api", "ax"], timeout=10))

    if args.nova_dialog_touch is not None:
        verify_nova_dialog_touch(args, client, read_rows)
        return

    def labels():
        return {row["AXLabel"] for row in read_rows() if row.get("AXLabel")}

    def expect(*wanted):
        actual = labels()
        assert set(wanted) <= actual, f"Expected {wanted}, got {actual}"

    def key(code):
        subprocess.run([*client, "ui", "key", str(code), "--duration", "0.14"], check=True, timeout=10)
        time.sleep(0.65)

    subprocess.run(
        ["xcrun", "simctl", "launch", "--terminate-running-process", args.device, args.bundle,
         "--overlay-focus", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
        check=True,
        timeout=15,
    )
    time.sleep(1)
    expect("Open dialog", "Open sheet")

    for _ in range(2):
        key(43)  # Tab
        key(44)  # Space
        if "Audit dialog" in labels():
            break
    expect("Audit dialog", "Close")
    key(40)  # Return activates the initially focused close button.
    expect("Dialog dismissals: 1", "Open dialog")
    key(44)  # Reopen from restored trigger focus.
    expect("Audit dialog")
    key(41)  # Escape
    expect("Dialog dismissals: 2")

    key(43)
    key(44)
    expect("Audit sheet", "Done")
    key(40)
    expect("Sheet dismissals: 1", "Open sheet")
    key(44)
    expect("Audit sheet")
    key(41)
    expect("Sheet dismissals: 2")
    print("PASS: Dialog and Sheet initial close focus, native Escape, and trigger focus restoration")


def verify_nova_dialog_touch(args, client, read_rows):
    output = args.nova_dialog_touch
    output.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        ["xcrun", "simctl", "launch", "--terminate-running-process", args.device, args.bundle,
         "--nova-dialog-touch", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
        check=True, timeout=30,
    )

    def expect(step, *required, absent=()):
        deadline = time.monotonic() + 18
        rows = []
        elements = {}
        while time.monotonic() < deadline:
            try:
                rows = read_rows()
                elements = {row["AXLabel"]: row for row in rows if row.get("AXLabel")}
                if set(required) <= elements.keys() and set(absent).isdisjoint(elements):
                    break
            except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
                pass
            time.sleep(0.25)
        (output / f"{step}.json").write_text(json.dumps(rows, indent=2), encoding="utf-8")
        print(f"{step}: {tuple(elements)}", flush=True)
        assert set(required) <= elements.keys() and set(absent).isdisjoint(elements), (
            f"{step}: expected {required}, absent {absent}, got {tuple(elements)}"
        )
        return elements

    def center(row):
        frame = row["frame"]
        return (round(frame["x"] + frame["width"] / 2), round(frame["y"] + frame["height"] / 2))

    def tap(point):
        subprocess.run([*client, "ui", "tap", *map(str, point)], check=True, timeout=10)
        time.sleep(0.3)

    opener, background = "Open Nova dialog", "Background action"
    panel = ("Nova dialog", "Nova dialog content", "Close")

    def closed(step, opens, dismissals, actions):
        return expect(step, opener, background, f"Dialog opens: {opens}", f"Dialog dismissals: {dismissals}",
                      f"Background actions: {actions}", absent=panel)

    initial = closed("01-initial", 0, 0, 0)
    opener_point = center(initial[opener])
    background_point = center(initial[background])
    tap(opener_point)
    expect("02-first-tap-opened", *panel, absent=(opener, background))
    tap(background_point)  # Same point as the host action. While open, the backdrop owns that touch.
    closed("03-backdrop-dismissed-without-host-action", 1, 1, 0)
    tap(background_point)
    closed("04-background-touch-restored", 1, 1, 1)
    tap(opener_point)
    reopened = expect("05-direct-touch-reopened", *panel, absent=(opener, background))
    tap(center(reopened["Close"]))
    closed("06-panel-close-dismissed", 2, 2, 1)
    tap(background_point)
    closed("07-background-touch-restored-again", 2, 2, 2)
    print("PASS: iOS Nova Dialog opens by touch, backdrop and Close dismiss once, and host touches resume")


if __name__ == "__main__":
    main()
