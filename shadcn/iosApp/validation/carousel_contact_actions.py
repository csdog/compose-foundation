"""Emit a W3C Simulator input payload or verify the UIKit contact journal.

Supply portrait logical screen coordinates from the audit app. Place the
secondary point in the same window, outside the Carousel and off any control.
Send the named seed and overlap payloads to the external WebDriverAgent's
/actions route in that order. This script does not start or install a driver.

At x=12 and y=window midY+8, the video marker is magenta, cyan, yellow,
green, red, then blue for the six expected phases. Compare slide exposure
through yellow, green and red, then witness resumed settling after blue.
"""

import argparse
import json
from pathlib import Path


def move(point, duration=0):
    return {"type": "pointerMove", "duration": duration, "origin": "viewport", "x": point[0], "y": point[1]}


def pause(duration):
    return {"type": "pause", "duration": duration}


def touch_source(name, actions):
    return {"type": "pointer", "id": name, "parameters": {"pointerType": "touch"}, "actions": actions}


def build_actions(seed_start, seed_end, hold, secondary):
    down = {"type": "pointerDown", "button": 0}
    up = {"type": "pointerUp", "button": 0}
    return {
        "seed": {"actions": [
            touch_source("seed", [move(seed_start), down, move(seed_end, 340), up]),
        ]},
        "overlap": {"actions": [
            # WDA 17.2.0 advances each source independently and starts contact
            # at its first positioning move. Both sources have the same tick
            # durations, and the secondary waits before its first move.
            # Appium drops the zero-duration alignment pauses before forwarding.
            touch_source("primary", [
                move(hold), down, pause(150), pause(0), pause(0), pause(140), pause(0), pause(165), up,
            ]),
            touch_source("secondary", [
                pause(0), pause(0), pause(150), move(secondary), down, pause(140), up, pause(165), pause(0),
            ]),
        ]},
    }


def verify_journal(events):
    assert len(events) == 6 and all(len(event["changes"]) == 1 for event in events), "Expected six separate UIKit phases"
    phases = [event["changes"][0] for event in events]
    seed_down, seed_up, primary_down, secondary_down, secondary_up, primary_up = phases
    seed, primary, secondary = (contact["id"] for contact in (seed_down, primary_down, secondary_down))
    assert 0 not in (seed, primary, secondary) and len({seed, primary, secondary}) == 3, "Expected distinct UIKit touch IDs"
    assert [(p["id"], p["phase"]) for p in phases] == [
        (seed, "began"), (seed, "ended"), (primary, "began"), (secondary, "began"),
        (secondary, "ended"), (primary, "ended"),
    ], "Secondary contact must end while the same primary contact is still live"
    active = [sorted(ids) for ids in ([seed], [], [primary], [primary, secondary], [primary], [])]
    assert [event["activeIDs"] for event in events] == active, "Unexpected UIKit contact membership"
    times = [p["uptime"] for p in phases]
    assert all(a < b for a, b in zip(times, times[1:])), "UIKit delivered coalesced or reordered phases"

    handoff = (primary_down["uptime"] - seed_up["uptime"]) * 1000
    assert 0 < handoff <= 100, f"UIKit handoff missed the verified Carousel settling window ({handoff:.1f} ms)"
    for a, b in ((primary_down, secondary_down), (secondary_down, secondary_up), (secondary_up, primary_up)):
        assert b["uptime"] - a["uptime"] >= 0.075, "Overlapping contacts leave too little visual sampling time"
    assert abs(seed_up["x"] - seed_down["x"]) >= 100, "Expected a real horizontal seed drag"
    assert max(primary_up["maxTravel"], secondary_up["maxTravel"]) <= 3, "A held finger moved"
    return handoff


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    actions = commands.add_parser("actions")
    for name in ("seed-start", "seed-end", "hold", "secondary"):
        actions.add_argument(f"--{name}", nargs=2, type=int, required=True, metavar=("X", "Y"))
    verify = commands.add_parser("verify")
    verify.add_argument("journal", type=Path)
    args = parser.parse_args()
    if args.command == "actions":
        print(json.dumps(build_actions(args.seed_start, args.seed_end, args.hold, args.secondary), indent=2))
    else:
        handoff = verify_journal(json.loads(args.journal.read_text()))
        print(f"PASS: UIKit delivered independent overlapping contacts; seed-to-hold handoff {handoff:.1f} ms")


if __name__ == "__main__":
    main()
