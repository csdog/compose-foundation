"""Verify Carousel LTR side layout and PopoverTrigger touch on one simulator."""

import argparse
from pathlib import Path
import subprocess
import sys


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--idb", required=True)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    scripts = Path(__file__).resolve().parent
    simctl = ["xcrun", "simctl"]
    driver = [sys.executable, "-u"]
    client = ["--idb", args.idb, "--companion", args.companion, "--initial-ax-warmup"]
    args.output.mkdir(parents=True, exist_ok=True)

    def carousel():
        subprocess.run([
            *simctl, "launch", "--terminate-running-process", args.device, args.bundle,
            "--carousel-interaction", "--carousel-nova", "--carousel-sides",
        ], check=True, timeout=75)
        subprocess.run([
            *driver, str(scripts / "verify_carousel.py"), *client,
            "--side-status", "--ax-output", str(args.output / "carousel-ltr"),
        ], check=True, timeout=240)

    def popover():
        subprocess.run([
            *driver, str(scripts / "verify_popover_focus.py"), *client,
            "--trigger-touch", "--device", args.device, "--bundle", args.bundle,
            "--ax-output", str(args.output / "popover-touch"),
        ], check=True, timeout=180)

    failed = False
    with (args.output / "results.tsv").open("w") as results:
        for name, check in (("carousel-ltr", carousel), ("popover-touch", popover)):
            print(f"Native iOS case: {name}", flush=True)
            try:
                check()
            except (OSError, subprocess.SubprocessError) as error:
                failed = True
                print(f"FAIL: {name}: {error}", flush=True)
                results.write(f"{name}\tfailure\n")
                try:
                    subprocess.run([
                        *simctl, "io", args.device, "screenshot", str(args.output / f"{name}-failure.png"),
                    ], check=True, timeout=10)
                except (OSError, subprocess.SubprocessError) as screenshot_error:
                    print(f"Failure screenshot unavailable: {screenshot_error}", flush=True)
            else:
                results.write(f"{name}\tpass\n")
            results.flush()
    return int(failed)


if __name__ == "__main__":
    sys.exit(main())
