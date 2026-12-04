"""Qualify the candidate Input geometry or compare caller focus across two builds."""

import argparse
from pathlib import Path
import subprocess
import sys


def capture(output, name, launch, driver, *, timeout):
    output.mkdir(parents=True, exist_ok=True)
    with (output / f"{name}.log").open("w", encoding="utf-8") as log:
        try:
            if launch:
                subprocess.run(launch, stdout=log, stderr=subprocess.STDOUT, check=True, timeout=55)
            print(f"{name} validation limit: {timeout}s", file=log, flush=True)
            result = subprocess.run(driver, stdout=log, stderr=subprocess.STDOUT, timeout=timeout)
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
    scope = parser.add_mutually_exclusive_group(required=True)
    scope.add_argument("--baseline-bundle")
    scope.add_argument("--candidate-only", action="store_true", help="Run standard and accessibility geometry only")
    parser.add_argument("--candidate-bundle", required=True)
    args = parser.parse_args()
    driver = [
        sys.executable, "-u", str(Path(__file__).with_name("verify_theme_presets.py")),
        "--device", args.device, "--idb", args.idb, "--companion", args.companion,
    ]
    launch = ["xcrun", "simctl", "launch", "--terminate-running-process", args.device]
    results = []
    lanes = [("candidate", args.candidate_bundle)]
    if not args.candidate_only:
        lanes.insert(0, ("baseline", args.baseline_bundle))
    for lane, bundle in lanes:
        output = args.output / lane
        if not args.candidate_only:
            caller = capture(output, "caller-focus", None,
                             [*driver, "--bundle", bundle, "--input-caller-focus", str(output / "caller")], timeout=220)
            results.append((lane, "caller-focus", caller))
        geometry = [*launch, bundle, "--theme-presets", "--theme-input-geometry"]
        standard_output = output / "standard"
        standard = capture(output, "standard", geometry,
                           [*driver, "--input-geometry", str(standard_output)], timeout=420 if lane == "candidate" else 220)
        results.append((lane, "standard", standard))
        if lane == "candidate" and standard == 0:
            large = capture(output, "accessibility-size", [*geometry, "--theme-input-large-text"], [
                *driver, "--input-geometry", str(output / "large"), "--input-large-text",
                "--input-standard-reference", str(standard_output / "input-light-nova.json"),
            ], timeout=120)
            results.append((lane, "accessibility-size", large))

    with (args.output / "status.tsv").open("w", encoding="utf-8") as summary:
        for lane, name, status in results:
            print(f"{lane}\t{name}\t{status}", file=summary)
    return int(any(status for lane, name, status in results if (lane, name) != ("baseline", "standard")))


if __name__ == "__main__":
    sys.exit(main())
