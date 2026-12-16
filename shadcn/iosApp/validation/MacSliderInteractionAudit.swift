import AppKit
import SwiftUI

@MainActor
private final class SliderResult: ObservableObject {
    @Published var value = 20.0
    @Published var isEnabled = true
    @Published var bounds = 0.0...100.0
    @Published var step = 2.0
}

@available(macOS 14, *)
private struct SliderProbe: View {
    @ObservedObject var result: SliderResult
    let rtl: Bool

    var body: some View {
        Shadcn.Slider("Value", value: $result.value, in: result.bounds, step: result.step)
            .disabled(!result.isEnabled)
            .shadcnTheme(Theme(preset: .nova))
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
            .frame(width: 320)
            .frame(width: 360, height: 120)
    }
}

@available(macOS 14, *)
@main @MainActor
enum MacSliderInteractionAudit {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let rtl = CommandLine.arguments.contains("--rtl")
        let result = SliderResult()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 120),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.contentView = NSHostingView(rootView: SliderProbe(result: result, rtl: rtl))
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(400))
            guard window.isKeyWindow else { fail("Window did not receive keyboard focus") }

            @MainActor func expect(_ value: Double, after action: String) {
                guard result.value == value else {
                    fail("\(action): expected \(value), got \(result.value)")
                }
            }

            await mouse(.leftMouseDown, at: 180, window: window)
            await mouse(.leftMouseUp, at: 180, window: window)
            expect(50, after: "Track click")
            await press(124, "\u{F703}", window: window)
            expect(rtl ? 48 : 52, after: "Right Arrow")
            await press(123, "\u{F702}", window: window)
            expect(50, after: "Left Arrow")
            await press(126, "\u{F700}", window: window)
            expect(52, after: "Up Arrow")
            await press(125, "\u{F701}", window: window)
            expect(50, after: "Down Arrow")
            await press(115, "\u{F729}", window: window)
            expect(0, after: "Home")
            await press(119, "\u{F72B}", window: window)
            expect(100, after: "End")

            await mouse(.leftMouseDown, at: 180, window: window)
            await mouse(.leftMouseDragged, at: 334, window: window)
            expect(rtl ? 0 : 100, after: "Drag while pressed")
            await mouse(.leftMouseUp, at: 334, window: window)

            result.bounds = 0...10
            result.step = 3
            result.value = 7
            try? await Task.sleep(for: .milliseconds(150))
            await press(126, "\u{F700}", window: window)
            expect(9, after: "Up Arrow from a caller-supplied off-grid value")
            await press(119, "\u{F72B}", window: window)
            expect(10, after: "End with a non-divisible range")
            await press(125, "\u{F701}", window: window)
            expect(6, after: "Down Arrow from the non-divisible endpoint")

            result.isEnabled = false
            try? await Task.sleep(for: .milliseconds(150))
            let disabledValue = result.value
            await mouse(.leftMouseDown, at: 180, window: window)
            await mouse(.leftMouseUp, at: 180, window: window)
            await press(124, "\u{F703}", window: window)
            expect(disabledValue, after: "Disabled click and key press")
            await verifyUnfilledTrack(in: window, rtl: rtl)
            print("PASS: Nova Slider mouse and keyboard \(rtl ? "RTL" : "LTR")")
            exit(0)
        }
        app.run()
    }

    private static func verifyUnfilledTrack(in window: NSWindow, rtl: Bool) async {
        var palette = Palette.neutralLight
        palette.secondary = Color(.sRGB, red: 1, green: 0, blue: 0)
        palette.muted = Color(.sRGB, red: 0, green: 1, blue: 0)
        let host = NSHostingView(rootView:
            Shadcn.Slider("Value", value: .constant(50.0), in: 0...100)
                .shadcnTheme(Theme(preset: .nova, light: palette))
                .environment(\.colorScheme, .light)
                .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
                .frame(width: 320)
                .frame(width: 360, height: 120)
                .background(Color.white)
        )
        window.contentView = host
        try? await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds), image.pixelsHigh >= 8 else {
            fail("The Nova Slider did not render for the custom palette check")
        }
        host.cacheDisplay(in: host.bounds, to: image)
        let x = image.pixelsWide * (rtl ? 5 : 11) / 16
        let center = image.pixelsHigh / 2
        let hasMuted = ((center - 3)...(center + 3)).contains { y in
            guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
            return color.greenComponent > 0.65 && color.redComponent < 0.2 && color.blueComponent < 0.2
        }
        guard hasMuted else { fail("The unfilled Nova track must render the overridden muted color") }
        print("PASS: Nova Slider uses the muted token for its unfilled track")
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL: \(message)")
        exit(1)
    }

    private static func mouse(_ type: NSEvent.EventType, at x: CGFloat, window: NSWindow) async {
        if let event = NSEvent.mouseEvent(
            with: type, location: NSPoint(x: x, y: 60), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
        ) {
            NSApplication.shared.postEvent(event, atStart: false)
        }
        try? await Task.sleep(for: .milliseconds(140))
    }

    private static func press(_ code: UInt16, _ characters: String, window: NSWindow) async {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: code
            ) {
                NSApplication.shared.postEvent(event, atStart: false)
            }
        }
        try? await Task.sleep(for: .milliseconds(140))
    }
}
