"""Keep launch, process, and crash evidence for a simulator interaction fixture."""

import os
from pathlib import Path
import re
import shutil
import subprocess
import time


class SimulatorAuditProcess:
    def __init__(self, device, bundle, output):
        self.device = device
        self.bundle = bundle
        self.output = Path(output).resolve()
        self.output.mkdir(parents=True, exist_ok=True)
        self.pid = None
        self.started_at = time.time()

    def launch(self, *arguments):
        with (self.output / "launch.txt").open("w") as log:
            subprocess.run(
                ["xcrun", "simctl", "launch", "--terminate-running-process",
                 f"--stdout={self.output / 'app-stdout.log'}", f"--stderr={self.output / 'app-stderr.log'}",
                 self.device, self.bundle, *arguments, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
                stdout=log, stderr=subprocess.STDOUT, check=True, timeout=30,
            )
        result = (self.output / "launch.txt").read_text()
        match = re.search(rf"^{re.escape(self.bundle)}:\s+([1-9]\d*)$", result, re.MULTILINE)
        if not match:
            raise AssertionError(f"simctl did not report an application PID: {result.strip()}")
        self.pid = int(match.group(1))
        print(f"LAUNCH: {self.output.name} PID {self.pid}", flush=True)
        self.require_running()

    def require_running(self):
        try:
            os.kill(self.pid, 0)
        except ProcessLookupError:
            raise AssertionError(f"Audit app PID {self.pid} exited before the expected accessibility state") from None

    def ready(self):
        print(f"READY: {self.output.name} PID {self.pid} has the expected foreground controls", flush=True)

    def capture_failure(self):
        if self.pid is not None:
            self._capture("process.txt", ["ps", "-p", str(self.pid), "-o", "pid,state,etime,command"], timeout=5)
        self._capture("simulator-processes.txt", ["xcrun", "simctl", "spawn", self.device, "launchctl", "list"], timeout=10)
        self._capture(
            "simulator.log",
            ["xcrun", "simctl", "spawn", self.device, "log", "show", "--last", "2m", "--style", "compact",
             "--predicate", f'process == "ComposeFoundationAudit" OR eventMessage CONTAINS[c] "{self.bundle}"'],
            timeout=25,
        )
        self._copy_crash_reports()

    def _capture(self, filename, command, timeout):
        with (self.output / filename).open("w") as log:
            try:
                subprocess.run(command, stdout=log, stderr=subprocess.STDOUT, timeout=timeout)
            except (OSError, subprocess.TimeoutExpired) as error:
                log.write(f"Diagnostic command failed: {error}\n")

    def _copy_crash_reports(self):
        locations = [("host", Path.home() / "Library/Logs/DiagnosticReports")]
        try:
            container = Path(subprocess.check_output(
                ["xcrun", "simctl", "get_app_container", self.device, self.bundle, "data"],
                text=True, timeout=10,
            ).strip())
        except (OSError, subprocess.SubprocessError) as error:
            print(f"NOTE: Could not locate simulator crash reports: {error}", flush=True)
        else:
            containers = next((path for path in container.parents if path.name == "Containers"), None)
            if containers is not None:
                locations.append(("simulator", containers.parent / "Library/Logs/CrashReporter"))
        for source, location in locations:
            for report in location.rglob("ComposeFoundationAudit*"):
                try:
                    if report.suffix not in {".ips", ".crash"} or report.stat().st_mtime < self.started_at:
                        continue
                    destination = self.output / "crash-reports" / source
                    destination.mkdir(parents=True, exist_ok=True)
                    shutil.copy2(report, destination / report.name)
                except OSError as error:
                    print(f"NOTE: Could not copy {report.name}: {error}", flush=True)
