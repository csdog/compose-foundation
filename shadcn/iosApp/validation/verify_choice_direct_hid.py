"""Send simulator HID through the grouped Combobox fixture without AX queries."""

import argparse
import os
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

    container = subprocess.check_output(
        ["xcrun", "simctl", "get_app_container", args.device, args.bundle, "data"],
        text=True,
        timeout=10,
    ).strip()
    trace = Path(container, "Documents", "choice-key-events.log")
    client = [args.idb, "--companion", args.companion, "ui"]

    def read_trace():
        return trace.read_text().splitlines() if trace.exists() else []

    def wait_for(prefix, start=0):
        deadline = time.monotonic() + 8
        while time.monotonic() < deadline:
            for line in read_trace()[start:]:
                if line.startswith(prefix):
                    return line.removeprefix(prefix)
            time.sleep(0.1)
        raise AssertionError(f"Expected {prefix!r} after line {start}; tail: {read_trace()[-15:]!r}")

    def send(*command):
        subprocess.run([*client, *command], check=True, timeout=10)
        time.sleep(0.18)

    def coordinates(entry):
        return tuple(str(round(float(value))) for value in entry.split(","))

    def open_picker():
        start = len(read_trace())
        send("tap", x, y)
        field_center = wait_for("search center=", start)
        if os.environ.get("CHOICE_HID_REQUIRE_AUTO_FOCUS") != "1":
            send("tap", *coordinates(field_center))
        wait_for("search editing began", start)

    coords = wait_for("fixture trigger center=")
    x, y = coordinates(coords)
    open_picker()
    start = len(read_trace())
    send("key", "81")  # Down to Apple.
    send("key", "81")  # Down past disabled Apricot to Carrot.
    send("key", "40")  # Return.
    assert wait_for("fixture single choice=", start) == "Carrot", read_trace()
    wait_for("search attached=false", start)

    open_picker()
    start = len(read_trace())
    send("key", "82")  # Up to the last enabled row.
    send("key", "41")  # Escape.
    wait_for("search attached=false", start)
    assert not any(line.startswith("fixture single choice=") for line in read_trace()[start:]), read_trace()
    print("PASS: Direct HID skips disabled Combobox choices, selects Carrot, and Escape only dismisses.")

    if os.environ.get("CHOICE_IME_AUDIT") == "1":
        from verify_choice_ime import main as verify_ime

        verify_ime()



if __name__ == "__main__":
    main()
