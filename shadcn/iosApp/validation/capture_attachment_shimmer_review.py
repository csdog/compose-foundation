"""Capture native Attachment snap and Shimmer return frames using the simulator HID driver."""

import argparse
import json
import os
from pathlib import Path
import subprocess
import time

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--device", required=True)
parser.add_argument("--bundle", required=True)
parser.add_argument("--idb", required=True)
parser.add_argument("--companion", required=True)
args = parser.parse_args()
output = Path(os.environ["ATTACHMENT_SHIMMER_OUTPUT"])
sim = ["xcrun", "simctl"]
client = [args.idb, "--companion", args.companion, "ui"]
subprocess.run(
    [*sim, "launch", "--terminate-running-process", args.device, args.bundle, "--attachment-shimmer-review"],
    check=True, timeout=30,
)


def wait_for(label):
    deadline = time.monotonic() + 30
    while time.monotonic() < deadline:
        query = subprocess.run([*client, "describe-all", "--api", "ax"],
                               capture_output=True, text=True, timeout=15)
        if query.returncode:
            if "accessibility service named no frontmost application" not in query.stderr:
                raise RuntimeError(query.stderr)
        else:
            for row in json.loads(query.stdout):
                if row.get("AXLabel") == label and row.get("frame"):
                    return row["frame"]
        time.sleep(0.2)
    raise AssertionError(f"Did not find {label} in the simulator")


def screen(name):
    subprocess.run([*sim, "io", args.device, "screenshot", str(output / f"{name}.png")],
                   check=True, timeout=15)


def tap_tab(x):
    # iPhone 17 Pro displays the tab labels, even when the HID AX query omits them.
    # Callers still require the destination page to appear before sampling it.
    subprocess.run(
        [*client, "tap", str(x), "836"],
        check=True, timeout=15,
    )


tray = wait_for("Snap tray")
x = round(tray["x"])
y = round(tray["y"] + tray["height"] / 2)
screen("tray-initial")
subprocess.run([*client, "swipe", str(x + 204), str(y), str(x + 58), str(y),
                "--duration", "0.45", "--delta", "4"], check=True, timeout=15)
time.sleep(1)
screen("tray-snapped")
for sample in range(7):
    screen(f"shimmer-first-{sample}")
    time.sleep(0.15)
tap_tab(244)
wait_for("Other page")
tap_tab(158)
wait_for("Snap tray")
for sample in range(7):
    screen(f"shimmer-return-{sample}")
    time.sleep(0.15)
