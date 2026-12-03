"""Test the Sheet ownership state machine with a delayed-render Binding and no SwiftUI SDK."""

import argparse
from pathlib import Path
import subprocess
import tempfile


SHIM = """import Foundation
private struct Transaction {
    var sheetTriggerOpening: SheetTriggerOpening?
}

private struct Binding<Value> {
    let read: () -> Value
    let write: (Value, Transaction) -> Void
    var transaction = Transaction()

    var wrappedValue: Value {
        get { read() }
        nonmutating set { write(newValue, transaction) }
    }

    func transaction(_ transaction: Transaction) -> Self {
        Self(read: read, write: write, transaction: transaction)
    }
}

private func withTransaction<Value>(
    _ keyPath: WritableKeyPath<Transaction, Value>, _ value: Value, _ action: () -> Void
) {
    action()
}
"""

TESTS = """
@MainActor
private final class DelayedBinding {
    var value = false
    var pending: (value: Bool, transaction: Transaction)?
    var writes = 0

    var binding: Binding<Bool> {
        Binding(read: { self.value }, write: { value, transaction in
            self.writes += 1
            self.pending = (value, transaction)
        })
    }

    func flush() -> SheetTriggerOpening? {
        guard let pending else { return nil }
        self.pending = nil
        value = pending.value
        return pending.transaction.sheetTriggerOpening
    }
}

@MainActor
private func verify() {
    let outer = DelayedBinding()
    let inner = DelayedBinding()
    let native = DelayedBinding()
    let outerScope = SheetTriggerFocusScope()
    let innerScope = SheetTriggerFocusScope()
    let outerContext = SheetTriggerFocusContext(presented: outer.binding, scope: outerScope, parent: nil)
    let innerContext = SheetTriggerFocusContext(presented: inner.binding, scope: innerScope, parent: outerContext)
    let first = SheetTriggerFocusTarget()
    let second = SheetTriggerFocusTarget()
    var calls: [String] = []
    first.restore = { calls.append("first") }
    second.restore = { calls.append("second") }

    func close(_ scope: SheetTriggerFocusScope, _ state: DelayedBinding) {
        state.value = false
        scope.observePresentation(false, opening: nil)
        scope.restoreTrigger()
    }

    // The setter returns while the rendered binding still says false. Track acceptance at the tagged update.
    innerContext.toggle(outer.binding, from: first)
    precondition(!outer.value && outer.writes == 1)
    let opening = outer.flush()!
    outerScope.observePresentation(true, opening: opening)
    opening.observeTrigger(second)
    opening.observeTrigger(first)
    close(outerScope, outer)
    precondition(calls == ["first"])

    // Trigger and scope can report in either order. The nested trigger restore belongs to its own scope.
    innerContext.toggle(inner.binding, from: second)
    let innerOpening = inner.flush()!
    innerOpening.observeTrigger(second)
    innerScope.observePresentation(true, opening: innerOpening)
    close(innerScope, inner)
    precondition(calls == ["first", "second"])

    let rejected = DelayedBinding()
    innerContext.toggle(rejected.binding, from: first)
    precondition(!rejected.value && rejected.writes == 1)
    // A tagged containing side effect without the initiating trigger's acceptance must not claim focus.
    let rejectedOpening = rejected.pending!.transaction.sheetTriggerOpening
    outer.value = true
    outerScope.observePresentation(true, opening: rejectedOpening)
    close(outerScope, outer)
    precondition(calls == ["first", "second"])

    innerContext.toggle(native.binding, from: second)
    let nativeOpening = native.flush()!
    nativeOpening.observeTrigger(second)
    // Neither edge appeared in the native transaction. A later unrelated update has no opening tag.
    outer.value = true
    outerScope.observePresentation(true, opening: nil)
    close(outerScope, outer)
    precondition(calls == ["first", "second"])

    innerContext.toggle(outer.binding, from: first)
    let ambiguous = outer.flush()!
    ambiguous.observeTrigger(first)
    outerScope.observePresentation(true, opening: ambiguous)
    inner.value = true
    innerScope.observePresentation(true, opening: ambiguous)
    close(innerScope, inner)
    close(outerScope, outer)
    precondition(calls == ["first", "second"])

    innerContext.toggle(outer.binding, from: first)
    let interrupted = outer.flush()!
    interrupted.observeTrigger(first)
    outerScope.observePresentation(true, opening: interrupted)
    outer.value = false
    outerScope.observePresentation(false, opening: nil)
    innerContext.toggle(outer.binding, from: second)
    let reopened = outer.flush()!
    reopened.observeTrigger(second)
    outerScope.observePresentation(true, opening: reopened)
    close(outerScope, outer)
    precondition(calls == ["first", "second", "second"])

    innerContext.toggle(outer.binding, from: first)
    outerScope.reset()
    let removedHost = outer.flush()!
    removedHost.observeTrigger(first)
    outerScope.observePresentation(true, opening: removedHost)
    close(outerScope, outer)
    innerContext.toggle(outer.binding, from: second)
    let removedTrigger = outer.flush()!
    removedTrigger.observeTrigger(second)
    outerScope.observePresentation(true, opening: removedTrigger)
    second.restore = nil
    close(outerScope, outer)
    precondition(calls == ["first", "second", "second"])
    print("PASS: delayed acceptance, nested origin, rejection, unrelated and ambiguous opening, reopen, and removed host/trigger")
}

verify()
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--swift", default="swift")
    args = parser.parse_args()
    product = (Path(__file__).resolve().parent.parent / "Sources/ComposeFoundationSwiftUI/FoundationSheet.swift").read_text()
    coordinator = product.split("@MainActor\nprivate final class SheetTriggerFocusTarget", 1)[1]
    coordinator = "@MainActor\nprivate final class SheetTriggerFocusTarget" + coordinator.split(
        "@available(iOS 17, macOS 14, *)\nprivate struct SheetTriggerOpeningKey", 1
    )[0]
    context = product.split("@MainActor\nprivate final class SheetTriggerFocusContext", 1)[1]
    context = "@MainActor\nprivate final class SheetTriggerFocusContext" + context.split(
        "private struct SheetTriggerFocusContextKey", 1
    )[0]
    with tempfile.TemporaryDirectory(prefix="sheet-opening-model-") as directory:
        script = Path(directory) / "model.swift"
        cache = Path(directory) / "modules"
        script.write_text(SHIM + coordinator + context + TESTS)
        subprocess.run([args.swift, "-swift-version", "6", "-module-cache-path", str(cache), str(script)], check=True)


if __name__ == "__main__":
    main()
