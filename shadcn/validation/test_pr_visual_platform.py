"""Regression coverage for the pull-request visual platform selection."""

import io
import json
import runpy
import unittest
from contextlib import redirect_stdout
from unittest.mock import patch

import pr_visual_platform as scope


REGISTRY = b'''"""Registry builder."""
SWIFT_SUPPORT_FILES = {
    "drawer": ("FoundationPresentationHeader.swift",),
}
COMPOSE_SUPPORT = {}
'''
DRAWER = REGISTRY.replace(
    b'("FoundationPresentationHeader.swift",)',
    b'("FoundationPresentationHeader.swift", "FoundationButtonStyle.swift")',
)
FIELD = REGISTRY.replace(b'\n}\n', b'\n    "field": ("FoundationLabel.swift",),\n}\n', 1)
SWIFT_FILE = "shadcn/iosApp/Sources/ComposeFoundationSwiftUI/FoundationField.swift"
COMPOSE_FILE = "shadcn/shared/src/commonMain/kotlin/Field.kt"
WORKFLOW = b"""name: Component baselines
jobs:
  capture:
    runs-on: ubuntu-24.04
    steps:
      - run: capture-components
  swift-logic:
    if: needs.baseline.outputs.has_scope
    runs-on: macos-15
    steps:
      - run: swift build

  report:
    runs-on: ubuntu-24.04
"""
SWIFT_WORKFLOW = WORKFLOW.replace(b"      - run: swift build\n", b"      - run: swift build\n      - run: test-swiftui\n")

CAPTURE = b"""#!/usr/bin/env bash
if [[ "$platform" == swiftui-ios ]]; then
  build-ios-app
fi

capture_ios_group() {
  run-simulator
}

if [[ "$platform" == swiftui-ios ]]; then
  capture_ios_group
fi
run-platform-report
"""
SWIFT_CAPTURE = CAPTURE.replace(b"  build-ios-app\n", b"  build-ios-app\n  stage-assets\n").replace(
    b"  run-simulator\n", b"  run-simulator\n  run-ios-review\n"
)


class VisualPlatformTest(unittest.TestCase):
    def selected(self, paths, *, registry=FIELD, mode=b"100644",
                 parents=b"base head", checkout=b"merge", shared_plan=False, github_ref=None,
                 workflow=SWIFT_WORKFLOW, capture=SWIFT_CAPTURE, capture_mode=b"100644"):
        plan = {"platforms": {"swiftui-ios": "automated", "cmp-android": "automated"}, "components": {}}
        changed_plan = {
            **plan, "components": {"field": {"platforms": ["cmp-android" if shared_plan else "swiftui-ios"]}},
        }
        first_parent = parents.decode().split()[0]
        results = {
            ("rev-parse", "HEAD"): checkout,
            ("show", "-s", "--format=%P", "merge"): parents,
            ("diff", "--no-renames", "--name-only", "-z", first_parent, "merge", "--"):
                b"\0".join(path.encode() for path in paths) + b"\0",
            ("ls-tree", first_parent, "--", scope.REGISTRY): b"100644 blob previous",
            ("ls-tree", "merge", "--", scope.REGISTRY): mode + b" blob current",
            ("show", f"{first_parent}:{scope.REGISTRY}"): REGISTRY,
            ("show", f"merge:{scope.REGISTRY}"): registry,
            ("show", f"{first_parent}:{scope.PLAN}"): json.dumps(plan).encode(),
            ("show", f"merge:{scope.PLAN}"): json.dumps(changed_plan).encode(),
            ("ls-tree", first_parent, "--", scope.COMPONENT_WORKFLOW): b"100644 blob previous",
            ("ls-tree", "merge", "--", scope.COMPONENT_WORKFLOW): b"100644 blob current",
            ("show", f"{first_parent}:{scope.COMPONENT_WORKFLOW}"): WORKFLOW,
            ("show", f"merge:{scope.COMPONENT_WORKFLOW}"): workflow,
            ("ls-tree", first_parent, "--", scope.CAPTURE_SCRIPT): b"100644 blob previous",
            ("ls-tree", "merge", "--", scope.CAPTURE_SCRIPT): capture_mode + b" blob current",
            ("show", f"{first_parent}:{scope.CAPTURE_SCRIPT}"): CAPTURE,
            ("show", f"merge:{scope.CAPTURE_SCRIPT}"): capture,
        }
        with patch.object(scope, "git", side_effect=lambda *args: results[args]):
            return scope.selected_platform("merge", "base", "head", github_ref)

    def test_field_and_drawer_dependencies_keep_their_swiftui_scope(self):
        for registry in (FIELD, DRAWER):
            with self.subTest(registry=registry):
                self.assertEqual(self.selected([SWIFT_FILE, scope.REGISTRY], registry=registry), scope.SWIFTUI)
        self.assertEqual(self.selected([scope.REGISTRY]), scope.SWIFTUI)

    def test_other_registry_changes_run_all_platforms(self):
        invalid_changes = (
            FIELD.replace(b"COMPOSE_SUPPORT = {}", b"COMPOSE_SUPPORT = {'field': ['new.kt']}"),
            FIELD.replace(b'("FoundationLabel.swift",)', b'get_files()'),
            FIELD.replace(b'("FoundationLabel.swift",)', b'("../FoundationLabel.swift",)'),
            FIELD.replace(b'"field": ("FoundationLabel.swift",),',
                          b'"drawer": ("FoundationLabel.swift",),'),
            FIELD + b"SWIFT_SUPPORT_FILES = {}\n",
            FIELD + b"SWIFT_SUPPORT_FILES['field'] += functions()\n",
            FIELD[:-2],
        )
        for registry in invalid_changes:
            with self.subTest(registry=registry):
                self.assertEqual(self.selected([SWIFT_FILE, scope.REGISTRY], registry=registry), "")
        for mode in (b"100755", b"120000", b""):
            with self.subTest(mode=mode):
                self.assertEqual(self.selected([SWIFT_FILE, scope.REGISTRY], mode=mode), "")

    def test_shared_paths_and_plan_edits_run_all_platforms(self):
        self.assertEqual(self.selected([SWIFT_FILE, scope.REGISTRY, COMPOSE_FILE]), "")
        self.assertEqual(self.selected([SWIFT_FILE, scope.REGISTRY, scope.PLAN], shared_plan=True), "")
        self.assertEqual(self.selected([SWIFT_FILE, scope.REGISTRY, scope.PLAN]), scope.SWIFTUI)
        self.assertEqual(self.selected([SWIFT_FILE]), scope.SWIFTUI)
        self.assertEqual(self.selected(["docs/swiftui-parity-audit.md"]), "")

    def test_swift_logic_step_changes_keep_swiftui_scope(self):
        paths = [SWIFT_FILE, scope.COMPONENT_WORKFLOW, ".claude/AGENTS.md", *scope.SCOPE_FILES]
        self.assertEqual(self.selected(paths), scope.SWIFTUI)
        self.assertEqual(self.selected([scope.COMPONENT_WORKFLOW]), scope.SWIFTUI)
        self.assertEqual(self.selected(list(scope.SCOPE_FILES)), "")
        self.assertEqual(self.selected([*paths, COMPOSE_FILE]), "")

    def test_shared_or_unrecognized_workflow_edits_keep_the_full_matrix(self):
        for workflow in (
            SWIFT_WORKFLOW.replace(b"capture-components", b"capture-other-components"),
            SWIFT_WORKFLOW.replace(b"if: needs.baseline.outputs.has_scope", b"if: always()"),
            SWIFT_WORKFLOW.replace(b"runs-on: macos-15", b"runs-on: macos-latest"),
            SWIFT_WORKFLOW.replace(b"  swift-logic:", b"  renamed-swift-logic:"),
        ):
            with self.subTest(workflow=workflow):
                self.assertEqual(self.selected([SWIFT_FILE, scope.COMPONENT_WORKFLOW], workflow=workflow), "")

    def test_swiftui_capture_setup_and_simulator_changes_keep_swiftui_scope(self):
        paths = [SWIFT_FILE, scope.CAPTURE_SCRIPT]
        self.assertEqual(self.selected(paths), scope.SWIFTUI)

    def test_shared_or_unrecognized_capture_changes_keep_the_full_matrix(self):
        paths = [SWIFT_FILE, scope.CAPTURE_SCRIPT]
        for capture in (
            SWIFT_CAPTURE.replace(b"run-platform-report", b"run-other-report"),
            SWIFT_CAPTURE.replace(b'if [[ "$platform" == swiftui-ios ]]; then', b'if true; then', 1),
            SWIFT_CAPTURE.replace(b"  capture_ios_group", b"  other_handler"),
            SWIFT_CAPTURE.replace(b"capture_ios_group() {", b"new_capture_ios_group() {"),
        ):
            with self.subTest(capture=capture):
                self.assertEqual(self.selected(paths, capture=capture), "")
        self.assertEqual(self.selected(paths, capture_mode=b"100755"), "")

    def test_merge_must_be_the_checked_out_pr_with_matching_parents(self):
        paths = [SWIFT_FILE, scope.REGISTRY]
        self.assertEqual(self.selected(paths, checkout=b"head"), "")
        self.assertEqual(self.selected(paths, parents=b"another-base head"), "")
        self.assertEqual(self.selected(paths, parents=b"head base"), "")

    def test_generated_merge_uses_actual_first_parent_when_event_base_is_stale(self):
        args = {"parents": b"current-base head", "github_ref": "refs/pull/102/merge"}
        paths = [SWIFT_FILE, scope.REGISTRY, scope.PLAN]
        self.assertEqual(self.selected(paths, **args), scope.SWIFTUI)
        self.assertEqual(self.selected([*paths, COMPOSE_FILE], **args), "")
        self.assertEqual(self.selected(paths, shared_plan=True, **args), "")
        for ref in ("refs/heads/main", "refs/pull/102/head"):
            self.assertEqual(self.selected(paths, parents=args["parents"], github_ref=ref), "")
        self.assertEqual(self.selected(paths, parents=b"current-base other-head", github_ref=args["github_ref"]), "")

    def test_non_pr_events_do_not_classify(self):
        for event in ("workflow_dispatch", "pull_request_target", "push"):
            with self.subTest(event=event), patch.dict(scope.os.environ, {"GITHUB_EVENT_NAME": event}):
                with patch("subprocess.check_output") as run_git, redirect_stdout(io.StringIO()) as output:
                    runpy.run_path(scope.__file__, run_name="__main__")
                run_git.assert_not_called()
                self.assertEqual(output.getvalue(), "")


if __name__ == "__main__":
    unittest.main()
