"""Verify screenshot pairs and shadcn comparisons in a downloaded Review ZIP."""

import argparse
import json
from pathlib import Path, PurePosixPath
import sys
from zipfile import BadZipFile, ZipFile

from report import differences, screenshot_cases


def verify_archive(archive, platform, components, require_shadcn, plan):
    plan_cases = {}
    for component, case, theme, reference, capture in screenshot_cases(plan, platform):
        config = plan["components"][component]
        viewport = case.get("viewport", config.get("shadcnComparisonViewport", {}).get(platform, ()))
        origin = case.get("referenceOrigin", config.get("shadcnComparisonOrigin", {}).get(platform, (0, 0)))
        plan_cases[PurePosixPath(capture.as_posix())] = PurePosixPath(reference.as_posix()), viewport, origin
    captures = {"actual": {}, "repeat": {}}
    members = {}
    for member in archive.infolist():
        path = PurePosixPath(member.filename)
        if member.is_dir() or path.suffix != ".png":
            continue
        if path in members:
            raise ValueError(f"Duplicate image in archive: {path}")
        members[path] = member
        parts = path.parts
        if len(parts) >= 6 and parts[-6] == platform and parts[-5] in captures:
            offset = len(parts) - 5
        elif len(parts) >= 5 and parts[-5] == platform and parts[-4] in captures:
            offset = len(parts) - 4
        else:
            continue
        relative = PurePosixPath(*parts[offset + 1:])
        if components and relative.parts[0] not in components:
            continue
        if relative.name not in {"light.png", "dark.png"}:
            raise ValueError(f"Unexpected screenshot appearance: {path}")
        case = PurePosixPath(*parts[:offset]), relative
        captures[parts[offset]][case] = member

    actual, repeat = captures["actual"], captures["repeat"]
    if not actual:
        raise ValueError(f"No {platform} Review screenshots found")
    missing_components = components - {relative.parts[0] for root, relative in actual}
    if missing_components:
        raise ValueError(f"Missing components: {', '.join(sorted(missing_components))}")

    failures = []
    for case in sorted(actual.keys() | repeat.keys()):
        root, relative = case
        label = relative.as_posix()
        if case not in actual or case not in repeat:
            failures.append(f"Missing capture or repeat for {label}")
            continue
        with archive.open(actual[case]) as first, archive.open(repeat[case]) as second:
            mismatch = differences(first, second, None)
        if mismatch:
            failures.append(f"{label}: {mismatch}")

        if relative in plan_cases:
            reference_path, viewport, origin = plan_cases[relative]
        else:
            if len(relative.parts) == 4:
                component, variant, status, appearance = relative.parts
            else:
                component, status, appearance = relative.parts
                variant = "default"
            reference_path = PurePosixPath(component, f"{component}-{variant}-{status}-{appearance}")
            viewport, origin = (), (0, 0)

        reference = root / "shadcn" / reference_path
        comparison = root / "diff-shadcn" / reference_path
        if reference in members and comparison not in members:
            with archive.open(members[reference]) as expected, archive.open(actual[case]) as first:
                difference = differences(expected, first, None, reference_viewport=viewport, reference_origin=origin)
            if difference:
                failures.append(f"Missing shadcn comparison for {label}")
        elif require_shadcn and reference not in members:
            failures.append(f"Missing shadcn reference for {label}")

    return len(actual), failures


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("--platform", default="swiftui-ios")
    parser.add_argument("--component", action="append", default=[])
    parser.add_argument("--require-shadcn", action="store_true")
    parser.add_argument("--plan", type=Path, default=Path(__file__).with_name("plan.json"),
                        help="capture plan from the reviewed source revision")
    args = parser.parse_args()

    try:
        plan = json.loads(args.plan.read_text(encoding="utf-8"))
        with ZipFile(args.archive) as archive:
            pairs, failures = verify_archive(archive, args.platform, set(args.component), args.require_shadcn, plan)
    except (BadZipFile, KeyError, OSError, ValueError) as error:
        print(error, file=sys.stderr)
        return 1
    if failures:
        print("\n".join(failures), file=sys.stderr)
        return 1
    print(f"Verified {pairs} {args.platform} screenshot pairs and their available shadcn comparisons.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
