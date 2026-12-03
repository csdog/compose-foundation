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
                await verifyRoleColorsInRTL(in: window)
                print("PASS: RTL preset and appearance clicks preserve form state and custom roles")
            }
            exit(0)
        }
        app.run()
    }

    private static func verifyRoleColorsInRTL(in window: NSWindow) async {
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
        .frame(width: 288, height: 96)
        .background(Color.black)
        .environment(\.layoutDirection, .rightToLeft)
        .environment(\.colorScheme, .dark)
        .shadcnTheme(Theme(preset: .nova, dark: palette))
        // Use the same live AppKit layout and bitmap path as the preset checks above.
        let host = NSHostingView(rootView: sample)
        window.contentView = host
        window.setContentSize(NSSize(width: 288, height: 96))
        try? await Task.sleep(for: .milliseconds(200))
        let png = render(host)
        let arguments = CommandLine.arguments
        if let flag = arguments.firstIndex(of: "--role-pixels"), flag + 1 < arguments.count {
            do {
                try png.write(to: URL(fileURLWithPath: arguments[flag + 1]), options: .atomic)
            } catch {
                require(false, "Could not save native role pixels: \(error.localizedDescription)")
            }
        }
        guard let bitmap = NSBitmapImageRep(data: png),
              bitmap.pixelsWide >= 288, bitmap.pixelsHigh >= 96,
              bitmap.pixelsWide * 96 == bitmap.pixelsHigh * 288 else {
            require(false, "The live RTL color probe must capture three fixed-width samples")
            return
        }
        func pixel(x: Int, y: Int) -> NSColor? {
            bitmap.colorAt(x: x * bitmap.pixelsWide / 288, y: y * bitmap.pixelsHigh / 96)?
                .usingColorSpace(.sRGB)
        }
        func describe(_ color: NSColor?) -> String {
            guard let color else { return "unavailable" }
            return String(format: "%.3f/%.3f/%.3f", color.redComponent, color.greenComponent, color.blueComponent)
        }
        func footerPixels(x: Int) -> [NSColor] {
            (4..<92).compactMap { pixel(x: x, y: $0) }
        }
        func isMutedBlue(_ color: NSColor) -> Bool {
            color.blueComponent > 0.25 && color.blueComponent < 0.9
                && color.redComponent < 0.1 && color.greenComponent < 0.1
        }
        let positions = [48, 144, 240]
        let centers = positions.map { pixel(x: $0, y: 48) }
        let blueRows = positions.map { footerPixels(x: $0).filter(isMutedBlue) }
        let blueCounts = blueRows.map(\.count)
        let blueSamples = blueRows.map { $0.max { lhs, rhs in lhs.blueComponent < rhs.blueComponent } }
        print("RTL roles \(bitmap.pixelsWide)x\(bitmap.pixelsHigh), physical left/center/right sRGB: \(centers.map(describe))")
        print("RTL roles physical left/center/right partial-blue rows: \(blueCounts), samples: \(blueSamples.map(describe))")
        let (secondary, outline) = (centers[0], centers[1])
        require(secondary.map { $0.redComponent > 0.8 && $0.greenComponent < 0.1 && $0.blueComponent < 0.1 } == true,
                "The physical left secondary button must use the red secondary role")
        require(outline.map { $0.greenComponent > 0.2 && $0.greenComponent < 0.8 && $0.redComponent < 0.1 && $0.blueComponent < 0.1 } == true,
                "The dark outline fill must use the green input role at partial opacity")
        require(blueCounts[2] >= 12,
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
