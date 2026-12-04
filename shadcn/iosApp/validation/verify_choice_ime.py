"""Compare native Japanese composition and grouped Combobox on one iPhone."""

import argparse
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time

from japanese_settings_confirmation import (
    ADD_KEYBOARD,
    confirmation_button,
    romaji_installed,
    selected_romaji_pane,
    visual_confirmation,
)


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


def settings_row_priority(row):
    """Prefer the Settings disclosure row over its label or a navigation title."""
    kind = (row.get("type") or "").lower()
    traits = {str(trait).lower() for trait in row.get("traits", []) or []}
    if kind in {"heading", "header", "navigationbar"} or "header" in traits:
        return None
    if kind in {"button", "cell", "link"} or "button" in traits or row.get("AXValue") is not None:
        return 0
    return 1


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

    def read_elements(timeout=8):
        return json.loads(subprocess.check_output([*client, "describe-all", "--api", "ax"], timeout=timeout))

    def visible_element(labels, *, scroll=False, timeout=9, element_type=None, settings=False, startup_app=None,
                        keyboard_swipes=0):
        deadline = time.monotonic() + timeout
        attempts = 0
        seen = []
        seen_keyboard_rows = set()
        unchanged_views = 0
        while time.monotonic() < deadline:
            try:
                if startup_app is not None or keyboard_swipes:
                    remaining = max(0.1, deadline - time.monotonic())
                    entries = read_elements(timeout=min(8 if keyboard_swipes else 18, remaining))
                else:
                    entries = read_elements()
            except (ValueError, subprocess.SubprocessError) as error:
                if startup_app is not None:
                    print(f"Waiting for {startup_app} foreground accessibility: {error}", flush=True)
                time.sleep(0.35)
                continue
            seen = [(row.get("AXLabel"), row.get("type"), row.get("AXValue"))
                    for row in entries if row.get("AXLabel")]
            application = next((row for row in entries if row.get("type") == "Application"), None)
            if startup_app is not None and (application is None or application.get("AXLabel") != startup_app):
                time.sleep(0.35)
                continue
            if keyboard_swipes and (
                application is None or application.get("AXLabel") != "Settings"
                or not any(row.get("type") == "Heading" and row.get("AXLabel") == "Add New Keyboard" for row in entries)
            ):
                time.sleep(0.35)
                continue
            screen = application["frame"] if application else None
            if screen:
                top_margin, bottom_margin = (120, 60) if keyboard_swipes else (40, 20)
                top = screen["y"] + top_margin
                bottom = screen["y"] + screen["height"] - bottom_margin
                candidates = []
                for row in entries:
                    frame = row.get("frame")
                    label = row.get("AXLabel") or ""
                    prefix, separator, count = label.partition(", ")
                    keyboards_count = prefix in labels and prefix == "Keyboards" and separator and count.isdigit()
                    if not frame or (label not in labels and not (settings and keyboards_count)):
                        continue
                    if row.get("type") == "Application" or (element_type and row.get("type") != element_type):
                        continue
                    priority = settings_row_priority(row) if settings else 0
                    y = frame["y"] + frame["height"] / 2
                    if priority is not None and top < y < bottom:
                        candidates.append((priority, row))
                if candidates:
                    return min(candidates, key=lambda candidate: candidate[0])[1]
                if keyboard_swipes:
                    visible_keys = [
                        (row["AXUniqueId"], row["AXLabel"]) for row in entries
                        if row.get("type") == "StaticText" and row.get("AXUniqueId") and row.get("AXLabel")
                        and (frame := row.get("frame"))
                        and top < frame["y"] + frame["height"] / 2 < bottom
                    ]
                    if not visible_keys:
                        time.sleep(0.35)
                        continue
                    last_id, last_label = visible_keys[-1]
                    unchanged_views = unchanged_views + 1 if last_id in seen_keyboard_rows else 0
                    seen_keyboard_rows.update(identifier for identifier, _ in visible_keys)
                    print(f"Keyboard picker after {attempts} forward swipes: "
                          f"{visible_keys[0][1]!r} to {last_label!r}", flush=True)
                    if attempts >= keyboard_swipes or unchanged_views >= 2:
                        break
                if scroll or keyboard_swipes:
                    x = str(round(screen["x"] + screen["width"] / 2))
                    higher = str(round(screen["y"] + screen["height"] * 0.28))
                    lower = str(round(screen["y"] + screen["height"] * 0.78))
                    start, end = (lower, higher) if keyboard_swipes or attempts < 5 else (higher, lower)
                    send("swipe", x, start, x, end, "--duration", "0.3")
                    attempts += 1
            time.sleep(0.35)
        raise AssertionError(f"Cannot locate a visible {labels!r}. AX labels: {seen!r}")

    def tap_labels(*labels, scroll=False, timeout=9, settings=False, horizontal=0.5, startup_app=None,
                   keyboard_swipes=0):
        row = visible_element(labels, scroll=scroll, timeout=timeout, settings=settings, startup_app=startup_app,
                              keyboard_swipes=keyboard_swipes)
        frame = row["frame"]
        if settings:
            print(f"Settings tap {row.get('AXLabel')!r}, type={row.get('type')}, "
                  f"value={row.get('AXValue')!r}, frame={frame}, horizontal={horizontal}", flush=True)
        send("tap", str(round(frame["x"] + frame["width"] * horizontal)),
             str(round(frame["y"] + frame["height"] / 2)))
        time.sleep(0.35)

    def record_settings(stage, *, screenshot=False):
        directory = os.environ.get("CHOICE_IME_SETTINGS_OUTPUT")
        if directory is None:
            return
        output = Path(directory)
        try:
            output.mkdir(parents=True, exist_ok=True)
            (output / f"{stage}.json").write_text(json.dumps(read_elements(), indent=2), encoding="utf-8")
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            print(f"Settings AX evidence unavailable: {error}", flush=True)
        if screenshot:
            try:
                subprocess.run(
                    [*sim, "io", args.device, "screenshot", str(output / f"{stage}.png")],
                    check=True, timeout=15,
                )
            except (OSError, subprocess.SubprocessError) as error:
                print(f"Settings screenshot unavailable: {error}", flush=True)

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

    def confirm_romaji_layout():
        entries = read_elements()
        if romaji_installed(entries):
            print("Settings applied Romaji directly and returned to the installed Keyboards list", flush=True)
            return
        pane = selected_romaji_pane(entries)
        if pane is None:
            raise AssertionError("Expected the Japanese Settings layout pane with only Romaji selected")
        screen, navigation = pane

        with tempfile.TemporaryDirectory(prefix="choice-ime-romaji-") as temporary:
            output = Path(os.environ.get("CHOICE_IME_SETTINGS_OUTPUT", temporary))
            output.mkdir(parents=True, exist_ok=True)
            (output / "japanese-romaji-selected.json").write_text(json.dumps(entries, indent=2), encoding="utf-8")
            target = confirmation_button(entries, navigation)
            route = "AX Done/Add"
            if target is None:
                try:
                    alternate = json.loads(subprocess.check_output(
                        [*client, "describe-all", "--api", "ax", "--client-type", "xctest", "--format", "complete"],
                        timeout=12,
                    ))
                except (ValueError, subprocess.SubprocessError) as error:
                    print(f"Japanese Settings confirmation XCTest AX unavailable: {error}", flush=True)
                else:
                    (output / "japanese-confirmation-xctest.json").write_text(
                        json.dumps(alternate, indent=2), encoding="utf-8",
                    )
                    target = confirmation_button(alternate, navigation)
                    route = "XCTest AX Done/Add"
            if target is None:
                screenshot = output / "japanese-romaji-selected.png"
                subprocess.run([*sim, "io", args.device, "screenshot", str(screenshot)], check=True, timeout=15)
                target = visual_confirmation(screenshot, screen, navigation)
                route = "visible blue checkmark in the Japanese navigation bar"
            if selected_romaji_pane(read_elements()) != pane:
                raise AssertionError("Japanese Settings selection or navigation frame changed before confirmation")
            print(f"Settings confirmed selected Romaji via {route} at {target}", flush=True)
            send("tap", *map(str, target))

        for _ in range(4):
            try:
                if romaji_installed(read_elements(timeout=5)):
                    print("Settings AX verified the installed Japanese Romaji keyboard", flush=True)
                    return
            except (ValueError, subprocess.SubprocessError):
                pass
            time.sleep(0.35)
        raise AssertionError("The installed Keyboards list did not confirm Japanese Romaji")

    def install_japanese_input_mode():
        launch("com.apple.Preferences")
        tap_labels("General", scroll=True, timeout=45, settings=True, startup_app="Settings")
        tap_labels("Keyboard", scroll=True, settings=True)
        record_settings("keyboard-parent")

        # On iOS the Keyboard parent has a disclosure row, and its destination may label its header Keyboards.
        for horizontal in (0.8, 0.5):
            try:
                visible_element(ADD_KEYBOARD, timeout=2, settings=True)
                break
            except AssertionError:
                tap_labels("Keyboards", scroll=True, settings=True, horizontal=horizontal)
        visible_element(ADD_KEYBOARD, scroll=True, settings=True, timeout=5)
        record_settings("keyboards-list")
        tap_labels(*ADD_KEYBOARD, settings=True)
        record_settings("add-keyboard")
        tap_labels("Japanese", "日本語", timeout=60, settings=True, keyboard_swipes=12)
        tap_labels("Romaji", "Rōmaji", "ローマ字", settings=True)
        confirm_romaji_layout()
        record_settings("japanese-installed")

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

    try:
        install_japanese_input_mode()
    except (AssertionError, OSError, ValueError, subprocess.SubprocessError):
        record_settings("settings-failure", screenshot=True)
        raise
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
