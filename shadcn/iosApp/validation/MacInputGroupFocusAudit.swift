import AppKit
import SwiftUI

@MainActor
private final class InputGroupResult: ObservableObject {
    @Published var query = ""
    @Published var outside = ""
    @Published var groupDisabled = false
    @Published var childrenDisabled = false
    var focused = false
    var actions = 0
}

private struct InputGroupProbe: View {
    private enum Field: Hashable { case query, outside }
    @ObservedObject var result: InputGroupResult
    @FocusState private var focus: Field?

    var body: some View {
        ZStack {
            Color.white
            InputGroup(axis: .horizontal, isFocused: focus == .query || result.groupDisabled) {
                TextField("Search", text: $result.query).textFieldStyle(.plain)
                    .focused($focus, equals: .query)
            } leading: {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
            } trailing: {
                Button { result.actions += 1 } label: {
                    Text("Clear").frame(width: 48, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(PlainButtonStyle())
            }
            .disabled(result.groupDisabled)
            .frame(width: 320)
            .position(x: 180, y: 72)
            TextField("Outside", text: $result.outside).textFieldStyle(.plain)
                .focused($focus, equals: .outside)
                .frame(width: 260, height: 44)
                .position(x: 180, y: 145)
        }
        .onChange(of: focus) { result.focused = $0 == .query }
        .environment(\.colorScheme, .light)
        .shadcnTheme(Theme(preset: .nova))
        .frame(width: 360, height: 200)
    }
}

private struct InputGroupDisabledAppearanceProbe: View {
    @ObservedObject var result: InputGroupResult
    private let inputColor = Color(.sRGB, red: 1, green: 0, blue: 1)
    private let buttonColor = Color(.sRGB, red: 0, green: 0, blue: 1)

    var body: some View {
        // Distinct colors let the audit measure each control independently.
        var groupPalette = Palette.neutralLight
        groupPalette.input = .clear
        groupPalette.primary = buttonColor
        var inputPalette = groupPalette
        inputPalette.card = inputColor

        return ZStack {
            Color.white
            InputGroup {
                Input("", text: .constant(""))
                    .accessibilityLabel(Text("Editor"))
                    .shadcnTheme(Theme(light: inputPalette))
                    .disabled(result.childrenDisabled)
                    .frame(width: 116)
            } leading: {
                EmptyView()
            } trailing: {
                Button {} label: { Color.clear.frame(width: 44, height: 12) }
                    .buttonStyle(Shadcn.ButtonStyle(.primary, size: .regular))
                    .disabled(result.childrenDisabled)
            }
            .disabled(result.groupDisabled)
            .shadcnTheme(Theme(preset: .nova, light: groupPalette))
            .position(x: 180, y: 40)
            swatches(opacity: 1, y: 85)
            swatches(opacity: 0.5, y: 120)
            swatches(opacity: 0.25, y: 155)
        }
        .environment(\.colorScheme, .light)
        .frame(width: 360, height: 200)
    }

    private func swatches(opacity: Double, y: CGFloat) -> some View {
        ZStack {
            inputColor.frame(width: 24, height: 24).opacity(opacity).position(x: 128, y: y)
            buttonColor.frame(width: 24, height: 24).opacity(opacity).position(x: 238, y: y)
        }
    }
}

@main @MainActor
enum MacInputGroupFocusAudit {
    static func main() {
        let app = NSApplication.shared
        if CommandLine.arguments.contains("--vertical-addon-spacing") {
            verifyVerticalAddonSpacing()
            return
        }
        verifyHorizontalBorder()
        app.setActivationPolicy(.regular)
        let result = InputGroupResult()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 200),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: InputGroupProbe(result: result))
        window.contentView = host
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(420))
            require(window.isKeyWindow, "The audit window needs focus")
            await click(x: 95, y: 55, in: window)
            let before = ringPixels(in: host)
            await click(x: 95, y: 128, in: window)
            require(result.focused, "Clicking the editor focuses it")
            require(ringPixels(in: host) > before + 8, "Focused editor draws a shared outer ring")
            typeLetter(in: window)
            try? await Task.sleep(for: .milliseconds(160))
            require(result.query == "h", "Native key events update the editor binding")
            await click(x: 305, y: 128, in: window)
            require(result.actions == 1, "The addon button runs independently")
            await click(x: 95, y: 55, in: window)
            require(!result.focused && ringPixels(in: host) == before, "Moving focus out clears the group ring")
            result.groupDisabled = true
            try? await Task.sleep(for: .milliseconds(150))
            require(ringPixels(in: host) == before, "A disabled group ignores a stale editor focus flag")
            await click(x: 95, y: 128, in: window)
            typeLetter(in: window)
            await click(x: 305, y: 128, in: window)
            require(!result.focused && result.query == "h" && result.actions == 1,
                    "A disabled group blocks editing and addon activation")
            await verifyDisabledAppearance(in: window, result: result)
            print("PASS: Input Group shows the editor focus ring and preserves text entry and independent addon actions")
            print("PASS: Disabling the group clears focus styling, blocks child actions, and dims the input and button once")
            exit(0)
        }
        app.run()
    }

    private static func verifyHorizontalBorder() {
        var palette = Palette.neutralLight
        palette.input = Color(.sRGB, red: 1, green: 0, blue: 0)
        palette.primary = Color(.sRGB, red: 0, green: 0, blue: 1)
        let editorColor = Color(.sRGB, red: 0, green: 1, blue: 0)

        for editorHeight: CGFloat in [20, 54] {
            let group = InputGroup {
                editorColor.frame(width: 80, height: editorHeight)
            } leading: {
                EmptyView()
            } trailing: {
                Button {} label: { Color.clear.frame(width: 32, height: 12) }
                    .buttonStyle(Shadcn.ButtonStyle(.primary, size: .regular))
            }
            .shadcnTheme(Theme(preset: .nova, light: palette))
            .environment(\.colorScheme, .light)
            guard let image = ImageRenderer(content: group).cgImage else {
                fatalError("Could not render the horizontal Input Group")
            }
            let bitmap = NSBitmapImageRep(cgImage: image)
            var border: Set<Int> = []
            var editor: Set<Int> = []
            var button: Set<Int> = []
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                          color.alphaComponent > 0.9 else { continue }
                    if color.redComponent > 0.8 && color.greenComponent < 0.2 && color.blueComponent < 0.2 {
                        border.insert(y)
                    } else if color.greenComponent > 0.8 && color.redComponent < 0.2 && color.blueComponent < 0.2 {
                        editor.insert(y)
                    } else if color.blueComponent > 0.8 && color.redComponent < 0.2 && color.greenComponent < 0.2 {
                        button.insert(y)
                    }
                }
            }
            let contents = editor.union(button)
            require(!editor.isEmpty && !button.isEmpty && (border.min() ?? .max) < (contents.min() ?? .min)
                    && (border.max() ?? .min) > (contents.max() ?? .max),
                    "The group border must enclose the regular addon and the \(editorHeight) pt editor")
        }
        print("PASS: Nova Input Group encloses both the regular button and taller editor content")
    }

    private static func verifyVerticalAddonSpacing() {
        let contentHeight: CGFloat = 44
        let verticalInset: CGFloat = 8
        let addonHeight: CGFloat = 20
        let spacing: CGFloat = 6
        let withoutAddons = contentHeight + 2 * verticalInset
        let addonExtent = addonHeight + spacing
        let addon = Rectangle().frame(width: 48, height: addonHeight)
        var failures = 0

        func measure<Leading: View, Trailing: View>(
            _ name: String,
            expected: CGFloat,
            @ViewBuilder leading: () -> Leading,
            @ViewBuilder trailing: () -> Trailing
        ) {
            let group = InputGroup(axis: .vertical) {
                Rectangle().frame(width: 120, height: contentHeight)
            } leading: {
                leading()
            } trailing: {
                trailing()
            }
            .frame(width: 160)
            .fixedSize(horizontal: false, vertical: true)
            .shadcnTheme(Theme(preset: .nova))
            let actual = NSHostingView(rootView: group).fittingSize.height
            print("Input Group \(name): expected \(expected) pt, got \(actual) pt")
            if !actual.isFinite || abs(expected - actual) >= 0.5 { failures += 1 }
        }

        measure("both EmptyView", expected: withoutAddons, leading: { EmptyView() }, trailing: { EmptyView() })
        measure("empty builder blocks", expected: withoutAddons, leading: {}, trailing: {})
        measure("leading only", expected: withoutAddons + addonExtent, leading: { addon }, trailing: { EmptyView() })
        measure("trailing only", expected: withoutAddons + addonExtent, leading: { EmptyView() }, trailing: { addon })
        measure("both present", expected: withoutAddons + 2 * addonExtent, leading: { addon }, trailing: { addon })
        for showLeading in [false, true] {
            for showTrailing in [false, true] {
                let expected = withoutAddons + (showLeading ? addonExtent : 0) + (showTrailing ? addonExtent : 0)
                measure("conditional leading=\(showLeading), trailing=\(showTrailing)", expected: expected) {
                    if showLeading { addon }
                } trailing: {
                    if showTrailing { addon }
                }
            }
        }
        measure("real zero-height view", expected: withoutAddons + spacing) {
            Rectangle().frame(width: 48, height: 0)
        } trailing: {
            EmptyView()
        }
        require(failures == 0, "\(failures) vertical Input Group spacing cases differ")
        print("PASS: Input Group applies vertical spacing only between resolved views")
    }

    private static func verifyDisabledAppearance(in window: NSWindow, result: InputGroupResult) async {
        result.groupDisabled = false
        let host = NSHostingView(rootView: InputGroupDisabledAppearanceProbe(result: result))
        window.contentView = host
        try? await Task.sleep(for: .milliseconds(150))
        let active = sampleAppearance(in: host, state: "enabled")

        result.childrenDisabled = true
        try? await Task.sleep(for: .milliseconds(150))
        let independent = sampleAppearance(in: host, state: "independent")

        result.childrenDisabled = false
        result.groupDisabled = true
        try? await Task.sleep(for: .milliseconds(150))
        let grouped = sampleAppearance(in: host, state: "grouped")

        result.groupDisabled = false
        try? await Task.sleep(for: .milliseconds(150))
        let restored = sampleAppearance(in: host, state: "restored")

        // Collect all four frames before asserting so one failing run yields every sample.
        for (state, samples, dimmed) in [("enabled", active, false), ("independent", independent, true),
                                          ("grouped", grouped, true), ("restored", restored, false)] {
            let opaque = samples.opaque
            let singleDim = samples.singleDim
            let doubleDim = samples.doubleDim
            require(opaque.input > singleDim.input + 0.10 && opaque.button > singleDim.button + 0.10 &&
                    singleDim.input > doubleDim.input + 0.10 && singleDim.button > doubleDim.button + 0.10,
                    "Calibration swatches must distinguish full, half, and quarter opacity for \(state)")
            require(samples.controls.matches(dimmed ? singleDim : opaque),
                    "Input and button opacity must match the calibration swatches for \(state)")
        }
        require(grouped.controls.matches(independent.controls),
                "Group dimming must match one independent dimming pass")
        require(restored.controls.matches(active.controls),
                "Re-enabling the group restores both control colors")
    }

    private struct Strength {
        let input: CGFloat
        let button: CGFloat

        func matches(_ other: Strength) -> Bool {
            abs(input - other.input) < 0.05 && abs(button - other.button) < 0.05
        }
    }

    private static func sampleAppearance(in view: NSView, state: String)
        -> (controls: Strength, opaque: Strength, singleDim: Strength, doubleDim: Strength) {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            fatalError("Could not create the Input Group sample bitmap")
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        if let directory = CommandLine.arguments.dropFirst().first,
           let png = bitmap.representation(using: .png, properties: [:]) {
            let path = URL(fileURLWithPath: directory, isDirectory: true).appendingPathComponent("\(state).png")
            do { try png.write(to: path) } catch { print("Could not save \(state) Input Group samples: \(error)") }
        }

        // Compare colors after the same compositing and display profile conversion.
        func samples(at y: CGFloat) -> Strength {
            let row = Int(CGFloat(bitmap.pixelsHigh) * y / view.bounds.height)
            func color(at x: CGFloat) -> NSColor {
                let column = Int(CGFloat(bitmap.pixelsWide) * x / view.bounds.width)
                guard let pixel = bitmap.colorAt(x: column, y: row)?.usingColorSpace(.sRGB) else {
                    fatalError("Could not read Input Group sample at \(column), \(row)")
                }
                return pixel
            }
            let input = color(at: 128)
            let button = color(at: 238)
            return Strength(input: min(input.redComponent, input.blueComponent) - input.greenComponent,
                            button: button.blueComponent - max(button.redComponent, button.greenComponent))
        }
        let controls = samples(at: 40)
        let opaque = samples(at: 85)
        let singleDim = samples(at: 120)
        let doubleDim = samples(at: 155)
        print("Input Group \(state): controls=\(controls), opaque=\(opaque), single=\(singleDim), double=\(doubleDim)")
        return (controls, opaque, singleDim, doubleDim)
    }

    private static func ringPixels(in view: NSView) -> Int {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return 0 }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        let column = Int(18 * scale)
        return (0..<bitmap.pixelsHigh).filter { y in
            guard let color = bitmap.colorAt(x: column, y: y)?.usingColorSpace(.sRGB) else { return false }
            return color.redComponent < 0.97 && color.alphaComponent > 0.9
        }.count
    }

    private static func typeLetter(in window: NSWindow) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                            context: nil, characters: "h", charactersIgnoringModifiers: "h",
                                            isARepeat: false, keyCode: 4) {
                NSApplication.shared.postEvent(event, atStart: false)
            }
        }
    }

    private static func require(_ condition: Bool, _ message: String) {
        guard condition else {
            print("FAIL: \(message)")
            exit(1)
        }
    }

    private static func click(x: CGFloat, y: CGFloat, in window: NSWindow) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ) {
                NSApplication.shared.postEvent(event, atStart: false)
            }
            try? await Task.sleep(for: .milliseconds(140))
        }
    }
}
