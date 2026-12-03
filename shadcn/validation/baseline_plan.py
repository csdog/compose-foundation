"""Resolve baseline paths and upstream references from the screenshot plan."""

from pathlib import Path


def configured_reference(component, case):
    return case.get("reference", component.get("reference", ""))


def reference_notice(reference):
    if reference is None:
        return "无直接对应示例"
    if reference.endswith(".css"):
        return "仅样式源码"
    return None


def reference_source_url(revision, reference):
    return f"https://github.com/shadcn-ui/ui/blob/{revision}/{reference}"


def baseline_path(plan, platform):
    return Path(plan["baseline"].get("paths", {}).get(platform, platform))
