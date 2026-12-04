"""Run the grouped Combobox and native Japanese IME checks with bounded simulator setup."""

import argparse
from datetime import datetime, timezone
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
        self.output.mkdir(parents=True, exist_ok=True)

    def log(self, message):
        line = f"{datetime.now(timezone.utc).isoformat(timespec='seconds')} {message}"
        with (self.output / "native-stages.log").open("a", encoding="utf-8") as trace:
            trace.write(line + "\n")
        print(line, flush=True)

    def stage(self, name, command, *, timeout, env=None):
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

    def preserve_simulator(self, device):
        try:
            location = self.stage("trace-container", [*SIMCTL, "get_app_container", device, BUNDLE, "data"], timeout=12)
            data = Path(location.read_text(encoding="utf-8").strip())
            trace = data / "Documents" / "choice-key-events.log"
            if trace.is_file():
                shutil.copyfile(trace, self.output / trace.name)
                self.log("Saved choice-key-events.log before deleting the simulator")
            else:
                self.log("No in-app key trace was produced")
        except (OSError, subprocess.SubprocessError) as error:
            self.log(f"Could not preserve the in-app key trace: {error}")
        finally:
            try:
                self.stage("delete", [*SIMCTL, "delete", device], timeout=15)
            except (OSError, subprocess.SubprocessError) as error:
                self.log(f"Simulator cleanup did not finish: {error}")


def native_audit(output):
    validation = Path(__file__).resolve().parent
    run = NativeRun(output)
    with tempfile.TemporaryDirectory(prefix="swiftui-choice-ime-") as directory:
        device = None
        app = Path(directory) / "ComposeFoundationAudit.app"
        try:
            run.stage("revision", ["git", "-C", str(validation.parents[2]), "rev-parse", "HEAD"], timeout=5)
            run.stage("xcode", ["xcodebuild", "-version"], timeout=15)
            run.stage("build", ["bash", str(validation / "build_ios_audit_app.sh"), str(app), "-D", "CHOICE_KEY_TRACE"],
                      timeout=360)
            created = run.stage("create", [*SIMCTL, "create", "SwiftUI Japanese IME audit", DEVICE, RUNTIME], timeout=40)
            identifier = created.read_text(encoding="utf-8").splitlines()[-1].strip()
            UUID(identifier)
            device = identifier
            run.stage("boot", [*SIMCTL, "boot", device], timeout=45)
            run.stage("boot-ready", [*SIMCTL, "bootstatus", device, "-b"], timeout=180)
            run.stage("install", [*SIMCTL, "install", device, str(app)], timeout=60)
            run.stage("launch", [*SIMCTL, "launch", device, BUNDLE, "--choice-groups-interaction"], timeout=60)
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
            if device is not None:
                run.preserve_simulator(device)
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
