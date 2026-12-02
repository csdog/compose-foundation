"""Exercise touch and scroll arbitration for a SwiftUI Slider on an iOS simulator."""

import argparse
import json
import re
import subprocess
import time


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", default="com.toutiaoyan.compose.foundation.audit")
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    args = parser.parse_args()
    ui = [args.idb, "--companion", args.companion, "ui"]

    def snapshot():
        data = subprocess.check_output([*ui, "describe-all", "--api", "ax"], timeout=10)
        rows = {row["AXLabel"]: row for row in json.loads(data) if row.get("AXLabel")}
        for label in rows:
            if match := re.fullmatch(r"Slider binding: (\d+), writes: (\d+)", label):
                return rows, int(match[1]), int(match[2])
        return rows, None, None

    def expect(predicate):
        deadline = time.monotonic() + 4
        while True:
            rows, value, writes = snapshot()
            if value is not None and predicate(rows, value, writes):
                return rows, value, writes
            if time.monotonic() >= deadline:
                raise AssertionError(f"Unexpected binding {value}, {writes} writes, elements {tuple(rows)}")
            time.sleep(0.12)

    def position(rows, fraction):
        frame = rows["Volume"]["frame"]
        return round(frame["x"] + fraction * frame["width"]), round(frame["y"] + frame["height"] / 2)

    def swipe(start, end, duration):
        return [*ui, "swipe", *map(str, (*start, *end)), "--duration", str(duration), "--delta", "4"]

    for mode in ("ltr", "rtl", "disabled"):
        launch = [] if mode == "ltr" else [f"--slider-{mode}"]
        subprocess.run(
            ["xcrun", "simctl", "launch", "--terminate-running-process", args.device, args.bundle,
             "--slider-interaction", *launch, "-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
            check=True,
            timeout=15,
        )
        rows, _, _ = expect(lambda rows, value, writes: "Volume" in rows and value == 20 and writes == 0)
        tap = position(rows, 0.75)
        subprocess.run([*ui, "tap", *map(str, tap)], check=True, timeout=10)
        if mode == "disabled":
            time.sleep(0.4)
            rows, value, writes = expect(lambda rows, *_: "Scroll witness" in rows)
            assert (value, writes) == (20, 0), (value, writes)
            subprocess.run(swipe(position(rows, 0.1), position(rows, 0.9), 0.55), check=True, timeout=10)
            rows, value, writes = expect(lambda rows, *_: "Scroll witness" in rows)
            assert (value, writes) == (20, 0), ("disabled horizontal pan", value, writes)
        else:
            tap_values = range(70, 83) if mode == "ltr" else range(18, 31)
            rows, value, writes = expect(lambda rows, value, writes: value in tap_values and writes == 1)
            with subprocess.Popen(swipe(position(rows, 0.1), position(rows, 0.9), 1.5)) as drag:
                while drag.poll() is None:
                    _, current, current_writes = snapshot()
                    if drag.poll() is None and current != value and current_writes and current_writes > writes:
                        break
                    time.sleep(0.12)
                else:
                    raise AssertionError("The slider binding did not move before the horizontal drag ended")
                assert drag.wait(timeout=10) == 0
            end_values = range(84, 101) if mode == "ltr" else range(0, 17)
            rows, value, writes = expect(lambda rows, value, _: value in end_values and "Scroll witness" in rows)

        witness = rows["Scroll witness"]["frame"]["y"]
        x, y = position(rows, 0.25)
        subprocess.run(swipe((x, y), (x, y - 92), 0.55), check=True, timeout=10)
        _, after_value, after_writes = expect(
            lambda rows, *_: "Scroll witness" in rows and rows["Scroll witness"]["frame"]["y"] < witness - 35
        )
        assert (after_value, after_writes) == (value, writes), (mode, after_value, after_writes, value, writes)
        print(f"PASS: {mode} Nova Slider lets a vertical pan scroll without writing to the binding")


if __name__ == "__main__":
    main()
