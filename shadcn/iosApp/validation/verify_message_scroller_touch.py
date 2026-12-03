"""Exercise MessageScroller with real touch input on an installed iOS audit app."""

import argparse
import json
from pathlib import Path
import subprocess
import time


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    args = parser.parse_args()
    simctl = ["xcrun", "simctl"]
    client = [args.idb, "--companion", args.companion]
    subprocess.run(
        [*simctl, "launch", "--terminate-running-process", args.device, args.bundle,
         "--message-scroller-interaction"],
        check=True, timeout=30,
    )

    def elements(waiting_for_app=False):
        command = [*client, "ui", "describe-all", "--api", "ax"]
        try:
            result = subprocess.run(command, capture_output=True, text=True, timeout=10)
        except subprocess.TimeoutExpired:
            # A busy simulator can stall one AX query while the scroll settles.
            # Retry the read without repeating or changing the touch input.
            print("Simulator accessibility query timed out once; retrying the read", flush=True)
            result = subprocess.run(command, capture_output=True, text=True, timeout=10)
        if result.returncode:
            diagnostic = result.stderr + result.stdout
            if waiting_for_app and "accessibility service named no frontmost application" in diagnostic:
                print("Waiting for the audit app to become frontmost in the accessibility service", flush=True)
                return {}
            raise RuntimeError(f"Could not read the simulator accessibility tree: {diagnostic.strip()}")
        return {row["AXLabel"]: row["frame"] for row in json.loads(result.stdout) if row.get("AXLabel") and row.get("frame")}

    def center(frame, axis):
        size = "width" if axis == "x" else "height"
        return frame[axis] + frame[size] / 2

    def viewport(rows):
        start, end = rows["Viewport start"], rows["Viewport end"]
        return start["y"] + start["height"], end["y"]

    def visible_messages(rows):
        if not {"Viewport start", "Viewport end"} <= rows.keys():
            return {}
        top, bottom = viewport(rows)
        return {
            label: center(frame, "y")
            for label, frame in rows.items()
            if label.startswith("Message ") and label.removeprefix("Message ").isdigit()
            and frame["height"] > 0 and frame["y"] >= top - 1 and frame["y"] + frame["height"] <= bottom + 1
        }

    def expect(description, predicate, stable_for=0, position=None, waiting_for_app=False):
        # The first accessibility query can spend several seconds loading the platform service.
        deadline = time.monotonic() + (30 if waiting_for_app else 8)
        stable_since = None
        previous_position = None
        while True:
            rows = elements(waiting_for_app)
            now = time.monotonic()
            if predicate(rows):
                current_position = position(rows) if position else None
                if stable_since is None or current_position != previous_position:
                    stable_since = now
                previous_position = current_position
                if now - stable_since >= stable_for:
                    return rows
            else:
                stable_since = None
            if now >= deadline:
                visible = visible_messages(rows)
                status = [label for label in rows if label.startswith("Message count:") or label in statuses]
                raise AssertionError(f"{description}: status={status}, fully visible rows={visible}")
            time.sleep(0.1)

    def input_event(command, *values):
        subprocess.run([*client, "ui", command, *map(str, values)], check=True, timeout=12)

    def tap(rows, label):
        frame = rows[label]
        input_event("tap", round(center(frame, "x")), round(center(frame, "y")))

    def swipe(rows, toward_latest, duration="0.8"):
        top, bottom = viewport(rows)
        x = round(center(rows["Viewport start"], "x") - 65)
        start, finish = round(top + 35), round(bottom - 35)
        if toward_latest:
            start, finish = finish, start
        input_event("swipe", x, start, x, finish, "--duration", duration, "--delta", "4")

    statuses = {"Following latest", "Reading history"}
    append = "Append four messages"
    jump = "Jump to latest message"

    def latest(rows, number):
        label = f"Message {number}"
        visible = visible_messages(rows)
        return (
            "Following latest" in rows and f"Message count: {number}" in rows
            and label in visible and viewport(rows)[1] - visible[label] <= 45
        )

    def pause(rows, number):
        swipe(rows, toward_latest=False)
        return expect(
            f"Touch did not move away from Message {number} and pause following",
            lambda rows: "Reading history" in rows and jump in rows
            and bool(visible_messages(rows)) and f"Message {number}" not in visible_messages(rows),
            stable_for=0.35,
            position=lambda rows: {label: round(y) for label, y in visible_messages(rows).items()},
        )

    rows = expect(
        "Audit app did not expose its initial latest-message layout",
        lambda rows: latest(rows, 50), waiting_for_app=True,
    )
    rows = pause(rows, 50)
    visible = visible_messages(rows)
    top, bottom = viewport(rows)
    anchor = min(visible, key=lambda label: abs(visible[label] - (top + bottom) / 2))
    anchor_position = visible[anchor]
    print(f"TRACE touch paused following at {anchor}, y={anchor_position:.1f}", flush=True)

    def preserved(rows):
        y = visible_messages(rows).get(anchor)
        return (
            "Message count: 54" in rows and "Reading history" in rows and jump in rows
            and y is not None and abs(y - anchor_position) <= 2
        )

    tap(rows, append)
    rows = expect("Appending four messages changed the paused reading position", preserved, stable_for=0.4)
    print(f"TRACE append while paused kept {anchor} at y={visible_messages(rows)[anchor]:.1f}", flush=True)

    # One gesture returned the initial displacement; another can reach the four newly appended rows.
    for _ in range(5):
        swipe(rows, toward_latest=True)
        rows = elements()
        if "Following latest" in rows:
            break
    rows = expect("Swiping back to the end did not resume following", lambda rows: latest(rows, 54))
    tap(rows, append)
    rows = expect("Appending after touch resume did not reveal Message 58", lambda rows: latest(rows, 58))

    rows = pause(rows, 58)
    tap(rows, jump)
    rows = expect("The jump control did not resume at Message 58", lambda rows: latest(rows, 58))
    tap(rows, append)
    expect("Appending after the jump did not reveal Message 62", lambda rows: latest(rows, 62), stable_for=0.35)
    print("PASS: MessageScroller touch pauses following, preserves the row position, and follows new messages after both swipe and jump")
    rows = elements()
    tap(rows, "Start streaming messages")

    def message_count(rows):
        return max((int(label.partition(": ")[2]) for label in rows
                    if label.startswith("Message count: ")), default=0)

    rows = expect("Incoming messages paused following before any input",
                  lambda rows: "Stop streaming messages" in rows and "Following latest" in rows
                  and message_count(rows) >= 68)
    count_before_probe = message_count(rows)
    top, bottom = viewport(rows)
    x = round(center(rows["Viewport start"], "x"))
    y = round((top + bottom) / 2)
    input_event("swipe", x + 70, y, x - 70, y, "--duration", "0.35", "--delta", "4")
    rows = expect("A horizontal touch paused following without leaving the tail",
                  lambda rows: "Stop streaming messages" in rows and "Following latest" in rows
                  and jump not in rows and message_count(rows) > count_before_probe, stable_for=0.25)
    print("PASS: A horizontal touch during streaming preserves following", flush=True)
    initial_count = message_count(rows)
    container = subprocess.check_output(
        [*simctl, "get_app_container", args.device, args.bundle, "data"], text=True, timeout=15,
    ).strip()
    deceleration_marker = Path(container) / "tmp" / "message-scroller-decelerated"
    deceleration_marker.unlink(missing_ok=True)
    swipe(rows, toward_latest=False, duration="0.10")
    rows = expect(
        "Touch did not pause following while messages were arriving",
        lambda rows: "Stop streaming messages" in rows and "Reading history" in rows
        and jump in rows and message_count(rows) >= initial_count + 5
        and bool(visible_messages(rows)) and f"Message {message_count(rows)}" not in visible_messages(rows),
    )
    assert deceleration_marker.is_file(), "UIKit did not report deceleration during the streaming flick"
    print("PASS: UIKit legacy scroll probe observed real deceleration during streaming", flush=True)
    reading_count = message_count(rows)
    print(f"TRACE touch paused while messages streamed, count {initial_count} → {reading_count}", flush=True)
    tap(rows, "Stop streaming messages")
    rows = expect("Stopping the stream did not preserve history and the jump control",
                  lambda rows: "Start streaming messages" in rows and "Reading history" in rows and jump in rows)
    final_count = message_count(rows)
    if final_count < 900:
        # Cover the long jump independently of simulator speed while messages were streaming.
        final_count += 900
        tap(rows, "Append 900 messages")
        rows = expect(
            "Adding a long transcript did not preserve history",
            lambda rows: message_count(rows) == final_count and "Reading history" in rows and jump in rows,
        )
    print(f"TRACE tapping Jump to latest for Message {final_count}", flush=True)
    tap(rows, jump)
    expect("Jump after streaming did not reveal its last message",
           lambda rows: latest(rows, final_count), stable_for=0.35)
    print("PASS: MessageScroller can pause and resume following during incoming revisions")


if __name__ == "__main__":
    main()
