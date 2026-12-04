import AppKit
import SwiftUI

@MainActor
private final class AccordionResult: ObservableObject {
    @Published var expanded: Set<Int> = []
    @Published var allowsMultiple = false
    @Published var isEnabled = true
    private(set) var writes = 0
    var panelActions: [Int] = []
    var panelFont: Font?
    var heights: [CGFloat] = []

    func update(_ values: Set<Int>) {
        writes += 1
        expanded = values
    }
}

private struct AccordionPanelLabel: View {
    @Environment(\.font) private var font
    let value: Int
    let result: AccordionResult

    var body: some View {
        Text("Panel \(value)")
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .contentShape(Rectangle())
            .onAppear { result.panelFont = font }
    }
}

private struct AccordionProbe: View {
    @ObservedObject var result: AccordionResult
    static let ancestorFont = Font.system(size: 22, weight: .semibold, design: .monospaced)

    var body: some View {
        Accordion(
            [
                Choice("First", value: 1),
                Choice("Disabled", value: 2, isEnabled: false),
                Choice("Third", value: 3),
            ],
            expanded: Binding(get: { result.expanded }, set: { result.update($0) }),
            allowsMultiple: result.allowsMultiple
        ) { value in
            Button { result.panelActions.append(value) } label: {
                AccordionPanelLabel(value: value, result: result)
            }
            .buttonStyle(PlainButtonStyle())
        }
        .font(Self.ancestorFont)
        .disabled(!result.isEnabled)
        .shadcnTheme(Theme(preset: .nova))
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onAppear { result.heights.append(geometry.size.height) }
                    .onChange(of: geometry.size.height) { result.heights.append($0) }
            }
        }
        .padding(20)
        .frame(width: 320, height: 280, alignment: .topLeading)
    }
}

@main @MainActor
enum MacAccordionInteractionAudit {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let result = AccordionResult()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 280),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.contentView = NSHostingView(rootView: AccordionProbe(result: result))
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(400))
            require(window.isKeyWindow, "The audit window needs focus")

            @MainActor
            func expect(_ values: Set<Int>, writes: Int, after topOffset: CGFloat) async {
                await click(topOffset: topOffset, window: window)
                require(result.expanded == values && result.writes == writes,
                        "Click at \(topOffset): expected \(values) in \(writes) writes, got \(result.expanded) in \(result.writes)")
            }

            await expect([1], writes: 1, after: 42)
            require(result.panelFont == AccordionProbe.ancestorFont,
                    "A nested panel control should receive the caller's font environment")
            await expect([1], writes: 1, after: 127)
            await expect([3], writes: 2, after: 172)
            await expect([], writes: 3, after: 132)

            result.allowsMultiple = true
            try? await Task.sleep(for: .milliseconds(150))
            await expect([1], writes: 4, after: 42)
            await expect([1, 3], writes: 5, after: 172)
            await expect([3], writes: 6, after: 42)

            result.expanded = [2]
            try? await Task.sleep(for: .milliseconds(150))
            await expect([2], writes: 6, after: 87)
            await expect([2], writes: 6, after: 124)
            require(result.panelActions == [2], "An externally expanded disabled item's panel should remain interactive")

            result.isEnabled = false
            try? await Task.sleep(for: .milliseconds(150))
            await expect([2], writes: 6, after: 42)
            await expect([2], writes: 6, after: 124)
            require(result.panelActions == [2], "Disabling the whole Accordion should disable its panel controls")

            if #available(macOS 13, *) {
                await verifyMotion(result)
            }
            print("PASS: Nova Accordion opens and closes independently, respects disabled states, and writes once per action")
            exit(0)
        }
        app.run()
    }

    private static func verifyMotion(_ result: AccordionResult) async {
        let reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let requireReducedMotion = CommandLine.arguments.contains("--require-reduced-motion")
        require(!requireReducedMotion || reducedMotion, "Enable system Reduce Motion to run this audit")
        result.isEnabled = true
        result.expanded = []
        try? await Task.sleep(for: .milliseconds(300))
        guard let closed = result.heights.last else { require(false, "Missing closed geometry"); return }
        let motionStart = result.heights.count
        result.expanded = [1]
        try? await Task.sleep(for: .milliseconds(300))
        let opened = result.heights.last ?? closed
        require(abs(opened - closed - 40) < 1, "The 30-point test panel and its padding must fit at full height")

        func hasIntermediateHeight(since index: Int) -> Bool {
            result.heights.dropFirst(index).contains { $0 > closed + 1 && $0 < opened - 1 }
        }

        require(hasIntermediateHeight(since: motionStart) == !reducedMotion,
                "Open layout samples disagree with Reduce Motion=\(reducedMotion): \(Array(result.heights.dropFirst(motionStart)))")
        let closeStart = result.heights.count
        result.expanded = []
        try? await Task.sleep(for: .milliseconds(300))
        require(hasIntermediateHeight(since: closeStart) == !reducedMotion,
                "Close layout samples disagree with Reduce Motion=\(reducedMotion): \(Array(result.heights.dropFirst(closeStart)))")
        require(abs((result.heights.last ?? opened) - closed) < 1, "Closing should restore the original height")

        if !reducedMotion {
            let reversalStart = result.heights.count
            result.expanded = [1]
            for _ in 0..<30 {
                if hasIntermediateHeight(since: reversalStart) { break }
                try? await Task.sleep(for: .milliseconds(5))
            }
            require(hasIntermediateHeight(since: reversalStart) && abs((result.heights.last ?? opened) - opened) > 1,
                    "The reversal needs to begin while the opening height is still changing")
            result.expanded = []
            try? await Task.sleep(for: .milliseconds(300))
            require(abs((result.heights.last ?? opened) - closed) < 1, "Reversing an opening should settle at closed height")
        }
        require(result.expanded.isEmpty && result.writes == 6, "Controlled motion must not write back to the binding")
        print("TRACE: Accordion height, reversal when animated, and binding checks passed with Reduce Motion=\(reducedMotion)")
    }

    private static func require(_ condition: Bool, _ message: String) {
        guard condition else {
            print("FAIL: \(message)")
            exit(1)
        }
    }

    private static func click(topOffset: CGFloat, window: NSWindow) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(
                with: type, location: NSPoint(x: 220, y: 280 - topOffset), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ) {
                NSApplication.shared.postEvent(event, atStart: false)
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        try? await Task.sleep(for: .milliseconds(240))
    }
}
