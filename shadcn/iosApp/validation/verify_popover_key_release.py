"""Trace hardware press phases around Nova Popover dismissal on an iOS simulator.

Compile IOSPopoverKeyReleaseAudit.swift with the SwiftUI package sources and
IOSAuditInfo.plist, install/boot the app, and pass the device UDID and idb
companion address. Use a US keyboard layout. The default run reports native
delivery without treating an observed regression as a harness failure.
Use --replay with an archived --output directory to recheck existing traces.
"""

import argparse
import asyncio
import json
import logging
import os
from pathlib import Path
import subprocess
import time


READY = "popover-key-ready.json"
TRACE = "popover-key-trace.json"
CASES = (("exit", False), ("reversal", True))
# USB HID usages, independent of simulator screen or SwiftUI state.
A, B, C, D = 4, 5, 6, 7


class InputTimingError(RuntimeError):
    """The simulator delivered an input outside the required test window."""


def wait_for_file(path):
    deadline = time.monotonic() + 10
    while time.monotonic() < deadline:
        if path.is_file():
            return json.loads(path.read_text())
        time.sleep(0.05)
    raise RuntimeError(f"No audit trace at {path}. Verify app focus and native input delivery.")


async def send_hardware_keys(companion, reverses, adjacent_releases):
    from idb.common.types import DomainSocketAddress, HIDDelay, HIDDirection, HIDKey, HIDPress, TCPAddress
    from idb.grpc.client import Client

    def down(code):
        return HIDPress(HIDKey(code), HIDDirection.DOWN)

    def up(code):
        return HIDPress(HIDKey(code), HIDDirection.UP)

    sequence = [down(A), HIDDelay(0.02), up(A), HIDDelay(0.05)]
    if reverses:
        sequence += [down(D), HIDDelay(0.02)]  # D already routed before closing starts.
    sequence += [down(C), HIDDelay(0.008), up(C), HIDDelay(0.025), down(B)]
    if reverses:
        # The fixture reopens 60 ms after C. B started while the overlay was closing.
        sequence += [HIDDelay(0.08), up(D)]
        if not adjacent_releases:
            sequence.append(HIDDelay(0.005))
        sequence += [up(B), HIDDelay(0.07), down(A), HIDDelay(0.02), up(A)]
    else:
        sequence += [HIDDelay(0.018), up(B)]

    if companion.startswith("/"):
        address = DomainSocketAddress(companion)
    else:
        host, port = companion.rsplit(":", 1)
        address = TCPAddress(host, int(port))
    async with Client.build(address, logger=logging.getLogger(__name__)) as client:
        await client.send_events(sequence)


def report(events, reverses):
    def unique(source, phase, code=None):
        matches = [event for event in events if event["source"] == source and event["phase"] == phase
                   and event.get("code") == code]
        if len(matches) != 1:
            raise RuntimeError(f"Expected one {source} {phase} {code}, got {len(matches)}. Timing is inconclusive.")
        return matches[0]

    def panel_phases(code, start, end):
        return [event["phase"] for event in events if event["source"] == "panel" and event.get("code") == code
                and start <= event["time"] < end and event["phase"] in ("down", "up")]

    def require(condition, problem):
        if not condition:
            raise RuntimeError(f"{problem}. Timing or focus is inconclusive.")

    close = unique("fixture", "close")
    dismissed = unique("fixture", "dismissed")
    overlay = close.get("keyWindow")
    require(overlay is not None, "Close had no key window")
    require(dismissed.get("keyWindow") not in (None, overlay), "Final dismissal did not return key")
    require(panel_phases(A, 0, close["time"]) == ["down", "up"], "Open-panel control key was not matched")
    began = unique("native", "down", B)
    ended = unique("native", "up", B)
    require(began.get("keyWindow") == ended.get("keyWindow") == overlay, "B was delivered outside the original overlay")
    if not (close["time"] < began["time"] < ended["time"] < dismissed["time"]) or began["presented"]:
        raise InputTimingError("B did not begin during animated dismissal. Timing is inconclusive.")

    if not reverses:
        if ended["presented"]:
            raise InputTimingError("B was released after a reopen. Timing is inconclusive.")
        return {"B_pressed_and_released_during_exit": panel_phases(B, close["time"], dismissed["time"])}

    reopen = unique("fixture", "reopen")
    final_close = unique("fixture", "final-close")
    if not (began["time"] < reopen["time"] < ended["time"] < final_close["time"]) or not ended["presented"]:
        raise InputTimingError("B did not span exit to reopen. Timing is inconclusive.")
    held = unique("native", "down", D)
    released = unique("native", "up", D)
    require(held.get("keyWindow") == released.get("keyWindow") == overlay and
            held["time"] < close["time"] < reopen["time"] < released["time"] < final_close["time"],
            "D did not span the original opening and reopen")
    require(panel_phases(D, 0, close["time"]) == ["down"], "D did not start on the focused panel")
    require(panel_phases(A, reopen["time"], final_close["time"]) == ["down", "up"],
            "Control key could not reach the reopened panel")
    result = {
        "D_pressed_before_exit_and_released_after_reopen": panel_phases(D, 0, final_close["time"]),
        "B_pressed_during_exit_and_released_after_reopen": panel_phases(B, close["time"], final_close["time"]),
    }
    if ended.get("pressEvent") is not None and released.get("pressEvent") is not None:
        result["releases_shared_native_event"] = ended["pressEvent"] == released["pressEvent"]
    return result


def capture(args):
    simctl = ["xcrun", "simctl"]
    subprocess.run([*simctl, "terminate", args.device, args.bundle], check=False, capture_output=True, timeout=15)
    container = subprocess.check_output([*simctl, "get_app_container", args.device, args.bundle, "data"],
                                        text=True, timeout=15).strip()
    documents = Path(container) / "Documents"
    args.output.mkdir(parents=True, exist_ok=True)
    for name, reverses in CASES:
        for attempt in range(1, args.timing_attempts + 1):
            for filename in (READY, TRACE):
                (documents / filename).unlink(missing_ok=True)
            modes = ["--key-release-reversal"] if reverses else []
            subprocess.run([*simctl, "launch", "--terminate-running-process", args.device, args.bundle, *modes,
                            "-AppleLanguages", "(en)", "-AppleLocale", "en_US"], check=True, timeout=15)
            wait_for_file(documents / READY)
            asyncio.run(asyncio.wait_for(send_hardware_keys(args.companion, reverses, args.adjacent_releases), timeout=15))
            events = wait_for_file(documents / TRACE)
            trace = json.dumps(events, indent=2) + "\n"
            (args.output / f"{name}-attempt-{attempt}.json").write_text(trace)
            (args.output / f"{name}.json").write_text(trace)
            try:
                report(events, reverses)
            except InputTimingError as error:
                logging.warning("%s attempt %d: %s", name, attempt, error)
            except RuntimeError:
                break  # Focus or input routing evidence is checked once by main.
            else:
                break


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device")
    parser.add_argument("--companion", help="host:port or absolute Unix socket path")
    parser.add_argument("--bundle", default="com.toutiaoyan.compose.foundation.audit")
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--replay", action="store_true", help="read exit.json and reversal.json without Xcode")
    parser.add_argument("--adjacent-releases", action="store_true",
                        default=os.environ.get("POPOVER_ADJACENT_RELEASES") == "1",
                        help="send the two reversal releases consecutively and record UIKit's grouping")
    parser.add_argument("--require-isolated-input", action="store_true",
                        default=os.environ.get("POPOVER_REQUIRE_ISOLATED_INPUT") == "1",
                        help="require balanced input across closing and reopening the panel")
    parser.add_argument("--require-shared-release-event", action="store_true",
                        help="require UIKit to put both reversal releases in one native event")
    parser.add_argument("--timing-attempts", type=int, choices=range(1, 4),
                        default=os.environ.get("POPOVER_TIMING_ATTEMPTS", "1"),
                        help="maximum live attempts when input misses the timing window")
    args = parser.parse_args()
    if not args.replay:
        if not args.device or not args.companion:
            parser.error("live capture requires --device and --companion")
        capture(args)
    results = {}
    errors = []
    for name, reverses in CASES:
        try:
            events = json.loads((args.output / f"{name}.json").read_text())
            results.update(report(events, reverses))
        except (OSError, ValueError, RuntimeError) as error:
            errors.append(f"{name}: {error}")
    print(json.dumps(results, indent=2))
    if errors:
        raise SystemExit("\n".join(errors))
    if args.require_shared_release_event and results.get("releases_shared_native_event") is not True:
        raise SystemExit("A shared UIKit release event was not observed")
    if args.require_isolated_input and any(phases for case, phases in results.items() if case.startswith("B_")):
        raise SystemExit("A key that started during dismissal reached the panel")
    if args.require_isolated_input and results["D_pressed_before_exit_and_released_after_reopen"] != ["down", "up"]:
        raise SystemExit("A key pressed before dismissal did not receive its matching release")


if __name__ == "__main__":
    main()
