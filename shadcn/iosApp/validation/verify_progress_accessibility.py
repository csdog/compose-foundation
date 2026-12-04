"""Check a Progress fixture snapshot from idb ui describe-all --api ax."""

import argparse
import json
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("snapshot", type=Path)
    elements = json.loads(parser.parse_args().snapshot.read_text(encoding="utf-8"))
    expected = {
        "Download progress": "66%",
        "Upload progress": "56%",
        "تقدم الرفع": "٥٦%",
    }
    for label, value in expected.items():
        rows = [element for element in elements if element.get("AXLabel") == label]
        if len(rows) != 1 or rows[0].get("AXValue") != value:
            raise SystemExit(f"Expected one element with label {label!r} and value {value!r}, got {rows!r}")
    separate_values = {element.get("AXLabel") for element in elements}.intersection(expected.values())
    if separate_values:
        raise SystemExit(f"Found values exposed as separate elements: {sorted(separate_values)!r}")
    print("PASS: Progress exposes one element per control with its label and value")


if __name__ == "__main__":
    main()
