"""Exercise the SwiftUI Questionnaire choice-or-text flow on an iOS simulator."""

import argparse
import json
import subprocess
import time


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--bundle", default="com.toutiaoyan.compose.foundation.audit")
    parser.add_argument("--idb", default="idb")
    args = parser.parse_args()
    client = [args.idb, "--companion", args.companion, "ui"]
    field = "Another agent feature"
    error = "An answer is required"

    def expect(*present, absent=()):
        deadline = time.monotonic() + 5
        while True:
            rows = json.loads(subprocess.check_output([*client, "describe-all", "--api", "ax"], timeout=10))
            elements = {row["AXLabel"]: row for row in rows if row.get("AXLabel")}
            if set(present) <= elements.keys() and not elements.keys() & absent:
                return elements
            if time.monotonic() >= deadline:
                raise AssertionError(f"Expected {present}, absent {absent}, got {tuple(elements)}")
            time.sleep(0.12)

    def send(*command):
        subprocess.run([*client, *command], check=True, timeout=10)
        time.sleep(0.18)

    def tap(label):
        frame = expect(label)[label]["frame"]
        x = round(frame["x"] + frame["width"] / 2)
        y = round(frame["y"] + frame["height"] / 2)
        send("tap", str(x), str(y))

    subprocess.run(
        ["xcrun", "simctl", "launch", "--terminate-running-process", args.device, args.bundle,
         "--questionnaire-alternative", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
        check=True,
        timeout=15,
    )
    tap("Next")
    expect(error, "Direction: none", field)
    tap(field)
    expect(error, "Direction: none")
    send("key", "44")  # Space alone does not answer a required question.
    expect(error, "Direction: none")
    send("key", "42")  # Backspace.
    send("text", "A")
    expect("Direction: text A", absent=(error,))
    send("key", "42")
    expect(error, "Direction: none")
    send("text", "Custom direction")
    expect("Direction: text Custom direction", absent=(error,))

    tap("Approval checkpoints")
    rows = expect("Direction: choice approvals", field)
    assert rows[field].get("AXValue") == "Custom direction", rows[field]
    tap("Next")
    tap("Skip")
    expect("When should work begin?")
    tap("Back")
    tap("Back")
    rows = expect("Direction: choice approvals", field)
    assert rows[field].get("AXValue") == "Custom direction", rows[field]

    tap(field)
    expect("Direction: choice approvals")
    send("text", " revised")
    expect("Direction: text Custom direction revised", absent=(error,))
    tap("Next")
    tap("Skip")
    tap("Start now")
    tap("Submit")
    expect("Saved direction: text Custom direction revised")
    print("PASS: Single-choice and freeform answers switch exclusively, preserve the draft across Back, and validate before submission.")


if __name__ == "__main__":
    main()
