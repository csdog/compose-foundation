"""Verify each SwiftUI registry item with only the files installed for that item."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile


REGISTRY_BUILDER = Path(__file__).resolve().parents[2] / "registry" / "build.py"
TARGETS = (
    ("iphonesimulator", "arm64-apple-ios14.0-simulator"),
    ("macosx", "arm64-apple-macos11.0"),
)


def generate_registry(destination):
    # Use the public registry generator's SwiftUI path without writing the Kotlin registries.
    sys.dont_write_bytecode = True
    spec = importlib.util.spec_from_file_location("registry_builder", REGISTRY_BUILDER)
    builder = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(builder)
    entries = builder.kotlin_entries(builder.load_sources())
    builder.write_registry(destination, "compose-foundation-swiftui", builder.swiftui_items(entries))


def check_item(registry, installs, compiler, target_options, slug):
    files = json.loads((registry / f"{slug}.json").read_text())["files"]
    installed = installs / slug
    written = set()
    for file in files:
        target = Path(file["target"])
        relative = Path(*target.parts[1:])
        if target.parts[:1] != ("~",) or not relative.parts or ".." in relative.parts:
            raise ValueError(f"{slug}: invalid installation path {target}")
        if relative in written:
            raise ValueError(f"{slug}: duplicate installation path {target}")
        local = installed / relative
        local.parent.mkdir(parents=True, exist_ok=True)
        local.write_text(file["content"], encoding="utf-8")
        written.add(relative)

    source_root = installed / "Sources" / "ComposeFoundationSwiftUI"
    sources = sorted(str(source) for source in source_root.glob("*.swift"))
    if not sources:
        raise ValueError(f"{slug}: no Swift source files in {source_root}")

    failures = []
    for target, options in target_options:
        command = [
            *compiler, *options, "-target", target, "-parse-as-library",
            "-swift-version", "6", "-module-name", "ComposeFoundationSwiftUI", *sources,
        ]
        result = subprocess.run(command, capture_output=True, text=True)
        if result.returncode:
            failures.append(f"{slug} ({target})\n{result.stderr.strip()}")
    return len(sources), failures


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--parse-only", action="store_true", help="Check syntax without the Apple SDKs.")
    parser.add_argument("--swiftc", default="swiftc", help="Path to the Swift 6 compiler.")
    args = parser.parse_args()

    with tempfile.TemporaryDirectory(prefix="swiftui-registry-") as directory:
        root = Path(directory)
        registry = root / "registry"
        generate_registry(registry)
        metadata = json.loads((registry / "registry.json").read_text())
        slugs = [item["name"] for item in metadata["items"]]
        if len(set(slugs)) != len(slugs):
            parser.error("Duplicate SwiftUI registry slugs.")

        mode = "-parse" if args.parse_only else "-typecheck"
        compiler = [args.swiftc, mode, "-module-cache-path", str(root / "modules")]
        target_options = []
        for sdk, target in TARGETS:
            options = []
            if not args.parse_only:
                sdk_path = subprocess.check_output(["xcrun", "--sdk", sdk, "--show-sdk-path"], text=True).strip()
                options = ["-sdk", sdk_path]
            target_options.append((target, options))

        # Keep the compiler and its shared SDK module cache within the runner's capacity.
        with ThreadPoolExecutor(max_workers=2) as pool:
            audits = [
                pool.submit(check_item, registry, root / "installed", compiler, target_options, slug)
                for slug in slugs
            ]
            results = [audit.result() for audit in audits]

    source_count = sum(count for count, _ in results)
    failures = [failure for _, errors in results for failure in errors]
    if failures:
        print("\n\n".join(failures), file=sys.stderr)
        return 1

    print(f"PASS: {len(slugs)} SwiftUI registry items, {source_count} installed source files, "
          f"{mode.removeprefix('-')} for iOS 14 and macOS 11 targets")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
