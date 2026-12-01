"""Write a temporary, logging-only copy of the menu source from PR #46."""

import argparse
import hashlib
from pathlib import Path


SOURCE_SHA256 = "3a03642168efcbff5993d1012f4d2e7eafbeb0a80325fd56520ab6502d3e9d93"

EVENT_LOGGER = """
#if os(iOS)
@available(iOS 17, *)
@MainActor
private final class MenuFocusOrderTrace: NSObject {
    private static let observer = MenuFocusOrderTrace()
    private static let logger = Logger(subsystem: "com.toutiaoyan.compose.foundation.menu-audit", category: "FocusOrder")
    private static var sequence = 0
    private var started = false

    static func start() {
        guard !observer.started else { return }
        observer.started = true
        NotificationCenter.default.addObserver(
            observer, selector: #selector(recordUpdate(_:)), name: UIFocusSystem.didUpdateNotification, object: nil
        )
    }

    static func record(_ event: String, _ details: String) {
        sequence += 1
        logger.notice("sequence=\\(sequence, privacy: .public) event=\\(event, privacy: .public) \\(details, privacy: .public)")
    }

    static func id(_ object: AnyObject?) -> String {
        object.map { String(describing: ObjectIdentifier($0)) } ?? "nil"
    }

    @objc private func recordUpdate(_ notification: Notification) {
        let context = notification.userInfo?[UIFocusSystem.focusUpdateContextUserInfoKey] as? UIFocusUpdateContext
        let source = notification.object as? UIFocusSystem
        Self.record("uikit-update", "source=\\(Self.id(source)) heading=\\(context?.focusHeading.rawValue.description ?? "nil") previous=\\(Self.id(context?.previouslyFocusedItem)) next=\\(Self.id(context?.nextFocusedItem)) current=\\(Self.id(source?.focusedItem))")
    }
}
#endif
"""


def instrument(source):
    def add_once(anchor, replacement):
        nonlocal source
        if source.count(anchor) != 1:
            raise ValueError(f"Expected one menu source location for {anchor!r}")
        source = source.replace(anchor, replacement)

    add_once("import QuartzCore", "import OSLog\nimport QuartzCore")
    add_once(
        "                popoverFocusRecovery?.observeSwiftUIFocus(previous: previous, current: current)",
        r'''                MenuFocusOrderTrace.record("swiftui-focus", "previous=\(previous ?? "nil") current=\(current ?? "nil") anchor=\(popoverAnchorID ?? "nil") recovery=\(MenuFocusOrderTrace.id(popoverFocusRecovery))")
                popoverFocusRecovery?.observeSwiftUIFocus(previous: previous, current: current)''',
    )
    add_once(
        "        returnID = id ?? openID\n        self.openID = nil",
        r'''        returnID = id ?? openID
        #if os(iOS)
        MenuFocusOrderTrace.record("dismiss-request", "group=\(openID) anchor=\(popoverAnchorID ?? "nil") target=\(returnID ?? "nil") focus=\(focus ?? "nil")")
        #endif
        self.openID = nil''',
    )
    add_once(
        "    private func restorePadPopoverFocus(in focusSystem: UIFocusSystem?, windowScene: UIWindowScene?) {",
        r'''    private func restorePadPopoverFocus(in focusSystem: UIFocusSystem?, windowScene: UIWindowScene?) {
        MenuFocusOrderTrace.record("restore-entry", "anchor=\(popoverAnchorID ?? "nil") target=\(returnID ?? "nil") focus=\(focus ?? "nil") native=\(MenuFocusOrderTrace.id(focusSystem?.focusedItem)) scene=\(windowScene?.activationState.rawValue ?? -1)")''',
    )
    add_once(
        "        popoverFocusRecovery = recovery\n        recovery.observeNextUpdate()",
        r'''        popoverFocusRecovery = recovery
        MenuFocusOrderTrace.record("armed", "anchor=\(anchor) target=\(returnID) recovery=\(MenuFocusOrderTrace.id(recovery))")
        recovery.observeNextUpdate()''',
    )
    add_once(
        "            focus = returnID\n        }\n        popoverFocusRecovery = recovery",
        r'''            MenuFocusOrderTrace.record("focus-write", "target=\(returnID) recovery=\(MenuFocusOrderTrace.id(recovery))")
            focus = returnID
        }
        popoverFocusRecovery = recovery''',
    )
    add_once(
        """                ?? UIFocusSystem.focusSystem(for: self)
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)""",
        r'''                ?? UIFocusSystem.focusSystem(for: self)
            MenuFocusOrderTrace.start()
            recordLifecycle("uikit-appeared")
        }

        override func viewWillDisappear(_ animated: Bool) {
            recordLifecycle("uikit-will-disappear")
            super.viewWillDisappear(animated)
        }

        override func viewDidDisappear(_ animated: Bool) {
            recordLifecycle("uikit-did-enter")
            super.viewDidDisappear(animated)
            recordLifecycle("uikit-did-after-super")''',
    )
    add_once(
        "            didDismiss?(focusSystem, matchesPresentation ? presentationScene : nil)\n        }",
        r'''            didDismiss?(focusSystem, matchesPresentation ? presentationScene : nil)
        }

        private func recordLifecycle(_ event: String) {
            MenuFocusOrderTrace.record(event, "controller=\(MenuFocusOrderTrace.id(self)) system=\(MenuFocusOrderTrace.id(focusSystem)) native=\(MenuFocusOrderTrace.id(focusSystem?.focusedItem))")
        }''',
    )
    add_once(
        "        guard let context, context.focusHeading.isEmpty, let next, automaticFocusItem == nil else {",
        r'''        MenuFocusOrderTrace.record("recovery-native-update", "recovery=\(MenuFocusOrderTrace.id(self)) heading=\(context?.focusHeading.rawValue.description ?? "nil") next=\(MenuFocusOrderTrace.id(next)) accepted=\(automaticFocusItem?.debugDescription ?? "nil") frames=\(remainingFrames)")
        guard let context, context.focusHeading.isEmpty, let next, automaticFocusItem == nil else {''',
    )
    add_once(
        "        if remainingFrames == 0 { cancel() }",
        r'''        if remainingFrames == 0 {
            MenuFocusOrderTrace.record("expired", "recovery=\(MenuFocusOrderTrace.id(self)) sawAnchor=\(sawAnchor) sawNative=\(automaticFocusItem != nil)")
            cancel()
        }''',
    )
    add_once(
        "        completion(self, restoredAnchor)",
        r'''        MenuFocusOrderTrace.record("finish", "recovery=\(MenuFocusOrderTrace.id(self)) matched=\(restoredAnchor) frames=\(remainingFrames)")
        completion(self, restoredAnchor)''',
    )
    return source + EVENT_LOGGER


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    if args.source.resolve() == args.output.resolve():
        parser.error("write the instrumented source to a separate temporary path")
    raw_source = args.source.read_bytes()
    if hashlib.sha256(raw_source).hexdigest() != SOURCE_SHA256:
        parser.error("source does not match FoundationMenuGroups.swift at b3f3802d")
    args.output.write_text(instrument(raw_source.decode("utf-8")), encoding="utf-8")


if __name__ == "__main__":
    main()
