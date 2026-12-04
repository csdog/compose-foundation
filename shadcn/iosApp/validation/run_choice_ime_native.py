"""Run the grouped Combobox and native Japanese IME checks with bounded simulator setup."""

import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import tempfile
from uuid import UUID


SIMCTL = ("xcrun", "simctl")
BUNDLE = "com.toutiaoyan.compose.foundation.audit"
DEVICE = "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro"
RUNTIME = "com.apple.CoreSimulator.SimRuntime.iOS-26-2"


def stop_process_group(process):
    try:
        os.killpg(process.pid, signal.SIGTERM)
    except ProcessLookupError:
        return
    try:
        process.wait(timeout=5)
    except subprocess.TimeoutExpired:
        pass
    try:
        os.killpg(process.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    process.wait(timeout=5)


class NativeRun:
    def __init__(self, output):
        self.output = output
        self.last_stage = None
        self.output.mkdir(parents=True, exist_ok=True)

    def log(self, message):
        line = f"{datetime.now(timezone.utc).isoformat(timespec='seconds')} {message}"
        with (self.output / "native-stages.log").open("a", encoding="utf-8") as trace:
            trace.write(line + "\n")
        print(line, flush=True)

    def stage(self, name, command, *, timeout, env=None):
        self.last_stage = name
        stage_log = self.output / f"{name}.log"
        self.log(f"BEGIN {name} (limit {timeout}s)")
        with stage_log.open("wb") as trace:
            process = subprocess.Popen(command, stdout=trace, stderr=subprocess.STDOUT, env=env, start_new_session=True)
            try:
                status = process.wait(timeout=timeout)
            except (subprocess.TimeoutExpired, KeyboardInterrupt):
                self.log(f"INTERRUPTED {name}; stopping its process group")
                stop_process_group(process)
                raise
        self.log(f"END {name} (exit {status})")
        if status:
            raise subprocess.CalledProcessError(status, command)
        return stage_log

    def preserve_trace(self, data):
        trace = data / "Documents" / "choice-key-events.log"
        if trace.is_file():
            shutil.copyfile(trace, self.output / trace.name)
            self.log("Saved the app's key trace")
        else:
            self.log("No in-app key trace was produced")

    def preserve_launch_failure(self, device):
        commands = [
            ("failure-screenshot", [*SIMCTL, "io", device, "screenshot", str(self.output / "startup.png")]),
            ("failure-processes", [*SIMCTL, "spawn", device, "launchctl", "list"]),
        ]
        for name, command in commands:
            try:
                self.stage(name, command, timeout=12)
            except (OSError, subprocess.SubprocessError) as error:
                self.log(f"Could not preserve {name}: {error}")

    def delete_simulator(self, device):
        try:
            self.stage("delete", [*SIMCTL, "delete", device], timeout=15)
        except (OSError, subprocess.SubprocessError) as error:
            self.log(f"Simulator cleanup did not finish: {error}")


def runner_device(devices):
    exact_model = [
        device for device in devices.get("devices", {}).get(RUNTIME, ())
        if device.get("isAvailable") and device.get("deviceTypeIdentifier") == DEVICE
    ]
    return min(exact_model, key=lambda device: (device["state"] != "Booted", device["udid"]), default=None)


def native_audit(output):
    validation = Path(__file__).resolve().parent
    run = NativeRun(output)
    with tempfile.TemporaryDirectory(prefix="swiftui-choice-ime-") as directory:
        device = data = None
        created_here = False
        app = Path(directory) / "ComposeFoundationAudit.app"
        try:
            run.stage("revision", ["git", "-C", str(validation.parents[2]), "rev-parse", "HEAD"], timeout=5)
            run.stage("xcode", ["xcodebuild", "-version"], timeout=15)
            provisioned = None
            if os.environ.get("CHOICE_USE_RUNNER_SIMULATOR") == "1":
                available = run.stage("devices", [*SIMCTL, "list", "devices", "available", "--json"], timeout=20)
                provisioned = runner_device(json.loads(available.read_text(encoding="utf-8")))
            if provisioned:
                identifier = provisioned["udid"]
                run.log(f"Using the runner's existing iPhone 17 Pro ({provisioned['state']})")
            else:
                created = run.stage("create", [*SIMCTL, "create", "SwiftUI Japanese IME audit", DEVICE, RUNTIME], timeout=40)
                identifier = created.read_text(encoding="utf-8").splitlines()[-1].strip()
                created_here = True
            UUID(identifier)
            device = identifier
            if not provisioned or provisioned["state"] != "Booted":
                run.stage("boot", [*SIMCTL, "boot", device], timeout=45)
            run.stage("boot-ready", [*SIMCTL, "bootstatus", device, "-b"], timeout=180)
            run.stage("launch-system-settings", [*SIMCTL, "launch", device, "com.apple.Preferences"], timeout=60)
            run.stage("build", ["bash", str(validation / "build_ios_audit_app.sh"), str(app), "-D", "CHOICE_KEY_TRACE"],
                      timeout=360)
            run.stage("install", [*SIMCTL, "install", device, str(app)], timeout=60)
            location = run.stage("trace-container", [*SIMCTL, "get_app_container", device, BUNDLE, "data"], timeout=20)
            data = Path(location.read_text(encoding="utf-8").strip())
            if not data.is_absolute() or not data.is_dir():
                raise ValueError("The installed simulator app has no readable data directory")
            (data / "Documents" / "choice-key-events.log").unlink(missing_ok=True)
            run.stage("launch", [
                *SIMCTL, "launch", "--terminate-running-process",
                f"--stdout={output / 'app-stdout.log'}", f"--stderr={output / 'app-stderr.log'}",
                device, BUNDLE, "--choice-groups-interaction",
            ], timeout=60)
            env = dict(os.environ, CHOICE_IME_SETTINGS_OUTPUT=str(output / "ime-settings"), PYTHONUNBUFFERED="1")
            run.stage("direct-hid", [
                "bash", str(validation / "with_simulator_hid.sh"), device, str(output),
                str(validation / "verify_choice_direct_hid.py"), BUNDLE,
            ], timeout=480, env=env)
        except subprocess.TimeoutExpired as error:
            run.log(f"FAIL: phase exceeded its {error.timeout}s limit")
            return 124
        except subprocess.CalledProcessError as error:
            run.log(f"FAIL: native phase exited {error.returncode}; see stage logs")
            return 1
        except (IndexError, OSError, ValueError) as error:
            run.log(f"FAIL: simulator audit setup: {error}")
            return 1
        finally:
            if data is not None:
                try:
                    run.preserve_trace(data)
                except OSError as error:
                    run.log(f"Could not preserve the app's key trace: {error}")
            if device is not None:
                if run.last_stage in {"launch-system-settings", "install", "trace-container", "launch"}:
                    run.preserve_launch_failure(device)
                if created_here:
                    run.delete_simulator(device)
    return 0


def interrupted(_signum, _frame):
    raise KeyboardInterrupt


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="Persistent output directory for phase and iPhone logs")
    args = parser.parse_args()
    if os.environ.get("CHOICE_IME_AUDIT") != "1":
        parser.error("Set CHOICE_IME_AUDIT=1 to require the Japanese input and both Return checks")
    signal.signal(signal.SIGTERM, interrupted)
    try:
        return native_audit(args.output.resolve())
    except KeyboardInterrupt:
        return 130


if __name__ == "__main__":
    raise SystemExit(main())
