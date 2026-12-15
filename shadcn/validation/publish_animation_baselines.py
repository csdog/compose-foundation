"""Copy complete animation frame sequences into a baseline repository checkout."""

import argparse
from pathlib import Path

from PIL import Image

from animation_baseline import PLAN, baseline_case_path, sampling_timeline
from report import copy_image


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("case", choices=PLAN["cases"])
    parser.add_argument("--platform", choices=["all", *PLAN["platforms"]], default="all")
    parser.add_argument("--candidates", type=Path, required=True)
    parser.add_argument("--baselines", type=Path, required=True)
    args = parser.parse_args()

    checkout = args.baselines.resolve(strict=True)
    candidates = args.candidates.resolve(strict=True)
    files_to_publish = []
    platforms = PLAN["platforms"] if args.platform == "all" else [args.platform]
    for platform in platforms:
        artifact = candidates / f"animation-candidate-{platform}-{args.case}"
        _, _, names = sampling_timeline(platform, args.case)
        expected = {f"{name}.png" for name in names}
        found = {entry.name for entry in artifact.iterdir()}
        if found != expected:
            raise ValueError(
                f"{artifact.name} has missing frames {sorted(expected - found)} "
                f"and unexpected entries {sorted(found - expected)}"
            )

        frame_size = None
        destination = Path("animations") / baseline_case_path(platform, args.case)
        for name in names:
            source = artifact / f"{name}.png"
            relative = destination / source.name
            target = checkout / relative
            if not source.resolve().is_relative_to(candidates):
                raise ValueError(f"Frame resolves outside the candidate directory: {source}")
            if not target.resolve().is_relative_to(checkout):
                raise ValueError(f"Frame resolves outside the baseline checkout: {target}")
            with Image.open(source, formats=["PNG"]) as image:
                if frame_size is not None and image.size != frame_size:
                    raise ValueError(f"Unexpected frame size in {source}: {image.size}, expected {frame_size}")
                frame_size = image.size
                image.verify()
            files_to_publish.append((source, target, relative))

    for source, target, relative in files_to_publish:
        copy_image(source, target)
        print(relative.as_posix())


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, SyntaxError) as error:
        raise SystemExit(str(error)) from error
