"""Compare exact baseline and candidate Input builds in one simulator HID session."""

import argparse
from pathlib import Path
import subprocess
import sys


def capture(output, name, launch, driver):
    output.mkdir(parents=True, exist_ok=True)
    with (output / f"{name}.log").open("w", encoding="utf-8") as log:
        try:
            if launch:
                subprocess.run(launch, stdout=log, stderr=subprocess.STDOUT, check=True, timeout=55)
            result = subprocess.run(driver, stdout=log, stderr=subprocess.STDOUT, timeout=220)
            status = result.returncode
        except subprocess.CalledProcessError as error:
            status = error.returncode
        except subprocess.TimeoutExpired as error:
            print(f"Timed out after {error.timeout} seconds", file=log)
            status = 124
    print(f"{name}: {status}", flush=True)
    return status


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--idb", required=True)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--baseline-bundle", required=True)
    parser.add_argument("--candidate-bundle", required=True)
    args = parser.parse_args()
    driver = [
        sys.executable, str(Path(__file__).with_name("verify_theme_presets.py")),
        "--device", args.device, "--idb", args.idb, "--companion", args.companion,
    ]
    launch = ["xcrun", "simctl", "launch", "--terminate-running-process", args.device]
    results = []
    for lane, bundle in (("baseline", args.baseline_bundle), ("candidate", args.candidate_bundle)):
        output = args.output / lane
        caller = capture(output, "caller-focus", None,
                         [*driver, "--bundle", bundle, "--input-caller-focus", str(output / "caller")])
        geometry = [*launch, bundle, "--theme-presets", "--theme-input-geometry"]
        standard = capture(output, "standard", geometry,
                           [*driver, "--input-geometry", str(output / "standard")])
        results.extend([(lane, "caller-focus", caller), (lane, "standard", standard)])
        if lane == "candidate" and standard == 0:
            large = capture(output, "accessibility-size", [*geometry, "--theme-input-large-text"], [
                *driver, "--input-geometry", str(output / "large"), "--input-large-text",
            ])
            results.append((lane, "accessibility-size", large))

    with (args.output / "status.tsv").open("w", encoding="utf-8") as summary:
        for lane, name, status in results:
            print(f"{lane}\t{name}\t{status}", file=summary)
    return int(any(status for lane, name, status in results if (lane, name) != ("baseline", "standard")))


if __name__ == "__main__":
    sys.exit(main())
