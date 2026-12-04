"""Bounded launch evidence for a simulator audit app with a known executable."""

from contextlib import contextmanager
import json
from pathlib import Path
import re
import subprocess
import tempfile
import time


EXECUTABLE = "ComposeFoundationAudit"
SIMCTL = ("xcrun", "simctl")


def _tail(source, destination):
    if source.is_file():
        with source.open("rb") as stream:
            stream.seek(max(0, source.stat().st_size - 16_384))
            destination.write_bytes(stream.read(16_384))


def _crash_summary(path, pid, bundle):
    if path.stat().st_size > 1_048_576:
        return None
    text = path.read_text(encoding="utf-8")
    decoder = json.JSONDecoder()
    header, end = decoder.raw_decode(text)
    report = decoder.decode(text[end:].lstrip()) if text[end:].strip() else header
    info = report.get("bundleInfo", {})
    if (report.get("pid") != pid or report.get("procName") != EXECUTABLE
            or info.get("CFBundleIdentifier", header.get("bundleID")) != bundle):
        return None
    thread = next((item for item in report.get("threads", []) if item.get("triggered")), {})
    images = report.get("usedImages", [])
    frames = []
    for frame in thread.get("frames", [])[:16]:
        index = frame.get("imageIndex")
        image = images[index].get("name") if isinstance(index, int) and 0 <= index < len(images) else None
        frames.append({"image": image, "symbol": frame.get("symbol"), "imageOffset": frame.get("imageOffset")})
    return {"name": path.name, "pid": pid, "bundle": bundle, "exception": report.get("exception"),
            "termination": report.get("termination"), "triggeredThread": frames}


def _matching_crash(directories, pid, bundle, started):
    for directory in directories:
        try:
            files = sorted(directory.glob(f"{EXECUTABLE}*.ips"), key=lambda path: path.stat().st_mtime, reverse=True)
        except OSError:
            continue
        for path in files[:12]:
            try:
                if path.stat().st_mtime >= started - 1 and (summary := _crash_summary(path, pid, bundle)):
                    return summary
            except (OSError, ValueError, TypeError, AttributeError):
                continue
    return None


def _report_failure(device, bundle, pid, started, output):
    screenshot = output / "failure.png"
    try:
        subprocess.run([*SIMCTL, "io", device, "screenshot", str(screenshot)], capture_output=True, timeout=6, check=True)
    except (OSError, subprocess.SubprocessError):
        screenshot.unlink(missing_ok=True)

    notes = {"launchPID": pid, "auditProcessAlive": None}
    if pid is not None:
        try:
            ps = subprocess.run(["ps", "-ww", "-p", str(pid), "-o", "comm="], capture_output=True, text=True, timeout=3)
            notes["auditProcessAlive"] = ps.returncode == 0 and Path(ps.stdout.strip()).name == EXECUTABLE
        except (OSError, subprocess.SubprocessError):
            pass
    (output / "process.json").write_text(json.dumps(notes, indent=2) + "\n")
    if pid is None or notes["auditProcessAlive"] is True:
        return

    directories = [Path.home() / "Library/Logs/DiagnosticReports"]
    try:
        container = Path(subprocess.check_output(
            [*SIMCTL, "get_app_container", device, bundle, "data"], text=True, timeout=5,
        ).strip())
        containers = next((directory for directory in container.parents if directory.name == "Containers"), None)
        if containers is not None:
            directories.append(containers.parent / "Library/Logs/CrashReporter")
    except (OSError, subprocess.SubprocessError):
        pass
    deadline = time.monotonic() + 4
    while True:
        if summary := _matching_crash(directories, pid, bundle, started):
            (output / "crash.json").write_text(json.dumps(summary, indent=2) + "\n")
            return
        if time.monotonic() >= deadline:
            return
        time.sleep(0.25)


@contextmanager
def capture_launch(device, bundle, flags, output):
    output.mkdir(parents=True, exist_ok=False)
    started = time.time()
    pid = None
    with tempfile.TemporaryDirectory(prefix="sheet-launch-") as scratch:
        stdout, stderr = (Path(scratch) / f"app-{stream}.log" for stream in ("stdout", "stderr"))
        try:
            result = subprocess.run(
                [*SIMCTL, "launch", "--terminate-running-process", f"--stdout={stdout}", f"--stderr={stderr}",
                 device, bundle, *flags], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=15,
            )
            (output / "launch.log").write_text(result.stdout[-4096:])
            if match := re.search(rf"^{re.escape(bundle)}: (\d+)$", result.stdout, re.MULTILINE):
                pid = int(match[1])
            result.check_returncode()
            yield
        except (AssertionError, KeyError, OSError, subprocess.SubprocessError):
            try:
                _report_failure(device, bundle, pid, started, output)
            except OSError as error:
                print(f"Could not retain Sheet launch evidence: {error}", flush=True)
            raise
        finally:
            try:
                for log in (stdout, stderr):
                    _tail(log, output / log.name)
            except OSError as error:
                print(f"Could not retain Sheet process output: {error}", flush=True)
