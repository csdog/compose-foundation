"""Separate native iPad tap and Escape routing from the simulated hover transition."""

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
    parser.add_argument("--idb", required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()

    client = [args.idb, "--companion", args.companion, "ui"]
    query = ["xcrun", "simctl", "get_app_container", args.device, args.bundle, "data"]
    try:
        container = subprocess.check_output(query, text=True, timeout=30)
    except subprocess.TimeoutExpired:
        print("simctl get_app_container timed out; retrying the read once", flush=True)
        container = subprocess.check_output(query, text=True, timeout=30)
    container = container.strip()
    snapshot = Path(container) / "Documents" / "hover-dismiss.json"

    def expect(step, **expected):
        state = {}
        for _ in range(50):
            if snapshot.is_file():
                state = json.loads(snapshot.read_text(encoding="utf-8"))
                if all(state.get(key) == value for key, value in expected.items()):
                    break
            time.sleep(0.1)
        (args.output / f"{step}.json").write_text(json.dumps(state, indent=2), encoding="utf-8")
        print(f"{step}: {state}", flush=True)
        assert all(state.get(key) == value for key, value in expected.items()), f"{step}: expected {expected}"

    def launch():
        snapshot.unlink(missing_ok=True)
        command = ["xcrun", "simctl", "launch", "--terminate-running-process", args.device, args.bundle]
        try:
            subprocess.run(command, check=True, timeout=30)
        except subprocess.TimeoutExpired:
            # simctl can time out even though the newly launched app wrote its state.
            if snapshot.is_file():
                print("simctl launch timed out after the fixture reported readiness", flush=True)
            else:
                print("simctl launch timed out before fixture readiness; retrying once", flush=True)
                subprocess.run(command, check=True, timeout=30)
        labels = {"Parent editor", "Schedule hover", "Trigger action", "Outside control", "End hover", "Open active card"}
        for _ in range(45):
            try:
                rows = json.loads(subprocess.check_output([*client, "describe-all", "--api", "ax"], timeout=10))
                frames = {item["AXLabel"]: item["frame"] for item in rows if item.get("AXLabel") in labels}
                if labels <= frames.keys():
                    return frames
            except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
                pass
            time.sleep(0.25)
        raise AssertionError("The iPad Hover Card controls never became accessible")

    def tap(label):
        frame = frames[label]
        x = round(frame["x"] + frame["width"] / 2)
        y = round(frame["y"] + frame["height"] / 2)
        subprocess.run([*client, "tap", str(x), str(y)], check=True, timeout=10)

    def key(code):
        subprocess.run([*client, "key", str(code), "--duration", "0.14"], check=True, timeout=10)

    passive = {"presented": True, "hover": True, "cardVisible": True, "cardKey": False, "parentKey": True}
    closed = {"presented": False, "hover": False, "cardVisible": False, "cardKey": False, "parentKey": True}
    no_leave = {"simulatedLeaves": 0, "nativeLeaves": 0}

    def escape():
        tap("Parent editor")
        expect("escape-01-parent-focus", **closed, editorFocused=True)
        key(4)  # Witness that the parent text field receives hardware typing.
        expect("escape-02-parent-typing", **closed, editorText="a")
        tap("Schedule hover")
        expect("escape-03-passive", **passive, **no_leave, editorFocused=True)
        key(41)
        expect("escape-04-dismissed", **closed, **no_leave, editorFocused=True, outsideActions=0)
        key(5)
        expect("escape-05-parent-still-editing", **closed, editorFocused=True, editorText="ab")

    def outside_tap():
        tap("Schedule hover")
        expect("tap-01-passive", **passive, **no_leave)
        tap("Trigger action")
        expect("tap-02-trigger-did-not-dismiss", **passive, **no_leave, triggerActions=1)
        tap("Outside control")
        expect("tap-03-dismissed", **closed, **no_leave, outsideActions=1)

    def hover_leave():
        tap("Schedule hover")
        expect("leave-01-passive", **passive, **no_leave)
        tap("End hover")  # Inside the trigger, so the outside-tap recognizer will exclude it.
        expect("leave-02-dismissed", **closed, nativeLeaves=0, simulatedLeaves=1, outsideActions=0)

    def active():
        tap("Open active card")
        expect("active-01-card-owns-focus", presented=True, hover=False, cardVisible=True, cardKey=True, parentKey=False)
        tap("Outside control")
        expect("active-02-card-consumes-outside-tap", **closed, outsideActions=0)

    failures = []
    for case in (escape, outside_tap, hover_leave, active):
        try:
            frames = launch()
            case()
        except (AssertionError, subprocess.SubprocessError) as error:
            failures.append(case.__name__)
            print(f"FAIL: {case.__name__}: {error}", flush=True)
    if failures:
        raise SystemExit(f"iPad native cases failed: {', '.join(failures)}")
    print("PASS: iPad passive Hover Card keeps parent focus, handles Escape and outside tap, and preserves active dismissal")


if __name__ == "__main__":
    main()
