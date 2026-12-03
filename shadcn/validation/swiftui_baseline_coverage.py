"""Count planned SwiftUI iOS baseline and shadcn reference PNG paths."""

import argparse
import json
from pathlib import Path
import subprocess
import sys

sys.dont_write_bytecode = True

from baseline_plan import (
    NO_DIRECT_REFERENCE,
    STYLE_SOURCE_ONLY,
    baseline_path,
    configured_reference,
    reference_notice,
    screenshot_cases,
)
from capture_scope import capture_matrix


def read_git(checkout, *args):
    if not (checkout / ".git").exists():
        return None
    try:
        return subprocess.check_output(
            ["git", "-C", checkout, *args], stderr=subprocess.DEVNULL, text=True,
        ).strip()
    except (OSError, subprocess.CalledProcessError):
        return None


def reference_checkout(root):
    checkout = root / "shadcn"
    entry = (read_git(root, "ls-tree", "HEAD", "--", "shadcn") or "").split()
    expected = entry[2] if entry[:2] == ["160000", "commit"] else None
    revision = read_git(checkout, "rev-parse", "HEAD")
    if expected and not revision:
        status = "uninitialized"
    elif expected and revision != expected:
        status = "revision_mismatch"
    elif checkout.is_dir() and any(
        path.is_dir() and any(path.glob("*.png")) for path in checkout.iterdir()
    ):
        status = "available"
    else:
        status = "missing"
    return checkout, status, expected, revision


def coverage(plan, root, component=""):
    platform = "swiftui-ios"
    selected = set(capture_matrix(plan, component, platform=platform)["include"][0]["components"])
    counts = dict.fromkeys(("png", "style_source_only", "no_direct_example", "missing", "unavailable"), 0)
    notices = {STYLE_SOURCE_ONLY: "style_source_only", NO_DIRECT_REFERENCE: "no_direct_example"}
    native = root / baseline_path(plan, platform)
    upstream, status, pin, revision = reference_checkout(root)
    missing_paths = []
    planned = native_files = 0
    for slug, case, _, screenshot, _ in screenshot_cases(plan, platform):
        if slug not in selected:
            continue
        planned += 1
        native_files += (native / screenshot).is_file()
        reference = configured_reference(plan["components"][slug], case)
        if notice := reference_notice(reference):
            counts[notices[notice]] += 1
        elif status != "available":
            counts["unavailable"] += 1
        elif (upstream / screenshot).is_file():
            counts["png"] += 1
        else:
            counts["missing"] += 1
            missing_paths.append(screenshot.as_posix())
    return {
        "platform": platform,
        "components": len(selected),
        "planned_screenshot_paths": planned,
        "native_baseline_files": native_files,
        "baseline_revision": read_git(root, "rev-parse", "HEAD"),
        "upstream_source_revision": plan["upstreamRevision"],
        "reference_checkout": {"status": status, "pinned_revision": pin, "revision": revision},
        "references": counts,
        "missing_reference_paths": missing_paths,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baselines", type=Path, required=True, help="Path to a local baseline checkout.")
    parser.add_argument("--component", default="", help="Optional comma-separated component slugs.")
    args = parser.parse_args()
    root = args.baselines.resolve()
    if not root.is_dir():
        parser.error(f"Baseline checkout directory does not exist: {root}")
    plan = json.loads(Path(__file__).with_name("plan.json").read_text(encoding="utf-8"))
    try:
        result = coverage(plan, root, args.component)
    except ValueError as error:
        parser.error(str(error))
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
