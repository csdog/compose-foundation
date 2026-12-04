"""Bounded launch evidence for a simulator audit app with a known executable."""

from contextlib import contextmanager
import json
from pathlib import Path
import re
import subprocess
import tempfile
from threading import Event, Thread
import time


EXECUTABLE = "ComposeFoundationAudit"
SIMCTL = ("xcrun", "simctl")


def resolve_audit_container(device, bundle, output):
    output.mkdir(parents=True, exist_ok=True)
    command = [*SIMCTL, "get_app_container", device, bundle, "data"]
    for attempt, timeout in enumerate((10, 30), start=1):
        log = output / f"container-attempt-{attempt}.log"
        try:
            result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout)
            log.write_bytes(result.stdout)
            result.check_returncode()
            container = Path(result.stdout.decode().strip())
            if container.is_absolute() and container.is_dir():
                return container
        except subprocess.TimeoutExpired as error:
            log.write_bytes(error.stdout or b"")
            print(f"Read-only Sheet app container lookup attempt {attempt} timed out after {timeout}s", flush=True)
        except (UnicodeError, subprocess.CalledProcessError) as error:
            print(f"Read-only Sheet app container lookup attempt {attempt} failed: {error}", flush=True)
    raise AssertionError("The installed standalone Sheet bundle did not expose a readable data container")


def _tail(source, destination, limit=16_384):
    if source.is_file():
        with source.open("rb") as stream:
            stream.seek(max(0, source.stat().st_size - limit))
            destination.write_bytes(stream.read(limit))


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
    image = next((image for image in images if image.get("name") == EXECUTABLE), {})
    executable = {field: image.get(field) for field in ("uuid", "arch", "base")}
    return {"name": path.name, "pid": pid, "bundle": bundle, "exception": report.get("exception"),
            "termination": report.get("termination"), "executable": executable, "triggeredThread": frames}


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


def _crash_directories(container):
    directories = [Path.home() / "Library/Logs/DiagnosticReports"]
    if container is not None:
        containers = next((directory for directory in container.parents if directory.name == "Containers"), None)
        if containers is not None:
            directories.append(containers.parent / "Library/Logs/CrashReporter")
    return directories


def symbolicate_sheet_launch(bundle, container, launch_output, symbols):
    # The shell saves UUIDs from both the installed build and its own dSYM.
    uuids = re.findall(r"^UUID: ([0-9A-Fa-f-]+) \((\w+)\)", (symbols / "uuids.log").read_text(), re.MULTILINE)
    if len(uuids) != 2 or tuple(value.lower() for value in uuids[0]) != tuple(value.lower() for value in uuids[1]):
        raise ValueError("The audit executable and dSYM do not describe the same build")
    expected_uuid, arch = uuids[0]
    dwarf = symbols / f"{EXECUTABLE}.dSYM" / "Contents" / "Resources" / "DWARF" / EXECUTABLE
    if not dwarf.is_file():
        raise ValueError("The exact audit dSYM has no DWARF executable")
    for output in sorted(launch_output.iterdir()):
        process_path = output / "process.json"
        crash_path = output / "crash.json"
        if not process_path.is_file():
            continue
        process = json.loads(process_path.read_text())
        pid = process.get("launchPID")
        if not isinstance(pid, int) or process.get("auditProcessAlive") is not False:
            continue
        if not crash_path.is_file():
            crash = _matching_crash(_crash_directories(container), pid, bundle, process["launchWallTime"])
            if crash is None:
                (output / "symbolication.log").write_text(f"No matching .ips for exact bundle and launch PID {pid}\n")
                continue
            crash_path.write_text(json.dumps(crash, indent=2) + "\n")
        else:
            crash = json.loads(crash_path.read_text())

        log = output / "symbolication.log"
        image = crash["executable"]
        if (crash["bundle"] != bundle or crash["pid"] != pid or str(image["uuid"]).lower() != expected_uuid.lower()
                or not isinstance(image["base"], int) or image["arch"] != arch):
            log.write_text(f"Refusing symbolication without an exact PID, bundle, architecture and dSYM UUID match: {image}\n")
            continue
        offsets = [frame["imageOffset"] for frame in crash["triggeredThread"]
                   if frame["image"] == EXECUTABLE and isinstance(frame["imageOffset"], int)]
        if not offsets:
            log.write_text(f"No matching app frames in the .ips for PID {pid}\n")
            continue
        base = image["base"]
        addresses = [hex(base + offset) for offset in offsets]
        try:
            resolved = subprocess.check_output(
                ["xcrun", "atos", "-arch", arch, "-o", str(dwarf), "-l", hex(base), *addresses],
                text=True, stderr=subprocess.STDOUT, timeout=12,
            )
        except (OSError, subprocess.SubprocessError) as error:
            log.write_text(f"atos could not resolve exact app frames from PID {pid}: {error}\n")
        else:
            log.write_text(f"PID {pid}, dSYM {expected_uuid}, app image base {hex(base)}\n"
                           f"App offsets: {', '.join(map(hex, offsets))}\n{resolved}")


def _process_alive(pid):
    try:
        ps = subprocess.run(["ps", "-ww", "-p", str(pid), "-o", "comm="], capture_output=True, text=True, timeout=3)
        return ps.returncode == 0 and Path(ps.stdout.strip()).name == EXECUTABLE
    except (OSError, subprocess.SubprocessError):
        return None


def _watch_process(pid, stopped, observations, started):
    previous = None
    while not stopped.is_set():
        alive = _process_alive(pid)
        if alive is not previous:
            observations.append({"millisecondsSinceLaunchRequest": round((time.monotonic() - started) * 1000),
                                 "auditProcessAlive": alive})
            previous = alive
        if stopped.wait(0.25):
            break


def _verify_checkpoints(path, pid, role):
    required = {"main", "didFinishLaunching", "scene willConnect", "root assigned", "window made visible", "scene active"}
    if role != "uikit":
        required.add("fixture appeared")
    if role in {"stock", "contents", "trigger", "slot"}:
        required.add("sheet content appeared")
    recorded = set()
    if pid is not None and path.is_file():
        recorded.update(re.findall(rf"^\S+ pid={pid} (.+)$", path.read_text(), re.MULTILINE))
    if missing := required - recorded:
        raise AssertionError(f"Missing launch checkpoints for PID {pid}: {sorted(missing)}")
    if role == "attachment" and "unexpected sheet content appeared" in recorded:
        raise AssertionError(f"Constant-false Sheet unexpectedly appeared for PID {pid}")


def _retain_bundle_lifecycle(device, bundle, scratch, output):
    log = Path(scratch) / "bundle-lifecycle.log"
    predicate = ('process IN {"runningboardd", "SpringBoard", "launchd_sim", "backboardd"} '
                 f'AND eventMessage CONTAINS {json.dumps(bundle)}')
    try:
        with log.open("wb") as stream:
            subprocess.run([*SIMCTL, "spawn", device, "log", "show", "--style", "compact", "--last", "1m",
                            "--predicate", predicate], stdout=stream, stderr=subprocess.DEVNULL, timeout=8, check=True)
    except (OSError, subprocess.SubprocessError):
        pass
    if log.is_file() and log.stat().st_size:
        _tail(log, output / log.name)


def _report_failure(device, bundle, pid, started, output, container=None):
    screenshot = output / "failure.png"
    try:
        subprocess.run([*SIMCTL, "io", device, "screenshot", str(screenshot)], capture_output=True, timeout=6, check=True)
    except (OSError, subprocess.SubprocessError):
        screenshot.unlink(missing_ok=True)

    notes = {"launchPID": pid, "launchWallTime": started, "auditProcessAlive": _process_alive(pid) if pid is not None else None}
    (output / "process.json").write_text(json.dumps(notes, indent=2) + "\n")
    if pid is None or notes["auditProcessAlive"] is True:
        return

    if container is None:
        try:
            container = Path(subprocess.check_output(
                [*SIMCTL, "get_app_container", device, bundle, "data"], text=True, timeout=5,
            ).strip())
        except (OSError, subprocess.SubprocessError):
            pass
    deadline = time.monotonic() + 4
    while True:
        if summary := _matching_crash(_crash_directories(container), pid, bundle, started):
            (output / "crash.json").write_text(json.dumps(summary, indent=2) + "\n")
            return
        if time.monotonic() >= deadline:
            return
        time.sleep(0.25)


def capture_debugger_reproduction(device, bundle, flags, output):
    """Try an independent debugger launch after a recorded death lacks an .ips report."""
    with tempfile.TemporaryDirectory(prefix="sheet-launch-lldb-") as scratch:
        log = Path(scratch) / "lldb.log"
        try:
            launch = subprocess.run(
                [*SIMCTL, "launch", "--wait-for-debugger", "--terminate-running-process", device, bundle, *flags],
                capture_output=True, text=True, check=True, timeout=15,
            )
            with log.open("w") as stream:
                stream.write(launch.stdout)
                match = re.search(rf"^{re.escape(bundle)}: (\d+)$", launch.stdout, re.MULTILINE)
                if match is None:
                    raise ValueError("Debugger launch did not return a PID")
                pid = int(match[1])
                stream.flush()
                subprocess.run(
                    ["xcrun", "lldb", "--batch", "-o", f"process attach --pid {pid}", "-o", "continue",
                     "-k", "thread backtrace -c 32", "-k", "thread list", "-k", f"image list -o -f {EXECUTABLE}"],
                    stdout=stream, stderr=subprocess.STDOUT, check=True, timeout=20,
                )
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            with log.open("a") as stream:
                stream.write(f"\nDebugger reproduction could not finish: {error}\n")
                if isinstance(error, subprocess.CalledProcessError) and error.stderr:
                    stream.write(error.stderr)
        finally:
            try:
                subprocess.run([*SIMCTL, "terminate", device, bundle], capture_output=True, timeout=5, check=True)
            except (OSError, subprocess.SubprocessError):
                pass
            _tail(log, output / log.name, limit=65_536)


@contextmanager
def capture_launch(device, bundle, flags, output, *, checkpoint_role=None, container=None):
    output.mkdir(parents=True, exist_ok=False)
    started = time.time()
    pid = None
    checkpoints = None
    observations = []
    monitor = None
    stopped = Event()
    if checkpoint_role is not None:
        if container is None:
            raise ValueError("A standalone role requires the exact installed app data container")
        checkpoints = container / "Documents" / f"sheet-launch-{checkpoint_role}.log"
        checkpoints.unlink(missing_ok=True)
    with tempfile.TemporaryDirectory(prefix="sheet-launch-") as scratch:
        stdout, stderr = (Path(scratch) / f"app-{stream}.log" for stream in ("stdout", "stderr"))
        try:
            launch_requested = time.monotonic()
            result = subprocess.run(
                [*SIMCTL, "launch", "--terminate-running-process", f"--stdout={stdout}", f"--stderr={stderr}",
                 device, bundle, *flags], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=15,
            )
            (output / "launch.log").write_text(result.stdout[-4096:])
            if match := re.search(rf"^{re.escape(bundle)}: (\d+)$", result.stdout, re.MULTILINE):
                pid = int(match[1])
            result.check_returncode()
            if checkpoints is not None and pid is not None:
                monitor = Thread(target=_watch_process, args=(pid, stopped, observations, launch_requested))
                monitor.start()
            yield
            if checkpoints is not None:
                _verify_checkpoints(checkpoints, pid, checkpoint_role)
        except (AssertionError, KeyError, OSError, subprocess.SubprocessError):
            try:
                _report_failure(device, bundle, pid, started, output, container)
                if checkpoints is not None:
                    _retain_bundle_lifecycle(device, bundle, scratch, output)
            except OSError as error:
                print(f"Could not retain Sheet launch evidence: {error}", flush=True)
            raise
        finally:
            if monitor is not None:
                stopped.set()
                monitor.join()
                (output / "lifetime.json").write_text(json.dumps({"launchPID": pid, "observations": observations}, indent=2) + "\n")
            try:
                for log in (stdout, stderr):
                    _tail(log, output / log.name)
                if checkpoints is not None and checkpoints.is_file():
                    _tail(checkpoints, output / "lifecycle.log")
            except OSError as error:
                print(f"Could not retain Sheet process output: {error}", flush=True)
