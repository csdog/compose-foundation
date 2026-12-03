import AppKit
import SwiftUI

@MainActor
private final class ChoiceAuditState: ObservableObject {
    @Published var selection: String?
    @Published var longSelection: String?
    @Published var showsNarrowTrigger = false
}

private struct ChoiceAuditFixture: View {
    @ObservedObject var state: ChoiceAuditState

    var body: some View {
        VStack(spacing: 0) {
            if state.showsNarrowTrigger {
                narrowTrigger
            } else {
                FoundationCombobox("Choose produce", groups: [
                    .init("Fruit", choices: [.init("Apple", value: "apple"), .init("Apricot", value: "apricot", isEnabled: false)]),
                    .init("Empty group", choices: []),
                    .init("Vegetables", choices: [.init("Carrot", value: "carrot"), .init("Celery", value: "celery")]),
                ], selection: $state.selection)
                .frame(width: 280)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 70)
        .frame(width: 360, height: 400)
        .foundationTheme(FoundationTheme(preset: .nova))
    }

    private var narrowTrigger: some View {
        var palette = FoundationPalette.neutralLight
        palette.foreground = .red
        palette.mutedForeground = .red
        palette.input = Color(red: 0, green: 0, blue: 1)
        return FoundationCombobox(
            "Choose a very long value from the narrow Combobox to verify the placeholder",
            choices: [.init("This currently selected value also needs the full width of the Combobox trigger",
                            value: "long")],
            selection: $state.longSelection
        )
        .frame(width: 144)
        .background(Color.white)
        .foundationTheme(FoundationTheme(preset: .nova, light: palette))
        .environment(\.colorScheme, .light)
        .environment(\.layoutDirection, .leftToRight)
    }
}

@main @MainActor
enum MacGroupedComboboxAudit {
    static func main() {
        let app = NSApplication.shared
        let state = ChoiceAuditState()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 400),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: ChoiceAuditFixture(state: state))
        app.setActivationPolicy(.regular)
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(400))
            require(window.isKeyWindow, "The audit window needs focus")

            await openCombobox(in: window)
            await press(125, "\u{F701}")
            await press(125, "\u{F701}")
            await press(36, "\r")
            require(state.selection == "carrot", "Down should cross an empty group and a disabled choice before Return")

            await openCombobox(in: window)
            await press(126, "\u{F700}")
            await press(53, "\u{1B}")
            require(state.selection == "carrot", "Escape should preserve the selected value")

            await openCombobox(in: window)
            await press(126, "\u{F700}")
            await press(36, "\r")
            require(state.selection == "celery", "Up should wrap to the last enabled choice after reopening")

            state.showsNarrowTrigger = true
            await verifyNarrowTrigger(in: window, label: "placeholder")
            state.longSelection = "long"
            await verifyNarrowTrigger(in: window, label: "selected value")
            print("PASS: Grouped Combobox skips disabled choices, selects across groups, preserves selection on Escape, and constrains long values")
            exit(0)
        }
        app.run()
    }

    private static func verifyNarrowTrigger(in window: NSWindow, label: String) async {
        try? await Task.sleep(for: .milliseconds(180))
        guard let host = window.contentView else {
            require(false, "Could not capture the narrow Combobox \(label)")
            return
        }
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            require(false, "Could not capture the narrow Combobox \(label)")
            return
        }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsHigh) / host.bounds.height
        var textRows: [Int] = []
        var borderRows: [Int] = []
        let center = bitmap.pixelsWide / 2
        let radius = Int(76 * scale)
        let textEnd = center + Int(36 * scale)
        for row in 0..<bitmap.pixelsHigh {
            var hasText = false
            var hasBorder = false
            for column in (center - radius)...(center + radius) {
                guard let pixel = bitmap.colorAt(x: column, y: row)?.usingColorSpace(.sRGB) else { continue }
                if column < textEnd {
                    hasText = hasText || (pixel.redComponent > 0.6 && max(pixel.greenComponent, pixel.blueComponent) < 0.45)
                }
                hasBorder = hasBorder || (pixel.blueComponent > 0.6 && max(pixel.redComponent, pixel.greenComponent) < 0.45)
            }
            if hasText { textRows.append(row) }
            if hasBorder { borderRows.append(row) }
        }
        guard let firstText = textRows.first, let lastText = textRows.last,
              let firstBorder = borderRows.first, let lastBorder = borderRows.last else {
            require(false, "The narrow Combobox must show its \(label) and outline")
            return
        }
        require(firstBorder < firstText && lastText < lastBorder &&
                CGFloat(lastText - firstText + 1) <= 22 * scale,
                "The long Combobox \(label) should fit inside its outline on one line")
    }

    private static func openCombobox(in window: NSWindow) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: NSPoint(x: 180, y: 308), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ) else { continue }
            NSApplication.shared.postEvent(event, atStart: false)
            try? await Task.sleep(for: .milliseconds(100))
        }
        try? await Task.sleep(for: .milliseconds(300))
    }

    private static func press(_ code: UInt16, _ characters: String) async {
        let app = NSApplication.shared
        guard let window = app.keyWindow else { return }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: code
            ) else { continue }
            app.sendEvent(event)
        }
        try? await Task.sleep(for: .milliseconds(140))
    }

    private static func require(_ condition: Bool, _ message: String) {
        if !condition {
            print("FAIL: \(message)")
            exit(1)
        }
    }
}
