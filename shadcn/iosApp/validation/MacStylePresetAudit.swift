import AppKit
import SwiftUI

@MainActor
private final class StyleAuditState: ObservableObject {
    @Published var preset: StylePreset = .nova
    @Published var scheme: ColorScheme = .light
    @Published var name = ""
    @Published var saves = 0
    @Published var testsRTLControls = false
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
        .overlay(alignment: .top) {
            if state.testsRTLControls {
                HStack(spacing: 0) {
                    Button("Use Nova") { state.preset = .nova }
                        .frame(width: 160, height: 44)
                    Button("Use dark appearance") { state.scheme = .dark }
                        .frame(width: 160, height: 44)
                }
            }
        }
        .environment(\.layoutDirection, state.testsRTLControls ? .rightToLeft : .leftToRight)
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
            typeLetter(in: window)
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
            print("PASS: Eight style presets in both themes preserve live input and save state")
            if CommandLine.arguments.contains("--rtl-roles") {
                state.preset = .vega
                state.scheme = .light
                state.testsRTLControls = true
                try? await Task.sleep(for: .milliseconds(140))
                await click(x: 320, y: 238, in: window)
                require(state.preset == .nova && state.scheme == .light,
                        "In RTL the physical right button switches Vega to Nova")
                await click(x: 160, y: 238, in: window)
                require(state.preset == .nova && state.scheme == .dark && state.name == "h" && state.saves == 1,
                        "In RTL the physical left button switches appearance without resetting the form")
                verifyRoleColorsInRTL()
                print("PASS: RTL preset and appearance clicks preserve form state and custom roles")
            }
            exit(0)
        }
        app.run()
    }

    private static func verifyRoleColorsInRTL() {
        var palette = Palette.neutralDark
        palette.background = .black
        palette.card = .black
        palette.border = .clear
        palette.muted = Color(red: 0, green: 0, blue: 1)
        palette.input = Color(red: 0, green: 1, blue: 0)
        palette.secondary = Color(red: 1, green: 0, blue: 0)

        let sample = HStack(spacing: 0) {
            Card {
                Color.clear.frame(height: 12)
            } footer: {
                Color.clear.frame(height: 12)
            }
            .frame(width: 96, height: 96)
            Button {} label: { Color.clear.frame(width: 52, height: 20) }
                .buttonStyle(Shadcn.ButtonStyle(.outline))
                .frame(width: 96, height: 96)
            Button {} label: { Color.clear.frame(width: 52, height: 20) }
                .buttonStyle(Shadcn.ButtonStyle(.secondary))
                .frame(width: 96, height: 96)
        }
        .background(Color.black)
        .environment(\.layoutDirection, .rightToLeft)
        .environment(\.colorScheme, .dark)
        .shadcnTheme(Theme(preset: .nova, dark: palette))
        let renderer = ImageRenderer(content: sample)
        renderer.scale = 1
        guard let image = renderer.cgImage, image.width == 288, image.height == 96 else {
            require(false, "The RTL color probe must render three fixed-width samples")
            return
        }
        let bitmap = NSBitmapImageRep(cgImage: image)
        func pixel(x: Int, y: Int) -> NSColor? {
            bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
        }
        let secondary = pixel(x: 48, y: 48)
        let outline = pixel(x: 144, y: 48)
        let footer = (4..<92).compactMap { pixel(x: 240, y: $0) }
        require(secondary.map { $0.redComponent > 0.8 && $0.greenComponent < 0.1 && $0.blueComponent < 0.1 } == true,
                "The physical left secondary button must use the red secondary role")
        require(outline.map { $0.greenComponent > 0.2 && $0.greenComponent < 0.8 && $0.redComponent < 0.1 && $0.blueComponent < 0.1 } == true,
                "The dark outline fill must use the green input role at partial opacity")
        require(footer.filter { $0.blueComponent > 0.25 && $0.redComponent < 0.1 && $0.greenComponent < 0.1 }.count >= 12,
                "The physical right Nova Card footer must use blue muted rather than red secondary")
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

    private static func typeLetter(in window: NSWindow) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: "h", charactersIgnoringModifiers: "h", isARepeat: false, keyCode: 4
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
