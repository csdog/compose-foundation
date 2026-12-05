"""Run the documented unfiltered iOS audit with only the SwiftUI registry resource."""

import argparse
import hashlib
import json
from pathlib import Path
import plistlib
from shutil import copyfile
import struct
import subprocess
import time
from uuid import uuid4


SIMCTL = ("xcrun", "simctl")
REGISTRY_SIZE = 69


def verify_capture(directory, names, launched_ns):
    expected = {f"{name}-{theme}.png" for name in names for theme in ("light", "dark")}
    produced = {path.name: path for path in directory.glob("*.png") if path.stat().st_mtime_ns >= launched_ns}
    if set(produced) != expected:
        raise ValueError(f"Unexpected screenshot coverage. Missing {sorted(expected - set(produced))}, "
                         f"extra {sorted(set(produced) - expected)}")
    evidence = {}
    for name, path in sorted(produced.items()):
        data = path.read_bytes()
        if (len(data) < 45 or data[:16] != b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR"
                or not data.endswith(b"\x00\x00\x00\x00IEND\xaeB\x60\x82")):
            raise ValueError(f"Incomplete or invalid PNG in {name}")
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


def installed_data_container(device, bundle):
    for attempt in range(1, 4):
        try:
            path = Path(subprocess.check_output(
                [*SIMCTL, "get_app_container", device, bundle, "data"], text=True, timeout=20,
            ).strip())
            if path.is_absolute() and path.is_dir():
                return path
            print(f"Installed data check {attempt} returned no readable data directory", flush=True)
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
            print(f"Installed data check {attempt} failed: {error}", flush=True)
        if attempt < 3:
            time.sleep(1)
    raise TimeoutError("The unique audit bundle has no readable data directory after the install request")


def issue_once(operation, *arguments):
    try:
        subprocess.run([*SIMCTL, operation, *arguments], check=True, timeout=75)
    except subprocess.TimeoutExpired:
        print(f"Simulator {operation} timed out. Checking its effect without issuing it again.", flush=True)


def capture(device, app, output, names):
    info = app / "Info.plist"
    with info.open("rb") as plist:
        metadata = plistlib.load(plist)
    bundle = metadata["CFBundleIdentifier"] + ".standalone.r" + uuid4().hex
    metadata["CFBundleIdentifier"] = bundle
    with info.open("wb") as plist:
        plistlib.dump(metadata, plist)
    (output / "bundle.txt").write_text(bundle + "\n", encoding="utf-8")

    try:
        issue_once("install", device, app)
        directory = installed_data_container(device, bundle) / "Documents" / "ParityAudit"
        launched_ns = time.time_ns()
        issue_once("launch", device, bundle)
        result = wait_for_result(directory / "result.txt", launched_ns)
        (output / "result.txt").write_text(result + "\n", encoding="utf-8")
        if result != f"PASS {2 * len(names)} iOS screenshots":
            raise ValueError(f"Standalone audit returned {result!r}")
        images = verify_capture(directory, names, launched_ns)
        (output / "screenshots.json").write_text(json.dumps(images, indent=2) + "\n", encoding="utf-8")
        screenshots = output / "screenshots"
        screenshots.mkdir()
        for name in images:
            copyfile(directory / name, screenshots / name)
        print(f"PASS standalone registry-only audit rendered {len(images)} fresh screenshots", flush=True)
    finally:
        try:
            subprocess.run([*SIMCTL, "uninstall", device, bundle], check=True, timeout=20)
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
            print(f"Could not uninstall the unique audit bundle {bundle}: {error}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("device", help="UDID of the already booted simulator")
    parser.add_argument("app", type=Path, help="Standalone audit .app built with registry.json")
    parser.add_argument("output", type=Path, help="Directory for verified screenshots, inventory and summary")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    extra = [name for name in ("parity-plan.json", "geist_regular.ttf", "geist_medium.ttf") if (args.app / name).exists()]
    if extra:
        parser.error(f"The standalone audit must exercise the registry-only route: {', '.join(extra)}")
    registry = json.loads((args.app / "registry.json").read_text(encoding="utf-8"))
    names = [item["name"] for item in registry["items"]]
    if len(names) != REGISTRY_SIZE or len(set(names)) != REGISTRY_SIZE or not {"field", "label", "popover"} <= set(names):
        parser.error(f"The real SwiftUI registry must contain {REGISTRY_SIZE} unique entries including Field, Label and Popover")
    capture(args.device, args.app, args.output, names)


if __name__ == "__main__":
    main()
