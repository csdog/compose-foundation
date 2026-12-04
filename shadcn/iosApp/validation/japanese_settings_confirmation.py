"""Identify the native confirmation for the selected Japanese Romaji layout."""

import json
from pathlib import Path
import subprocess


ADD_KEYBOARD = ("Add New Keyboard…", "Add New Keyboard...", "Add New Keyboard")


def settings_navigation(entries, name):
    apps = [row for row in entries if row.get("type") == "Application" and row.get("AXLabel") == "Settings"]
    bars = [row for row in entries if row.get("role_description") == "Nav bar" and row.get("AXUniqueId") == name]
    if len(apps) != 1 or len(bars) != 1 or apps[0].get("pid") != bars[0].get("pid"):
        return None
    return apps[0]["frame"], bars[0]["frame"]


def selected_romaji_pane(entries):
    pane = settings_navigation(entries, "Japanese")
    layouts = [
        (row["AXUniqueId"].split("@", 1)[0], "Selected" in (row.get("traits") or []))
        for row in entries if row.get("enabled") and (row.get("AXUniqueId") or "").startswith("ja_JP-")
    ]
    if pane and sorted(layouts) == [("ja_JP-HWR", False), ("ja_JP-Kana", False), ("ja_JP-Romaji", True)]:
        return pane
    return None


def romaji_installed(entries):
    labels = {row.get("AXLabel") for row in entries if row.get("type") != "Application"}
    return (settings_navigation(entries, "Keyboards") is not None and not labels.isdisjoint(ADD_KEYBOARD)
            and any((row.get("AXUniqueId") or "").startswith("ja_JP-Romaji@") or row.get("AXLabel") in (
                "Japanese - Romaji", "Japanese (Romaji)", "Japanese – Romaji", "Japanese, Romaji", "日本語 - ローマ字",
            ) for row in entries))


def confirmation_button(entries, bar):
    """Resolve Done/Add as a unique enabled button within the trailing navigation bar."""
    candidates = set()
    pending = [entries]
    while pending:
        row = pending.pop()
        if isinstance(row, list):
            pending.extend(row)
        elif isinstance(row, dict):
            pending.extend(row.get(key) for key in ("children", "elements"))
            kind = str(row.get("type", "")).removeprefix("XCUIElementType")
            frame = row.get("frame")
            if (kind != "Button" or row.get("enabled") is False or (row.get("AXLabel") or row.get("label"))
                    not in ("Done", "Add") or not isinstance(frame, dict)
                    or not all(isinstance(frame.get(key), (int, float)) for key in ("x", "y", "width", "height"))):
                continue
            x = frame["x"] + frame["width"] / 2
            y = frame["y"] + frame["height"] / 2
            if (0 < frame["width"] <= bar["width"] / 3 and 0 < frame["height"] <= bar["height"] * 1.5
                    and bar["x"] + bar["width"] * 0.65 <= x < bar["x"] + bar["width"]
                    and bar["y"] <= y < bar["y"] + bar["height"]):
                candidates.add((round(x), round(y)))
    if len(candidates) > 1:
        raise AssertionError("Ambiguous Done/Add buttons in the Japanese Settings navigation bar")
    return next(iter(candidates), None)


def checkmark_center(rgb, width, height):
    """Require a unique blue disk containing a light checkmark in the cropped bar."""
    channels = iter(rgb)
    blue = {(index % width, index // width) for index, (red, green, blue) in enumerate(zip(channels, channels, channels))
            if red <= 65 and 85 <= green <= 195 and blue >= 205 and blue - green >= 42}
    centers = []
    while blue:
        point = blue.pop()
        component = [point]
        for x, y in component:
            for neighbor in ((x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)):
                if neighbor in blue:
                    blue.remove(neighbor)
                    component.append(neighbor)
        if len(component) < height * height / 5:
            continue
        x, y = zip(*component)
        left, top = min(x), min(y)
        diameter, disk_height = max(x) - left + 1, max(y) - top + 1
        if not (left > 0 and top > 0 and left + diameter < width and top + disk_height < height
                and height * 0.55 <= diameter <= height * 0.95 and 0.85 <= disk_height / diameter <= 1.15
                and 0.60 <= len(component) / (diameter * disk_height) <= 0.84):
            continue

        def light_at(fx, fy):
            # Sample inside the disk, both on the two strokes and away from them.
            cx, cy = round(left + fx * diameter), round(top + fy * disk_height)
            radius = max(1, round(diameter * 0.035))
            sample = [(yy * width + xx) * 3 for yy in range(cy - radius, cy + radius + 1)
                      for xx in range(cx - radius, cx + radius + 1)]
            light = sum(rgb[i] >= 85 and rgb[i + 1] >= 225 and rgb[i + 2] >= 225 for i in sample)
            return light >= len(sample) * 0.25

        if (all(light_at(*point) for point in ((0.33, 0.55), (0.45, 0.68), (0.65, 0.39)))
                and not any(light_at(*point) for point in ((0.45, 0.42), (0.67, 0.60), (0.33, 0.37)))):
            centers.append((left + diameter / 2, top + disk_height / 2))
    return centers[0] if len(centers) == 1 else None


def visual_confirmation(screenshot, screen, bar):
    screen_width, screen_height = screen["width"], screen["height"]
    bounds = ((bar["x"] + bar["width"] * 0.62 - screen["x"]) / screen_width,
              (bar["y"] - screen["y"]) / screen_height,
              (bar["x"] + bar["width"] - screen["x"]) / screen_width,
              (bar["y"] + bar["height"] - screen["y"]) / screen_height)
    decoder = Path(__file__).with_name("read_simulator_screenshot_region.swift")
    raw = subprocess.check_output(["xcrun", "swift", str(decoder), str(screenshot), *map(str, bounds)], timeout=20)
    metadata, _, rgb = raw.partition(b"\n")
    image_width, image_height, left, top, width, height = json.loads(metadata)
    if (min(width, height) <= 0 or len(rgb) != width * height * 3
            or abs(image_width / image_height - screen_width / screen_height) > 0.01):
        raise AssertionError("Japanese Settings screenshot does not match the native navigation frame")
    center = checkmark_center(rgb, width, height)
    if center is None:
        raise AssertionError("The Japanese Settings bar does not show a unique blue checkmark")
    x, y = center
    return round(screen["x"] + (left + x) * screen_width / image_width), round(
        screen["y"] + (top + y) * screen_height / image_height)
