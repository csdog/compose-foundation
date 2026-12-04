"""Compile and exercise the exact Drawer event routing and key-pair lifecycle."""

from pathlib import Path
import subprocess
import sys
import tempfile


DRAWER_EVENT_MODEL = """\
import Foundation

struct NSEvent {
    enum EventType { case keyDown, keyUp }
    struct ModifierFlags: OptionSet, Sendable {
        let rawValue: Int
        static let command = Self(rawValue: 1 << 0)
        static let control = Self(rawValue: 1 << 1)
        static let option = Self(rawValue: 1 << 2)
        static let shift = Self(rawValue: 1 << 3)
        static let help = Self(rawValue: 1 << 4)
    }
    var type: EventType
    var keyCode: UInt16
    var modifierFlags: ModifierFlags = []
    var isARepeat = false
    var isDrawerKey = true
}

struct Binding<Value> { let wrappedValue: Value }

final class FilterHarness {
    private var interceptedDowns: Set<UInt16> = []
    private var preparedGeneration: UUID?
    private var enabledGeneration: UUID?
    private var presentation: Binding<Bool>?
    private(set) var monitorActive = false
    private static func isDrawerKey(_ event: NSEvent) -> Bool { event.isDrawerKey }

    func blocks(_ event: NSEvent, exiting: Bool) -> Bool {
        filter(event, exiting: exiting) == nil
    }

    func prepare(_ generation: UUID, presented: Bool) {
        preparedGeneration = generation
        enabledGeneration = generation
        presentation = Binding(wrappedValue: presented)
        monitorActive = true
    }

    func blocks(_ event: NSEvent) -> Bool {
        monitorActive && route(event) == nil
    }

    func resign() { windowResignedKey() }

    private func removeMonitor() {
        monitorActive = false
        interceptedDowns.removeAll()
    }

    // PRODUCT_ROUTING
}

let filter = FilterHarness()
let down = NSEvent(type: .keyDown, keyCode: 35)
let up = NSEvent(type: .keyUp, keyCode: 35)
let otherUp = NSEvent(type: .keyUp, keyCode: 11)
assert(filter.blocks(down, exiting: true))
assert(!filter.blocks(otherUp, exiting: false))
assert(filter.blocks(up, exiting: false))
assert(!filter.blocks(up, exiting: false))
assert(!filter.blocks(down, exiting: false))
assert(!filter.blocks(up, exiting: true))
assert(filter.blocks(down, exiting: true))
assert(!filter.blocks(down, exiting: false))
assert(!filter.blocks(up, exiting: false))
var modifiedDown = down
modifiedDown.modifierFlags = [.command]
assert(!filter.blocks(modifiedDown, exiting: true))
assert(!filter.blocks(up, exiting: false))
assert(filter.blocks(down, exiting: true))
var modifiedUp = up
modifiedUp.modifierFlags = [.shift]
assert(!filter.blocks(modifiedUp, exiting: false))
assert(!filter.blocks(up, exiting: false))

let generation = UUID()
let nextGeneration = UUID()
let otherDown = NSEvent(type: .keyDown, keyCode: 11)
var repeatDown = down
repeatDown.isARepeat = true

// Reversal keeps the original held key intercepted while allowing fresh input.
let reversed = FilterHarness()
reversed.prepare(generation, presented: false)
assert(reversed.blocks(down))
reversed.prepare(nextGeneration, presented: true)
assert(reversed.blocks(repeatDown))
assert(!reversed.blocks(otherDown))
assert(!reversed.blocks(otherUp))
assert(reversed.blocks(up))
assert(!reversed.blocks(down))
assert(!reversed.blocks(repeatDown))
assert(!reversed.blocks(up))

// Native completion releases the modal guard but drains both held physical pairs.
let complete = FilterHarness()
complete.prepare(generation, presented: false)
assert(complete.blocks(down))
assert(complete.blocks(otherDown))
complete.complete(generation: nextGeneration)
assert(complete.blocks(NSEvent(type: .keyDown, keyCode: 12)))
assert(complete.blocks(NSEvent(type: .keyUp, keyCode: 12)))
complete.complete(generation: generation)
assert(complete.monitorActive)
assert(complete.blocks(repeatDown))
assert(!complete.blocks(NSEvent(type: .keyDown, keyCode: 12)))
assert(!complete.blocks(NSEvent(type: .keyUp, keyCode: 12)))
assert(complete.blocks(up))
assert(complete.monitorActive)
assert(complete.blocks(otherUp))
assert(!complete.monitorActive)

// A new physical press of the same key and window resignation drop stale pairing.
let newPress = FilterHarness()
newPress.prepare(generation, presented: false)
assert(newPress.blocks(down))
newPress.complete(generation: generation)
assert(!newPress.blocks(down))
assert(!newPress.monitorActive)
assert(!newPress.blocks(up))
newPress.prepare(nextGeneration, presented: false)
assert(newPress.blocks(down))
newPress.complete(generation: nextGeneration)
newPress.resign()
assert(!newPress.monitorActive)
assert(!newPress.blocks(up))

let modifiers = FilterHarness()
modifiers.prepare(generation, presented: false)
assert(modifiers.blocks(down))
modifiers.complete(generation: generation)
var modifiedRepeat = repeatDown
modifiedRepeat.modifierFlags = [.option]
assert(!modifiers.blocks(modifiedRepeat))
assert(!modifiers.blocks(modifiedUp))
assert(!modifiers.monitorActive)

print("PASS: Drawer held keys stay paired after reversal and dismissal without stealing fresh or modified input")
"""


def main(source):
    text = source.read_text(encoding="utf-8")
    boundaries = (
        ("    func complete(generation: UUID)", "    func end(generation:"),
        ("    private func windowResignedKey()", "    private func removeMonitor()"),
        ("    private func route(_ event: NSEvent)", "    private static func isDrawerKey("),
    )
    routing = "\n\n".join(text[text.index(start):text.index(end, text.index(start))].rstrip()
                          for start, end in boundaries)
    program = DRAWER_EVENT_MODEL.replace("    // PRODUCT_ROUTING", routing)
    with tempfile.TemporaryDirectory() as directory:
        model = Path(directory) / "DrawerExitKeyModel.swift"
        model.write_text(program, encoding="utf-8")
        subprocess.run(["xcrun", "swift", "-swift-version", "6", str(model)], check=True, timeout=30)


if __name__ == "__main__":
    main(Path(sys.argv[1]))
