"""Select screenshot and animation publication scopes for Component baselines."""

import json
import os
from pathlib import Path

RUNNERS = {
    "cmp-web": "ubuntu-24.04",
    "cmp-android": "ubuntu-24.04",
    "cmp-ios": "macos-15",
    "cmp-desktop": "ubuntu-24.04",
    "jetpack-compose": "ubuntu-24.04",
    "swiftui-ios": "macos-15",
}
ANIMATION_LABELS = {
    "publish:sheet": "all",
    "publish:swiftui:sheet": "swiftui-ios",
}


def capture_matrix(plan, component="", labels=None, platform=""):
    components = plan["components"]
    platforms = {name: RUNNERS[name] for name, mode in plan["platforms"].items() if mode == "automated"}
    supported = {
        slug: set(platforms).intersection(config.get("platforms", platforms))
        for slug, config in components.items()
    }
    selected = {name: set() for name in platforms}
    if labels is None:
        slugs = [slug.strip() for slug in component.split(",")] if component else components
        if platform not in ("", "all") and platform not in platforms:
            raise ValueError(f"No automated capture for platform {platform!r}")
        for slug in slugs:
            if slug not in components:
                raise ValueError(f"Unknown component {slug!r}. Enter slugs such as popover or button,tabs.")
            for name in supported[slug]:
                if platform in ("", "all", name):
                    selected[name].add(slug)
    else:
        for label in labels:
            if not label.startswith("publish:"):
                continue
            target = label.removeprefix("publish:")
            swiftui_only = target.startswith("swiftui:")
            slug = target.removeprefix("swiftui:")
            if slug not in supported and label not in ANIMATION_LABELS:
                raise ValueError(f"Unknown baseline publication label: {label!r}")
            destinations = supported.get(slug, set())
            if swiftui_only:
                destinations = destinations & {"swiftui-ios"}
            if not destinations and label not in ANIMATION_LABELS:
                raise ValueError(f"No automated capture for publication label {label!r}")
            for name in destinations:
                selected[name].add(slug)

    include = [
        {"platform": name, "runner": runner, "components": [slug for slug in components if slug in selected[name]]}
        for name, runner in platforms.items()
        if selected[name]
    ]
    if labels is None and not include:
        raise ValueError(f"No automated cases for {component or 'the selected components'} on {platform or 'any platform'}")
    return {"include": include}


if __name__ == "__main__":
    plan = json.loads(Path(__file__).with_name("plan.json").read_text())
    labels = None
    if os.environ["GITHUB_EVENT_NAME"] == "pull_request_target":
        event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())
        labels = [label["name"] for label in event["pull_request"]["labels"]]
    matrix = capture_matrix(plan, os.environ.get("COMPONENT", ""), labels, os.environ.get("CAPTURE_PLATFORM", ""))
    print(f"matrix={json.dumps(matrix, separators=(',', ':'))}")
    print(f"has_scope={str(bool(matrix['include'])).lower()}")
    if labels is not None:
        animation_platforms = {ANIMATION_LABELS[label] for label in labels if label in ANIMATION_LABELS}
        animation = "all" if "all" in animation_platforms else next(iter(animation_platforms), "")
        print(f"animation={animation}")
