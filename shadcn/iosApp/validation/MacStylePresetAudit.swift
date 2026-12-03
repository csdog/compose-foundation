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

        let controls = HStack(spacing: 0) {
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
        .environment(\.layoutDirection, .rightToLeft)

        // Paint independent references beside the controls in the same bitmap and color space.
        let sample = HStack(spacing: 0) {
            controls
            palette.secondary.frame(width: 96, height: 44)
            palette.input.opacity(0.3).frame(width: 96, height: 44).background(palette.background)
            palette.muted.opacity(0.5).frame(width: 96, height: 44).background(palette.card)
        }
        .frame(width: 576, height: 96)
        .background(palette.background)
        .environment(\.layoutDirection, .leftToRight)
        .environment(\.colorScheme, .dark)
        .shadcnTheme(Theme(preset: .nova, dark: palette))
        // Use the same live AppKit layout and bitmap path as the preset checks above.
        let host = NSHostingView(rootView: sample)
        window.contentView = host
        window.setContentSize(NSSize(width: 576, height: 96))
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
              bitmap.pixelsWide >= 576, bitmap.pixelsHigh >= 96,
              bitmap.pixelsWide * 96 == bitmap.pixelsHigh * 576,
              (1...16).contains(bitmap.bitsPerSample), bitmap.colorSpace.colorSpaceModel == .rgb else {
            require(false, "The live RTL color probe must capture the controls and references at a known bit depth")
            return
        }

        // Each sample can round by half a bitmap code value. Compare the sum
        // of those errors in the shared bitmap color space, before sRGB conversion.
        let maximumCode = CGFloat((1 << bitmap.bitsPerSample) - 1)
        let allowedCodeDifference = 1
        func pixel(x: Int, y: Int) -> NSColor? {
            bitmap.colorAt(x: x * bitmap.pixelsWide / 576, y: y * bitmap.pixelsHigh / 96)?
                .usingColorSpace(bitmap.colorSpace)
        }
        func describe(_ color: NSColor?) -> String {
            guard let color = color?.usingColorSpace(.sRGB) else { return "unavailable" }
            return String(format: "%.3f/%.3f/%.3f", color.redComponent, color.greenComponent, color.blueComponent)
        }
        func codes(_ color: NSColor) -> [Int] {
            [color.redComponent, color.greenComponent, color.blueComponent].map {
                Int(($0 * maximumCode).rounded())
            }
        }
        func matches(_ sample: NSColor?, _ reference: NSColor) -> Bool {
            guard let sample else { return false }
            return zip(codes(sample), codes(reference)).allSatisfy { abs($0.0 - $0.1) <= allowedCodeDifference }
        }

        let positions = [48, 144, 240]
        let centers = positions.map { pixel(x: $0, y: 48) }
        let references = positions.map { pixel(x: $0 + 288, y: 48) }
        print("RTL roles \(bitmap.pixelsWide)x\(bitmap.pixelsHigh), \(bitmap.bitsPerSample) bits per channel, tolerance \(allowedCodeDifference) code value")
        print("RTL roles physical left/center/right sRGB: \(centers.map(describe)), references: \(references.map(describe))")
        guard let secondary = references[0], let outline = references[1], let footer = references[2] else {
            require(false, "The independent reference swatches must provide valid pixels")
            return
        }
        let red = codes(secondary)
        let green = codes(outline)
        let blue = codes(footer)
        require(red[0] > max(red[1], red[2]) + allowedCodeDifference
                && green[1] > max(green[0], green[2]) + allowedCodeDifference
                && blue[2] > max(blue[0], blue[1]) + allowedCodeDifference,
                "The reference swatches must remain visibly red, green and blue in physical order")

        let footerMatches = positions.map { x in
            (4..<92).filter { y in matches(pixel(x: x, y: y), footer) }.count
        }
        print("RTL roles physical left/center/right calibrated footer rows: \(footerMatches)")
        require(matches(centers[0], secondary), "The physical left button must match the secondary reference")
        require(matches(centers[1], outline), "The physical center outline must match input at 30 percent over the page")
        require(footerMatches[0] == 0 && footerMatches[1] == 0 && footerMatches[2] >= 12,
                "The physical right Card footer must match muted at 50 percent over the card")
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
