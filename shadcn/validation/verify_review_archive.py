"""Verify screenshot pairs and shadcn comparisons in a downloaded Review ZIP."""

import argparse
from pathlib import Path, PurePosixPath
import sys
from zipfile import BadZipFile, ZipFile

from report import differences


def verify_archive(archive, platform, components, require_shadcn):
    captures = {"actual": {}, "repeat": {}}
    members = set()
    for member in archive.infolist():
        path = PurePosixPath(member.filename)
        if member.is_dir() or path.suffix != ".png":
            continue
        if path in members:
            raise ValueError(f"Duplicate image in archive: {path}")
        members.add(path)
        parts = path.parts
        if len(parts) < 6 or parts[-6] != platform or parts[-5] not in captures:
            continue
        component, variant, status, appearance = parts[-4:]
        if components and component not in components:
            continue
        if appearance not in {"light.png", "dark.png"}:
            raise ValueError(f"Unexpected screenshot appearance: {path}")
        case = path.parents[4], component, variant, status, appearance
        captures[parts[-5]][case] = member

    actual, repeat = captures["actual"], captures["repeat"]
    if not actual:
        raise ValueError(f"No {platform} Review screenshots found")
    missing_components = components - {case[1] for case in actual}
    if missing_components:
        raise ValueError(f"Missing components: {', '.join(sorted(missing_components))}")

    failures = []
    for case in sorted(actual.keys() | repeat.keys()):
        root, component, variant, status, appearance = case
        label = "/".join((component, variant, status, appearance))
        if case not in actual or case not in repeat:
            failures.append(f"Missing capture or repeat for {label}")
            continue
        with archive.open(actual[case]) as first, archive.open(repeat[case]) as second:
            mismatch = differences(first, second, None)
        if mismatch:
            failures.append(f"{label}: {mismatch}")

        filename = f"{component}-{variant}-{status}-{appearance}"
        reference = root / "shadcn" / component / filename
        comparison = root / "diff-shadcn" / component / filename
        if reference in members and comparison not in members:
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
    args = parser.parse_args()

    try:
        with ZipFile(args.archive) as archive:
            pairs, failures = verify_archive(archive, args.platform, set(args.component), args.require_shadcn)
    except (BadZipFile, OSError, ValueError) as error:
        print(error, file=sys.stderr)
        return 1
    if failures:
        print("\n".join(failures), file=sys.stderr)
        return 1
    print(f"Verified {pairs} {args.platform} screenshot pairs and their available shadcn comparisons.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
