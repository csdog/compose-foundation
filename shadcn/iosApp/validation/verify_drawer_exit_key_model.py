"""Compile and exercise the exact Drawer event filter against split key pairs."""

from pathlib import Path
import subprocess
import sys
import tempfile


DRAWER_EVENT_MODEL = """\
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

final class FilterHarness {
    private var interceptedDowns: Set<UInt16> = []
    private static func isDrawerKey(_ event: NSEvent) -> Bool { event.isDrawerKey }

    func blocks(_ event: NSEvent, exiting: Bool) -> Bool {
        filter(event, exiting: exiting) == nil
    }
    // PRODUCT_FILTER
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
print("PASS: Drawer releases remain paired across live reopen without stealing new or modified input")
"""


def main(source):
    text = source.read_text(encoding="utf-8")
    start = text.index("    private func filter(_ event: NSEvent, exiting: Bool)")
    end = text.index("    private static func isDrawerKey(", start)
    program = DRAWER_EVENT_MODEL.replace("    // PRODUCT_FILTER", text[start:end].rstrip())
    with tempfile.TemporaryDirectory() as directory:
        model = Path(directory) / "DrawerExitKeyModel.swift"
        model.write_text(program, encoding="utf-8")
        subprocess.run(["xcrun", "swift", "-swift-version", "6", str(model)], check=True, timeout=30)


if __name__ == "__main__":
    main(Path(sys.argv[1]))
