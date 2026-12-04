"""Run the documented unfiltered iOS audit with only the SwiftUI registry resource."""

import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import struct
import subprocess
import time


SIMCTL = ("xcrun", "simctl")


def verify_capture(directory, names, launched_ns):
    expected = {f"{name}-{theme}.png" for name in names for theme in ("light", "dark")}
    produced = {path.name: path for path in directory.glob("*.png") if path.stat().st_mtime_ns >= launched_ns}
    if set(produced) != expected:
        raise ValueError(f"Unexpected screenshot coverage. Missing {sorted(expected - set(produced))}, "
                         f"extra {sorted(set(produced) - expected)}")
    evidence = {}
    for name, path in sorted(produced.items()):
        data = path.read_bytes()
        if len(data) < 24 or data[:16] != b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR":
            raise ValueError(f"Invalid PNG header in {name}")
        width, height = struct.unpack(">II", data[16:24])
        if width == 0 or height == 0:
            raise ValueError(f"Empty image dimensions in {name}")
        evidence[name] = {"width": width, "height": height, "sha256": hashlib.sha256(data).hexdigest()}
    return evidence


def wait_for_result(summary, launched_ns, timeout=150):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if summary.is_file() and summary.stat().st_mtime_ns >= launched_ns:
            return summary.read_text(encoding="utf-8").strip()
        time.sleep(0.3)
    raise TimeoutError("The standalone audit did not produce a fresh result.txt")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("device", help="UDID of the already booted simulator")
    parser.add_argument("app", type=Path, help="Standalone audit .app built with registry.json")
    parser.add_argument("output", type=Path, help="Directory for the screenshot inventory and audit summary")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    extra = [name for name in ("parity-plan.json", "geist_regular.ttf", "geist_medium.ttf") if (args.app / name).exists()]
    if extra:
        parser.error(f"The standalone audit must exercise the registry-only route: {', '.join(extra)}")
    with (args.app / "Info.plist").open("rb") as plist:
        bundle = plistlib.load(plist)["CFBundleIdentifier"]
    registry = json.loads((args.app / "registry.json").read_text(encoding="utf-8"))
    names = [item["name"] for item in registry["items"]]
    if not {"field", "label", "popover"} <= set(names) or len(set(names)) != len(names):
        parser.error("The real SwiftUI registry must include unique Field, Label and Popover entries")

    subprocess.run([*SIMCTL, "install", args.device, args.app], check=True, timeout=75)
    container = subprocess.check_output(
        [*SIMCTL, "get_app_container", args.device, bundle, "data"], text=True, timeout=20,
    ).strip()
    if not Path(container).is_absolute() or not Path(container).is_dir():
        raise ValueError("The installed simulator app has no readable data directory")
    directory = Path(container) / "Documents" / "ParityAudit"
    launched_ns = time.time_ns()
    subprocess.run([*SIMCTL, "launch", "--terminate-running-process", args.device, bundle], check=True, timeout=75)
    result = wait_for_result(directory / "result.txt", launched_ns)
    (args.output / "result.txt").write_text(result + "\n", encoding="utf-8")
    if result != f"PASS {2 * len(names)} iOS screenshots":
        raise ValueError(f"Standalone audit returned {result!r}")
    images = verify_capture(directory, names, launched_ns)
    (args.output / "screenshots.json").write_text(json.dumps(images, indent=2) + "\n", encoding="utf-8")
    print(f"PASS standalone registry-only audit rendered {len(images)} fresh screenshots")


if __name__ == "__main__":
    main()
