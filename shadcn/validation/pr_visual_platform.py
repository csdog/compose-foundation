"""Limit PR visual regression to SwiftUI when the tested merge only affects SwiftUI."""

import ast
import json
import os
import re
import subprocess
import sys

PLAN = "shadcn/validation/plan.json"
REGISTRY = "shadcn/registry/build.py"
COMPONENT_WORKFLOW = ".github/workflows/component-baselines.yml"
CAPTURE_SCRIPT = "shadcn/validation/capture.sh"
SWIFTUI = "swiftui-ios"
PLATFORM_OVERRIDES = (
    "platformCases", "platformStatus", "shadcnComparisonViewport", "shadcnComparisonOrigin",
)
PARITY_RECORDS = {
    ".claude/AGENTS.md",
    "docs/swiftui-parity-audit.md", "docs/swiftui-parity-plan.md", "docs/swiftui-parity-progress.md",
}


SCOPE_FILES = {"shadcn/validation/pr_visual_platform.py", "shadcn/validation/test_pr_visual_platform.py"}
SWIFT_LOGIC_STEPS = re.compile(
    rb"^  swift-logic:\n(?: {4,}[^\n]*\n|\n)*?    steps:\n"
    rb"(?P<steps>(?: {6,}[^\n]*\n|\n)+)",
    re.MULTILINE,
)


SWIFT_CAPTURE_SETUP = re.compile(
    rb'^if \[\[ "\$platform" == swiftui-ios \]\]; then\n'
    rb'(?P<setup>(?:  [^\n]*\n)+)^fi\n\n'
    rb'^capture_ios_group\(\) \{\n(?P<group>(?:  [^\n]*\n)+)^\}\n',
    re.MULTILINE,
)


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


def registry_outside_swift_support(source):
    """Return the source around the one static Swift support dictionary."""
    try:
        assignments = [
            statement.value for statement in ast.parse(source).body
            if isinstance(statement, ast.Assign)
            and len(statement.targets) == 1
            and isinstance(statement.targets[0], ast.Name)
            and statement.targets[0].id == "SWIFT_SUPPORT_FILES"
        ]
        if len(assignments) != 1 or not isinstance(assignments[0], ast.Dict):
            return None
        dictionary = assignments[0]
        support = ast.literal_eval(dictionary)
    except (SyntaxError, TypeError, ValueError, RecursionError):
        return None
    if len(support) != len(dictionary.keys) or any(
        not isinstance(slug, str) or not re.fullmatch(r"[a-z0-9]+(?:-[a-z0-9]+)*", slug)
        or not isinstance(files, tuple) or any(
            not isinstance(file, str) or not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*\.swift", file)
            for file in files
        )
        for slug, files in support.items()
    ):
        return None

    lines = source.splitlines(keepends=True)
    first, last = dictionary.lineno - 1, dictionary.end_lineno - 1
    return (
        b"".join(lines[:first]) + lines[first][:dictionary.col_offset],
        lines[last][dictionary.end_col_offset:] + b"".join(lines[last + 1:]),
    )


def registry_projection(revision):
    mode = git("ls-tree", revision, "--", REGISTRY).split(b" ", 1)[0]
    if mode not in {b"100644", b"100755"}:
        return None
    shared_source = registry_outside_swift_support(git("show", f"{revision}:{REGISTRY}"))
    if shared_source is None:
        return None
    return mode, shared_source


def workflow_projection(revision):
    mode = git("ls-tree", revision, "--", COMPONENT_WORKFLOW).split(b" ", 1)[0]
    if mode != b"100644":
        return None
    source = git("show", f"{revision}:{COMPONENT_WORKFLOW}")
    matches = list(SWIFT_LOGIC_STEPS.finditer(source))
    if len(matches) != 1:
        return None
    first, last = matches[0].span("steps")
    # Compare everything outside SwiftUI's step list, including the job's
    # platform guard, permissions, runners, shared jobs, and publish workflow.
    return source[:first], source[last:]


def capture_projection(revision):
    mode = git("ls-tree", revision, "--", CAPTURE_SCRIPT).split(b" ", 1)[0]
    if mode not in {b"100644", b"100755"}:
        return None
    source = git("show", f"{revision}:{CAPTURE_SCRIPT}")
    matches = list(SWIFT_CAPTURE_SETUP.finditer(source))
    if len(matches) != 1:
        return None
    match = matches[0]
    setup_start, setup_end = match.span("setup")
    group_start, group_end = match.span("group")
    return mode, source[:setup_start], source[setup_end:group_start], source[group_end:]


def selected_platform(revision, base, head, github_ref=None):
    if not revision or not base or not head:
        return ""
    if git("rev-parse", "HEAD").decode().strip() != revision:
        return ""
    parents = git("show", "-s", "--format=%P", revision).decode().split()
    if len(parents) != 2 or parents[1] != head:
        return ""
    tested_base = parents[0]
    # GitHub can refresh refs/pull/<number>/merge after the event's base SHA
    # was recorded. Scope the actual generated merge against its first parent.
    if tested_base != base and not re.fullmatch(r"refs/pull/[1-9][0-9]*/merge", github_ref or ""):
        return ""
    paths = [os.fsdecode(path) for path in git(
        "diff", "--no-renames", "--name-only", "-z", tested_base, revision, "--",
    ).split(b"\0") if path]
    swiftui_changes = [path for path in paths if path.startswith("shadcn/iosApp/")]
    allowed = PARITY_RECORDS | {PLAN, REGISTRY, COMPONENT_WORKFLOW, CAPTURE_SCRIPT} | SCOPE_FILES
    if any(path not in allowed and path not in swiftui_changes for path in paths):
        return ""
    if not swiftui_changes and not {PLAN, REGISTRY, COMPONENT_WORKFLOW}.intersection(paths):
        return ""
    if COMPONENT_WORKFLOW in paths:
        previous_workflow = workflow_projection(tested_base)
        current_workflow = workflow_projection(revision)
        if previous_workflow is None or previous_workflow != current_workflow:
            return ""
    if CAPTURE_SCRIPT in paths:
        previous_capture = capture_projection(tested_base)
        current_capture = capture_projection(revision)
        if previous_capture is None or previous_capture != current_capture:
            return ""
    if REGISTRY in paths:
        previous_registry = registry_projection(tested_base)
        current_registry = registry_projection(revision)
        if previous_registry is None or previous_registry != current_registry:
            return ""
    if PLAN in paths:
        previous = json.loads(git("show", f"{tested_base}:{PLAN}"))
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
                os.environ.get("GITHUB_REF"),
            ))
        except (subprocess.CalledProcessError, ValueError, KeyError, TypeError, AttributeError):
            print("::warning::Could not verify PR visual scope. Running all platforms.", file=sys.stderr)
