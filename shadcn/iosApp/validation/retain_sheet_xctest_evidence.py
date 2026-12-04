"""Keep the exact XCTest-launched app's scene journal and symbolicated crash frames."""

import json
from pathlib import Path
import re
import sys

from simulator_launch_diagnostics import _process_alive, symbolicate_sheet_launch


def retain(bundle, output):
    container = Path((output / "container.log").read_text().strip())
    if not container.is_absolute() or not container.is_dir():
        print("The native test app did not expose a readable data container", file=sys.stderr)
        return
    started = int((output / "test-started-at.txt").read_text())
    launch = output / "launch"
    launch.mkdir()
    for role in ("uikit", "stock", "attachment"):
        checkpoint = container / "Documents" / f"sheet-launch-{role}.log"
        if not checkpoint.is_file():
            continue
        text = checkpoint.read_text()
        artifacts = launch / role
        artifacts.mkdir()
        (artifacts / "lifecycle.log").write_text(text)
        matches = re.findall(r"^\S+ pid=(\d+) main$", text, re.MULTILINE)
        if len(matches) != 1:
            continue
        pid = int(matches[0])
        process = {"launchPID": pid, "launchWallTime": started, "auditProcessAlive": _process_alive(pid)}
        (artifacts / "process.json").write_text(json.dumps(process, indent=2) + "\n")
    symbolicate_sheet_launch(bundle, container, launch, output / "symbols")


if __name__ == "__main__":
    bundle, output = sys.argv[1:]
    retain(bundle, Path(output))
