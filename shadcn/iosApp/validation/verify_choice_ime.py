"""Compare native Japanese composition and grouped Combobox on one iPhone."""

import argparse
import json
from pathlib import Path
import subprocess
import time


JAPANESE_VALUES = {"にほん": "hiragana", "日本": "kanji"}
NIHON = (17, 12, 11, 18, 17)  # USB HID n, i, h, o, n.


def parse_field_state(line, role):
    fields = line.split(" ", 7)
    if len(fields) == 8 and fields[:3] == ["ime", "state", role]:
        _, _, _, language, attached, focused, marked, text = fields
        return language, attached == "true", focused == "true", marked == "true", text
    return None


def is_ready(state):
    return state and state[0].lower().split("-")[0] == "ja" and state[1] and state[2]


def accepted_candidate(state):
    return is_ready(state) and not state[3] and state[4] in JAPANESE_VALUES


def assert_no_submission(lines):
    assert not any(line.startswith(("ime submit ", "ime selection ")) for line in lines), lines


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--companion", required=True)
    parser.add_argument("--idb", default="idb")
    args = parser.parse_args()

    sim = ["xcrun", "simctl"]
    client = [args.idb, "--companion", args.companion, "ui"]
    language = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
    container = subprocess.check_output(
        [*sim, "get_app_container", args.device, args.bundle, "data"], text=True, timeout=10,
    ).strip()
    trace = Path(container, "Documents", "choice-key-events.log")

    def read_trace():
        return trace.read_text(encoding="utf-8").splitlines() if trace.exists() else []

    def send(*command):
        subprocess.run([*client, *command], check=True, timeout=15)
        time.sleep(0.2)

    def press(code, *modifiers):
        send("key", str(code), "--duration", "0.14", *modifiers)

    def launch(bundle, *flags):
        subprocess.run(
            [*sim, "launch", "--terminate-running-process", args.device, bundle, *flags, *language],
            check=True, timeout=60,
        )

    def visible_element(labels, *, scroll=False, timeout=9, element_type=None):
        deadline = time.monotonic() + timeout
        attempts = 0
        seen = []
        while time.monotonic() < deadline:
            try:
                data = subprocess.check_output([*client, "describe-all", "--api", "ax"], timeout=8)
                entries = json.loads(data)
            except (ValueError, subprocess.SubprocessError):
                time.sleep(0.35)
                continue
            seen = [row.get("AXLabel") for row in entries]
            screen = next((row["frame"] for row in entries if row.get("type") == "Application"), None)
            if screen:
                for row in entries:
                    frame = row.get("frame")
                    if not frame or row.get("AXLabel") not in labels or row.get("type") == "Application":
                        continue
                    if element_type is not None and row.get("type") != element_type:
                        continue
                    y = frame["y"] + frame["height"] / 2
                    if screen["y"] + 40 < y < screen["y"] + screen["height"] - 20:
                        return frame
                if scroll:
                    x = str(round(screen["x"] + screen["width"] / 2))
                    higher = str(round(screen["y"] + screen["height"] * 0.28))
                    lower = str(round(screen["y"] + screen["height"] * 0.78))
                    start, end = (lower, higher) if attempts < 5 else (higher, lower)
                    send("swipe", x, start, x, end, "--duration", "0.3")
                    attempts += 1
            time.sleep(0.35)
        raise AssertionError(f"Cannot locate a visible {labels!r}. AX labels: {seen!r}")

    def tap_labels(*labels, scroll=False, timeout=9):
        frame = visible_element(labels, scroll=scroll, timeout=timeout)
        send("tap", str(round(frame["x"] + frame["width"] / 2)),
             str(round(frame["y"] + frame["height"] / 2)))
        time.sleep(0.35)

    def current_state(role, start):
        for line in reversed(read_trace()[start:]):
            state = parse_field_state(line, role)
            if state is not None:
                return state
        return None

    def wait_state(role, start, check, description, timeout=6):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            state = current_state(role, start)
            if check(state):
                return state
            time.sleep(0.1)
        raise AssertionError(f"{description}. Last trace: {read_trace()[-18:]!r}")

    def install_japanese_input_mode():
        launch("com.apple.Preferences")
        tap_labels("General", scroll=True)
        tap_labels("Keyboard", scroll=True)
        tap_labels("Keyboards", scroll=True)
        tap_labels("Add New Keyboard…", "Add New Keyboard...", "Add New Keyboard", scroll=True)
        tap_labels("Japanese", "日本語", scroll=True, timeout=20)
        tap_labels("Romaji", "Rōmaji", "ローマ字")
        try:
            tap_labels("Done", timeout=3)
        except AssertionError:
            # Some keyboard settings apply the layout directly and return to the list.
            visible_element(("Japanese - Romaji", "Japanese (Romaji)", "Japanese – Romaji",
                             "Japanese, Romaji", "日本語 - ローマ字", "Japanese"), timeout=4)

    def activate_japanese(role, start):
        for _ in range(5):
            if is_ready(current_state(role, start)):
                return
            press(44, "--control")
            time.sleep(0.3)
        wait_state(role, start, is_ready, "Japanese hardware keyboard was not active")

    def compose(role, start, convert):
        for key in NIHON:
            press(key)
        wait_state(role, start, lambda state: is_ready(state) and state[3] and bool(state[4]),
                   f"{role} did not produce real Japanese marked text")
        if convert:
            press(44)
        return wait_state(role, start, lambda state: is_ready(state) and state[3] and bool(state[4]),
                          f"{role} did not retain marked text before Return")

    def calibrate(convert):
        start = len(read_trace())
        launch(args.bundle, "--choice-ime-interaction", "--native-ime-control")
        tap_labels("Stock IME field")
        wait_state("stock", start, lambda state: state and state[1] and state[2],
                   "Stock field did not receive keyboard focus")
        activate_japanese("stock", start)
        before = compose("stock", start, convert)
        press(40)
        confirmed = wait_state("stock", start, accepted_candidate,
                               "Stock Return did not confirm Japanese composition")
        print(f"Stock Japanese composition: marked={before[4]!r}, confirmed={confirmed[4]!r}, space={convert}",
              flush=True)
        return confirmed[4]

    install_japanese_input_mode()
    try:
        confirmed = calibrate(convert=False)
        convert = False
    except AssertionError as error:
        print(f"Stock Return calibration without conversion: {error}", flush=True)
        confirmed = calibrate(convert=True)
        convert = True

    start = len(read_trace())
    launch(args.bundle, "--choice-ime-interaction")
    tap_labels("IME Combobox")
    wait_state("combobox", start, lambda state: state and state[1] and state[2],
               "Combobox search did not receive keyboard focus")
    activate_japanese("combobox", start)
    before = compose("combobox", start, convert)
    assert_no_submission(read_trace()[start:])
    press(40)
    after = wait_state("combobox", start,
                       lambda state: accepted_candidate(state) and state[4] == confirmed,
                       "First Return did not confirm input within the still-focused Combobox")
    visible_element((confirmed,), element_type="Button")
    assert_no_submission(read_trace()[start:])
    print(f"First Combobox Return: marked={before[4]!r}, confirmed={after[4]!r}, selection unchanged", flush=True)

    press(40)
    selection = JAPANESE_VALUES[confirmed]
    visible_element((f"IME selection: {selection}",))
    wait_state("combobox", start, lambda state: state and not state[1] and not state[2],
               "Second Return did not dismiss the Combobox")
    interaction = read_trace()[start:]
    assert [line for line in interaction if line.startswith("ime submit ")] == [
        f"ime submit query={confirmed}",
    ], interaction
    assert [line for line in interaction if line.startswith("ime selection ")] == [
        f"ime selection 1 {selection}",
    ], interaction
    print("PASS: First Return confirmed Japanese text; second Return selected one choice and closed.")


if __name__ == "__main__":
    main()
