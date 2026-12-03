"""Verify controlled Questionnaire reset and horizontal Stepper overflow using iPhone HID."""

import argparse
import json
import subprocess
import time


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for field in ("device", "bundle", "idb", "companion"):
        parser.add_argument(f"--{field}", required=True)
    args = parser.parse_args()
    client = [args.idb, "--companion", args.companion, "ui"]

    def elements(*, starting=False):
        result = subprocess.run([*client, "describe-all", "--api", "ax"],
                                capture_output=True, text=True, timeout=10)
        if result.returncode:
            output = result.stderr + result.stdout
            if starting and "accessibility service named no frontmost application" in output:
                return {}
            raise RuntimeError(f"Simulator accessibility query failed: {output.strip()}")
        return {row["AXLabel"]: row for row in json.loads(result.stdout) if row.get("AXLabel")}

    def wait_for(description, ready, *, starting=False):
        deadline = time.monotonic() + (15 if starting else 8)
        while True:
            rows = elements(starting=starting)
            if ready(rows):
                return rows
            if time.monotonic() >= deadline:
                raise AssertionError(f"{description}; observed labels: {tuple(rows)}")
            time.sleep(0.12)

    def expect(*labels, absent=(), starting=False):
        return wait_for(f"Expected {labels} and absence of {absent}",
                        lambda rows: set(labels) <= rows.keys() and not rows.keys() & set(absent),
                        starting=starting)

    def launch(*flags):
        subprocess.run(["xcrun", "simctl", "launch", "--terminate-running-process", args.device, args.bundle,
                        "-AppleLanguages", "(en)", "-AppleLocale", "en_US", *flags], check=True, timeout=30)

    def send(*command):
        subprocess.run([*client, *map(str, command)], check=True, timeout=15)
        time.sleep(0.18)

    def center(row, axis):
        frame = row["frame"]
        return round(frame[axis] + frame["width" if axis == "x" else "height"] / 2)

    def is_button(row):
        return (row.get("AXRole") in ("AXButton", "Button")
                or row.get("type") in ("AXButton", "Button")
                or "Button" in (row.get("traits") or []))

    def tap(row):
        assert row["frame"]["width"] > 0 and row["frame"]["height"] > 0, row
        send("tap", center(row, "x"), center(row, "y"))

    def tap_button(label):
        row = expect(label)[label]
        assert is_button(row) and row.get("enabled") is True, row
        tap(row)

    def verify_questionnaire():
        field = "Another agent feature"
        error = "An answer is required"
        first = "What should the agent build next?"
        launch("--questionnaire-reset")
        expect(first, field, "Answers: 0", absent=(error,), starting=True)

        tap_button("Next")
        expect(error, "Answers: 0")
        tap(expect(field)[field])
        send("text", "Custom direction")
        rows = expect(field, "Answers: 1", absent=(error,))
        assert rows[field].get("AXValue") == "Custom direction", rows[field]

        tap_button("Approval checkpoints")
        rows = expect(field, "Approval checkpoints", "Answers: 1", absent=(error,))
        choice = rows["Approval checkpoints"]
        assert (choice.get("selected") is True or choice.get("AXSelected") is True
                or "Selected" in (choice.get("traits") or [])), choice
        assert rows[field].get("AXValue") == "Custom direction", rows[field]
        tap_button("Next")
        expect("What should every progress update include?", "Answers: 1")

        # This button clears the controlled bindings without relaunching or replacing the view.
        tap_button("Reset questionnaire")
        rows = expect(first, field, "Answers: 0", absent=(error, "Answers: 1"))
        assert rows[field].get("AXValue") in (None, "", "Describe another feature…"), rows[field]
        tap_button("Next")
        expect(error, "Answers: 0")
        print("PASS: Questionnaire clears the prior draft and validation on an external reset, then validates anew")

    def verify_stepper(rtl):
        launch("--stepper-overflow", *(("--stepper-rtl",) if rtl else ()))
        initial = "Selected step: 1, activations: 0"
        calibrated = "Selected step: 1, activations: 1"
        final = "Selected step: 10, activations: 2"
        rows = expect("Step 1", initial, starting=True)
        first = rows["Step 1"]
        midpoint, y = center(rows[initial], "x"), center(first, "y")
        direction = 1 if rtl else -1

        def fully_visible(row):
            if row is None or not row.get("frame"):
                return False
            frame = row["frame"]
            # The fixture bounds are 300 logical points, centered on its selection status.
            return (frame["width"] > 0 and frame["height"] > 0
                    and midpoint - 151 <= frame["x"] and frame["x"] + frame["width"] <= midpoint + 151)

        assert fully_visible(first) and is_button(first) and first.get("enabled") is True, first
        assert not fully_visible(rows.get("Step 10")), rows.get("Step 10")
        tap(first)
        expect(calibrated, absent=(initial,))

        send("swipe", midpoint - direction * 110, y, midpoint + direction * 110, y,
             "--duration", "0.55", "--delta", 4)
        rows = wait_for("Swipe must reveal the last step without activating an item",
                        lambda rows: calibrated in rows and fully_visible(rows.get("Step 10")))
        last = rows["Step 10"]
        assert is_button(last) and last.get("enabled") is True, last
        tap(last)
        rows = expect(final, absent=(calibrated,))

        if not fully_visible(rows.get("Step 5")):
            send("swipe", midpoint + direction * 40, y, midpoint - direction * 40, y,
                 "--duration", "0.55", "--delta", 4)
            rows = wait_for("Reverse swipe must reveal the disabled step",
                            lambda rows: final in rows and fully_visible(rows.get("Step 5")))

        disabled = rows["Step 5"]
        assert is_button(disabled) and disabled.get("enabled") is False, disabled
        tap(disabled)
        deadline = time.monotonic() + 0.45
        while True:
            rows = elements()
            assert final in rows and fully_visible(rows.get("Step 5")), tuple(rows)
            if time.monotonic() >= deadline:
                break
            time.sleep(0.12)
        print(f"PASS: Stepper scrolls to its last action and ignores the disabled step in {'RTL' if rtl else 'LTR'}")

    failures = []
    for name, check in (("questionnaire", verify_questionnaire),
                        ("stepper-ltr", lambda: verify_stepper(False)),
                        ("stepper-rtl", lambda: verify_stepper(True))):
        try:
            check()
        except (AssertionError, OSError, ValueError, RuntimeError, KeyError, subprocess.SubprocessError) as error:
            print(f"FAIL {name}: {error}", flush=True)
            failures.append(name)
    if failures:
        raise SystemExit("Native boundary checks without proof: " + ", ".join(failures))


if __name__ == "__main__":
    main()
