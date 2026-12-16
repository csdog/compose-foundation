import AppKit
import SwiftUI

@MainActor
private final class StyleAuditState: ObservableObject {
    @Published var preset: StylePreset = .nova
    @Published var scheme: ColorScheme = .light
    @Published var name = ""
    @Published var saves = 0
}

private struct StyleAuditFixture: View {
    @ObservedObject var state: StyleAuditState

    var body: some View {
        let theme = Theme(preset: state.preset)
        Card {
            VStack(spacing: 12) {
                Input("Display name", text: $state.name)
                    .frame(width: 240)
                Button("Save") { state.saves += 1 }
                    .buttonStyle(Shadcn.ButtonStyle())
            }
        }
        .frame(width: 480, height: 260)
        .background(theme.palette(for: state.scheme).background)
        .environment(\.colorScheme, state.scheme)
        .shadcnTheme(theme)
    }
}

@main @MainActor
enum MacStylePresetAudit {
    static func main() {
        let app = NSApplication.shared
        let state = StyleAuditState()
        let host = NSHostingView(rootView: StyleAuditFixture(state: state))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 260),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = host
        app.setActivationPolicy(.regular)
        window.center()
        window.makeKeyAndOrderFront(nil)
        let heights: [StylePreset: CGFloat] = [
            .vega: 36, .nova: 32, .maia: 36, .lyra: 32,
            .mira: 28, .luma: 36, .sera: 40, .rhea: 32,
        ]

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(350))
            require(window.isKeyWindow, "The audit window needs focus")

            await click(x: 151, y: 158, in: window)
            press(4, characters: "h", in: window)
            try? await Task.sleep(for: .milliseconds(150))
            require(state.name == "h", "Typing must update the input binding")
            await click(x: 240, y: 102, in: window)
            require(state.saves == 1, "The Save button must use the live view state")

            var allRenders: Set<Data> = []
            for scheme in [ColorScheme.light, ColorScheme.dark] {
                state.scheme = scheme
                for preset in StylePreset.allCases {
                    state.preset = preset
                    try? await Task.sleep(for: .milliseconds(140))
                    let expected = heights[preset]!
                    require(preset.metrics.inputHeight == expected, "Unexpected \(preset) input height")
                    require(allRenders.insert(render(host)).inserted, "Expected a distinct \(scheme) rendering for \(preset)")
                    require(state.name == "h" && state.saves == 1, "Changing the preset or appearance must preserve form state")
                }
            }
            state.scheme = .light
            state.preset = .nova
            try? await Task.sleep(for: .milliseconds(140))
            await click(x: 151, y: 158, in: window)
            press(124, characters: "\u{F703}", in: window)
            try? await Task.sleep(for: .milliseconds(150))
            guard let editor = window.firstResponder else {
                require(false, "The native field must be editing before switching presets")
                return
            }

            for scheme in [ColorScheme.light, ColorScheme.dark] {
                state.scheme = scheme
                for preset in StylePreset.allCases {
                    state.preset = preset
                    try? await Task.sleep(for: .milliseconds(140))
                    require(window.firstResponder === editor,
                            "The editor must keep focus in \(preset) / \(scheme)")
                }
            }

            press(4, characters: "h", in: window)
            try? await Task.sleep(for: .milliseconds(150))
            require(state.name == "hh" && state.saves == 1,
                    "Typing after switching must extend the existing text without another click")
            print("PASS: Eight style presets in both themes preserve editor focus, live input, and save state")
            exit(0)
        }
        app.run()
    }

    private static func render(_ view: NSView) -> Data {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            fatalError("Could not allocate a live window buffer")
        }
        view.cacheDisplay(in: view.bounds, to: image)
        guard let png = image.representation(using: .png, properties: [:]) else {
            fatalError("Could not read the live window buffer")
        }
        return png
    }

    private static func press(_ keyCode: UInt16, characters: String, in window: NSWindow) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
            ) else { continue }
            NSApplication.shared.postEvent(event, atStart: false)
        }
    }

    private static func click(x: CGFloat, y: CGFloat, in window: NSWindow) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ) else { continue }
            NSApplication.shared.postEvent(event, atStart: false)
            try? await Task.sleep(for: .milliseconds(120))
        }
    }

    private static func require(_ condition: Bool, _ message: String) {
        if !condition {
            print("FAIL: \(message)")
            exit(1)
        }
    }
}
