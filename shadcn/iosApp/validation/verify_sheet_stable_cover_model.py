"""Run the diagnostic Sheet cover state machine without the SwiftUI SDK."""

import argparse
from pathlib import Path
import subprocess
import tempfile


TESTS = """
private func verifyColdClose() {
    let prematureExit = UUID()
    var state = SheetStableCoverAuditState()
    state.open()
    precondition(state.hostPresented && !state.panelVisible)
    precondition(!state.canStartExit, "a mounting cover must wait to appear before dismissing")

    state.beginExit(prematureExit)
    state.commitExit(prematureExit)
    precondition(state.hostPresented && !state.panelVisible && state.visualExit == nil)
    precondition(!state.nativeDismissed())

    state.hostAppeared(wantsPresentation: false)
    precondition(!state.hostPresented && !state.panelVisible && state.visualExit == nil)
    state.open()
    precondition(!state.hostPresented, "wait for the previous native dismissal before reopening")
    precondition(state.nativeDismissed())
    precondition(!state.nativeDismissed())

    state.open()
    state.hostAppeared(wantsPresentation: true)
    precondition(state.hostPresented && state.panelVisible)
}

private func verifyReassertionAndReversal() {
    let staleExit = UUID()
    var state = SheetStableCoverAuditState()
    state.open()
    state.beginExit(staleExit)
    state.open()
    state.hostAppeared(wantsPresentation: true)
    precondition(state.hostPresented && state.panelVisible && state.canStartExit)

    state.beginExit(staleExit)
    precondition(state.hostPresented && !state.panelVisible && state.visualExit == staleExit)
    precondition(state.recordExitFrame(staleExit))
    precondition(!state.recordExitFrame(staleExit))
    state.open()
    state.commitExit(staleExit)
    precondition(state.hostPresented && state.panelVisible)

    let finalExit = UUID()
    state.beginExit(finalExit)
    precondition(!state.recordExitFrame(staleExit))
    precondition(state.recordExitFrame(finalExit))
    state.commitExit(staleExit)
    precondition(state.hostPresented && state.visualExit == finalExit)
    state.commitExit(finalExit)
    precondition(!state.hostPresented && !state.panelVisible)
    precondition(state.nativeDismissed())
    precondition(!state.nativeDismissed())
}

verifyColdClose()
verifyReassertionAndReversal()
print("PASS: close before appearance, reopen, reassertion before appearance, and visual reversal")
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--swift", default="swift")
    args = parser.parse_args()

    product = Path(__file__).resolve().parent.parent / "Sources/ComposeFoundationSwiftUI/FoundationSheet.swift"
    start = "private struct SheetStableCoverAuditState {"
    state = product.read_text().split(start, 1)[1].split("private struct SheetStableCoverAuditMotion:", 1)[0]
    with tempfile.TemporaryDirectory(prefix="sheet-stable-cover-model-") as directory:
        script = Path(directory) / "model.swift"
        cache = Path(directory) / "modules"
        script.write_text("import Foundation\n" + start + state + TESTS)
        subprocess.run([args.swift, "-swift-version", "6", "-module-cache-path", str(cache), str(script)], check=True)


if __name__ == "__main__":
    main()
