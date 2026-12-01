"""Exercise the numeric Nova Input OTP field on an iOS simulator."""

import argparse
import json
import subprocess
import time


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", default="com.toutiaoyan.compose.foundation.audit")
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    args = parser.parse_args()
    client = [args.idb, "--companion", args.companion, "ui"]

    def expect(value):
        deadline = time.monotonic() + 5
        while True:
            rows = json.loads(subprocess.check_output([*client, "describe-all", "--api", "ax"], timeout=10))
            fields = [row for row in rows if row.get("AXLabel") == "Verification code"]
            labels = {row.get("AXLabel") for row in rows}
            if len(fields) == 1 and f"Accepted: {value}" in labels:
                return fields[0]
            if time.monotonic() >= deadline:
                raise AssertionError(f"Expected one Verification code and Accepted: {value}, got {fields} and {labels}")
            time.sleep(0.12)

    for fraction in (0.1, 0.9):
        subprocess.run(
            ["xcrun", "simctl", "launch", "--terminate-running-process", args.device, args.bundle,
             "--numeric-otp-interaction", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"],
            check=True,
            timeout=15,
        )
        field = expect("empty")
        assert field["enabled"], field
        frame = field["frame"]
        assert frame["width"] >= 128 and frame["height"] > 0, frame
        x = round(frame["x"] + frame["width"] * fraction)
        y = round(frame["y"] + frame["height"] / 2)
        subprocess.run([*client, "tap", str(x), str(y)], check=True, timeout=10)
        time.sleep(0.5)
        subprocess.run([*client, "text", "12-34567"], check=True, timeout=10)
        expect("123456")

    print("PASS: One named numeric OTP field accepts touch and updates its binding from either group.")


if __name__ == "__main__":
    main()
