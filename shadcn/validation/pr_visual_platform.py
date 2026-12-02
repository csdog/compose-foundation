"""Limit PR visual regression to SwiftUI when the tested merge only affects SwiftUI."""

import json
import os
import subprocess
import sys

PLAN = "shadcn/validation/plan.json"
SWIFTUI = "swiftui-ios"
PLATFORM_OVERRIDES = (
    "platformCases", "platformStatus", "shadcnComparisonViewport", "shadcnComparisonOrigin",
)
PARITY_RECORDS = {
    "docs/swiftui-parity-audit.md", "docs/swiftui-parity-plan.md", "docs/swiftui-parity-progress.md",
}


def git(*args):
    return subprocess.check_output(["git", *args], stderr=subprocess.DEVNULL)


def shared_plan(plan):
    globals_ = {key: value for key, value in plan.items() if key != "components"}
    other_platforms = {
        platform for platform, mode in plan["platforms"].items()
        if platform != SWIFTUI and mode == "automated"
    }
    components = []
    for slug, config in plan["components"].items():
        if not other_platforms.intersection(config.get("platforms", other_platforms)):
            continue
        shared = config.copy()
        for key in PLATFORM_OVERRIDES:
            if key not in shared:
                continue
            overrides = shared[key]
            if isinstance(overrides, dict):
                shared[key] = {name: value for name, value in overrides.items() if name != SWIFTUI}
                if not shared[key]:
                    del shared[key]
        components.append((slug, shared))
    return globals_, components


def selected_platform(revision, base, head):
    if not revision or not base or not head:
        return ""
    if git("rev-parse", "HEAD").decode().strip() != revision:
        return ""
    parents = git("show", "-s", "--format=%P", revision).decode().split()
    if parents != [base, head]:
        return ""
    paths = [os.fsdecode(path) for path in git(
        "diff", "--no-renames", "--name-only", "-z", base, revision, "--",
    ).split(b"\0") if path]
    swiftui_changes = [path for path in paths if path.startswith("shadcn/iosApp/")]
    if any(path != PLAN and path not in PARITY_RECORDS and path not in swiftui_changes for path in paths):
        return ""
    if not swiftui_changes and PLAN not in paths:
        return ""
    if PLAN in paths:
        previous = json.loads(git("show", f"{base}:{PLAN}"))
        current = json.loads(git("show", f"{revision}:{PLAN}"))
        if shared_plan(previous) != shared_plan(current):
            return ""
    return SWIFTUI


if __name__ == "__main__":
    if os.environ.get("GITHUB_EVENT_NAME") == "pull_request":
        try:
            print(selected_platform(
                os.environ.get("GITHUB_SHA"),
                os.environ.get("PR_BASE_SHA"),
                os.environ.get("PR_HEAD_SHA"),
            ))
        except (subprocess.CalledProcessError, ValueError, KeyError, TypeError, AttributeError):
            print("::warning::Could not verify PR visual scope. Running all platforms.", file=sys.stderr)
