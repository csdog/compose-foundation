"""Capture native Attachment snap and Shimmer return frames using the simulator HID driver."""

import argparse
import json
import os
from pathlib import Path
import subprocess
import time
from PIL import Image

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
    path = output / f"{name}.png"
    subprocess.run([*sim, "io", args.device, "screenshot", str(path)], check=True, timeout=15)
    return path


def tap(x, y):
    subprocess.run([*client, "tap", str(x), str(y)], check=True, timeout=15)


def tap_label(label):
    frame = wait_for(label)
    tap(round(frame["x"] + frame["width"] / 2), round(frame["y"] + frame["height"] / 2))


def tap_tab(x):
    # iPhone 17 Pro displays the tab labels, even when the HID AX query omits them.
    # Callers still require the destination page to appear before sampling it.
    tap(x, 836)


def measure_tray(name, rtl):
    with Image.open(screen(name)) as capture:
        image = capture.convert("RGB")
    center = image.width // 2
    rows = range(image.height // 5, image.height * 4 // 5)
    purple = lambda pixel: 90 < pixel[0] < 175 and pixel[1] < 30 and pixel[2] > 220
    top = next(y for y in rows if all(purple(image.getpixel((x, y))) for x in (center - 60, center, center + 60)))
    marker = [x for x in range(image.width) if purple(image.getpixel((x, top + 2)))]
    left, right = marker[0], marker[-1] + 1
    scale = (right - left) / 240
    y = top - round(24 * scale)
    cards = [(x, image.getpixel((x, y))) for x in range(left, right)]
    cards = [(x, pixel) for x, pixel in cards if pixel[0] > 220 and pixel[2] < 50]
    if len(cards) < 14:
        raise AssertionError(f"No attachment content at {name}")
    head = (cards[0][0] - left, cards[6][1][1])
    tail = (right - cards[-1][0] - 1, cards[-7][1][1])
    if rtl:
        head, tail = tail, head
    return {
        "leading": {"card": round(head[1] * 12 / 255), "insetPt": round(head[0] / scale, 1)},
        "trailing": {"card": round(tail[1] * 12 / 255), "insetPt": round(tail[0] / scale, 1)},
    }


def advance_tray(direction):
    rtl = direction == "rtl"
    frame = wait_for("Snap tray")
    x = round(frame["x"])
    y = round(frame["y"] + frame["height"] / 2 - 8)
    start, end = (30, 210) if rtl else (210, 30)
    initial = measure_tray(f"{direction}-initial", rtl)
    previous = initial
    snapped = None
    for attempt in range(1, 14):
        subprocess.run([*client, "swipe", str(x + start), str(y), str(x + end), str(y),
                        "--duration", "0.35", "--delta", "4"], check=True, timeout=15)
        time.sleep(0.7)
        current = measure_tray(f"{direction}-step-{attempt:02}", rtl)
        if snapped is None and current["leading"]["card"] != initial["leading"]["card"]:
            snapped = current
        if snapped is not None and current["trailing"]["card"] == 8 and previous == current:
            return {"initial": initial, "snap": snapped, "end": current}
        previous = current
    raise AssertionError(f"No confirmed snap and stable terminal card for {direction}: {previous}")


result = {"ltr": advance_tray("ltr")}
tap_label("Tray LTR")
wait_for("Tray RTL")
result["rtl"] = advance_tray("rtl")
tap_label("Mark Review state")
wait_for("Review state set")
for sample in range(7):
    screen(f"shimmer-first-{sample}")
    time.sleep(0.15)
tap_tab(244)
wait_for("Other page")
tap_tab(158)
wait_for("Snap tray")
wait_for("Review state set")
result["tabStatePreserved"] = True
for sample in range(7):
    screen(f"shimmer-return-{sample}")
    time.sleep(0.15)
(output / "tray-and-tab-state.json").write_text(json.dumps(result, indent=2) + "\n")
print(json.dumps(result, indent=2))
