"""Resolve baseline paths and upstream references from the screenshot plan."""

from pathlib import Path


NO_DIRECT_REFERENCE = "无直接对应示例"
STYLE_SOURCE_ONLY = "仅样式源码"


def configured_reference(component, case):
    return case.get("reference", component.get("reference", ""))


def reference_notice(reference):
    if reference is None:
        return NO_DIRECT_REFERENCE
    if reference.endswith(".css"):
        return STYLE_SOURCE_ONLY
    return None


def reference_source_url(revision, reference):
    return f"https://github.com/shadcn-ui/ui/blob/{revision}/{reference}"


def baseline_path(plan, platform):
    return Path(plan["baseline"].get("paths", {}).get(platform, platform))


def screenshot_cases(plan, platform):
    for component, config in plan["components"].items():
        cases = config.get("platformCases", {}).get(platform)
        if cases is None:
            cases = [{
                "variant": config["variant"],
                "status": config.get("platformStatus", {}).get(platform, config["status"]),
            }]
        for case in cases:
            variant, status = case["variant"], case["status"]
            for theme in ("light", "dark"):
                screenshot = Path(component, f"{component}-{variant}-{status}-{theme}.png")
                capture = (Path(component, variant, status, f"{theme}.png")
                           if "viewport" in case else Path(component, "initial", f"{theme}.png"))
                yield component, case, theme, screenshot, capture
