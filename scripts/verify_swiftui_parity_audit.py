#!/usr/bin/env python3
"""Check that the SwiftUI audit has exactly one row for every registry item."""

from collections import Counter
import argparse
import json
from pathlib import Path
import re
import runpy
import subprocess
import sys
from tempfile import TemporaryDirectory


ROOT = Path(__file__).resolve().parents[1]
AUDIT = ROOT / "docs/swiftui-parity-audit.md"
REGISTRY_BUILDER = ROOT / "shadcn/registry/build.py"
VALIDATION = ROOT / "shadcn/validation"
AUDIT_ROW = re.compile(r"^\|\s*([a-z0-9]+(?:-[a-z0-9]+)*)\s*\|\s*(.*?)\s*\|$")


def audit_slugs(markdown: str) -> list[str]:
    _, heading, section = markdown.partition("\n## 各条目\n")
    if not heading:
        raise ValueError("The SwiftUI audit is missing its component table heading")
    slugs = []
    for line in section.partition("\n## ")[0].splitlines():
        match = AUDIT_ROW.fullmatch(line)
        if match:
            slug, description = match.groups()
            if not description:
                raise ValueError(f"Empty SwiftUI audit row: {slug}")
            slugs.append(slug)
    return slugs


def check_rows(audited: list[str], registered: list[str]) -> list[str]:
    audit_counts = Counter(audited)
    registry_counts = Counter(registered)
    problems = []
    for label, slugs in (
        ("Missing audit rows", registry_counts.keys() - audit_counts.keys()),
        ("Unregistered audit rows", audit_counts.keys() - registry_counts.keys()),
        ("Duplicate audit rows", [slug for slug, count in audit_counts.items() if count > 1]),
        ("Duplicate registry items", [slug for slug, count in registry_counts.items() if count > 1]),
    ):
        if slugs:
            problems.append(f"{label}: {', '.join(sorted(slugs))}")
    return problems


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--show-ios-ci-scope", action="store_true",
                        help="also show which registry items the current plan captures in iOS CI")
    args = parser.parse_args()
    audited = audit_slugs(AUDIT.read_text(encoding="utf-8"))
    with TemporaryDirectory(prefix="swiftui-parity-registry-") as directory:
        subprocess.run([sys.executable, str(REGISTRY_BUILDER), "--output", directory], check=True, cwd=ROOT)
        registry = json.loads((Path(directory) / "swiftui/registry.json").read_text(encoding="utf-8"))
    registered = [item["name"] for item in registry["items"]]
    problems = check_rows(audited, registered)
    if problems:
        print("\n".join(problems), file=sys.stderr)
        return 1
    print(f"SwiftUI audit has one row for each of the {len(registered)} registry items.")
    if args.show_ios_ci_scope:
        capture_matrix = runpy.run_path(str(VALIDATION / "capture_scope.py"))["capture_matrix"]
        plan = json.loads((VALIDATION / "plan.json").read_text(encoding="utf-8"))
        matrix = capture_matrix(plan, platform="swiftui-ios")
        selected = {slug for entry in matrix["include"] for slug in entry["components"]}
        in_registry = sorted(selected.intersection(registered))
        print(f"iOS CI selects {len(in_registry)}/{len(registered)} SwiftUI registry items: {', '.join(in_registry)}.")
        extra_cases = sorted(selected.difference(registered))
        if extra_cases:
            print(f"Additional iOS CI capture cases: {', '.join(extra_cases)}.")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except ValueError as error:
        raise SystemExit(str(error)) from None
