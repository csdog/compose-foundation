"""Run Carousel touch and side accessibility cases on one installed simulator."""

import argparse
import os
from pathlib import Path
import subprocess
import sys

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--device", required=True)
parser.add_argument("--bundle", required=True)
parser.add_argument("--idb", required=True)
parser.add_argument("--companion", required=True)
parser.add_argument("--output", type=Path, required=True)
parser.add_argument("--side-only", action="store_true", help="Run only the side layout proof")
args = parser.parse_args()

driver = Path(__file__).with_name("verify_carousel.py")
args.output.mkdir(parents=True, exist_ok=True)
os.environ["PYTHONUNBUFFERED"] = "1"
failed = False
for side in ((True,) if args.side_only else (False, True)):
    for rtl in (False, True):
        direction = "rtl" if rtl else "ltr"
        label = f"{'side' if side else 'drag'}-{direction}"
        launch = ["xcrun", "simctl", "launch", "--terminate-running-process", args.device, args.bundle,
                  "--carousel-interaction", "--carousel-nova"]
        verify = [sys.executable, str(driver), "--idb", args.idb, "--companion", args.companion]
        if side:
            launch.append("--carousel-sides")
            verify.extend(["--side-status", "--ax-output", str(args.output / label)])
        else:
            verify.extend(["--capture-drag", str(args.output / f"{label}.png")])
        if rtl:
            launch.append("--carousel-rtl")
            verify.append("--rtl")
        print(f"Carousel native case: {label}", flush=True)
        if subprocess.run(launch).returncode or subprocess.run(verify).returncode:
            failed = True
sys.exit(int(failed))
