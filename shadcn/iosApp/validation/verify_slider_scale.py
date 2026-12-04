"""Check the native Slider scale without SwiftUI or an Apple SDK."""

import argparse
from pathlib import Path
import subprocess
import tempfile


TESTS = """
private let thirds = SliderScale(bounds: 0...10, step: 3)
precondition(thirds.keyboardValue(from: 10, increasing: false) == 9, "End must step back to 9")
precondition(thirds.keyboardValue(from: 9, increasing: false) == 6)
precondition(thirds.keyboardValue(from: 9, increasing: true) == 10)
precondition(thirds.keyboardValue(from: 10, increasing: true) == 10)
precondition(thirds.keyboardValue(from: 0, increasing: false) == 0)
precondition(thirds.keyboardValue(from: 7, increasing: true) == 9)
precondition(thirds.keyboardValue(from: 8, increasing: false) == 6)

private let quarters = SliderScale(bounds: 0...9, step: 4)
precondition(quarters.keyboardValue(from: 9, increasing: false) == 8)
precondition(quarters.keyboardValue(from: 1, increasing: true) == 4)

private let shifted = SliderScale(bounds: -5...4, step: 4)
precondition(shifted.keyboardValue(from: 4, increasing: false) == 3)
precondition(shifted.keyboardValue(from: 0, increasing: false) == -1)
precondition(shifted.keyboardValue(from: -3, increasing: true) == -1)

private let decimals = SliderScale(bounds: 0...1, step: 0.1)
precondition(abs(decimals.keyboardValue(from: 0.3, increasing: true) - 0.4) < 1e-12)
precondition(abs(decimals.keyboardValue(from: 0.3, increasing: false) - 0.2) < 1e-12)

private let largeGridPoint = 562_949_953_421_312.0
private let large = SliderScale(bounds: 0...(largeGridPoint + 10), step: 1)
precondition(large.keyboardValue(from: largeGridPoint + 0.125, increasing: false) == largeGridPoint)
precondition(large.keyboardValue(from: largeGridPoint + 0.125, increasing: true) == largeGridPoint + 1)

precondition(thirds.value(at: 0) == 0 && thirds.value(at: 1) == 10)
precondition(thirds.value(at: 0.28) == 3 && thirds.value(at: 0.88) == 9)
precondition(thirds.fraction(at: 9) == 0.9)
print("PASS: directed off-grid nudges, fixed-point steps, bounds, and pointer values")
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--swift", default="swift")
    parser.add_argument("--source", type=Path, default=Path(__file__).resolve().parent.parent
                        / "Sources/ComposeFoundationSwiftUI/FoundationSlider.swift")
    args = parser.parse_args()

    start = "private struct SliderScale {"
    scale = args.source.read_text().split(start, 1)[1].split("@available(iOS 17, macOS 14, *)", 1)[0]
    with tempfile.TemporaryDirectory(prefix="slider-scale-") as directory:
        script = Path(directory) / "model.swift"
        cache = Path(directory) / "modules"
        script.write_text(start + scale + TESTS)
        subprocess.run([args.swift, "-swift-version", "6", "-module-cache-path", str(cache), str(script)], check=True)


if __name__ == "__main__":
    main()
