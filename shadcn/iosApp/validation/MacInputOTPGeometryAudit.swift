import AppKit
import SwiftUI

@MainActor
private final class OTPAuditState: ObservableObject {
    @Published var code = ""
    @Published var enabled = true
    private(set) var writes = 0

    func set(_ value: String) {
        code = value
        writes += 1
    }
}

private struct OTPAuditFixture: View {
    @ObservedObject var state: OTPAuditState
    let groupBreaks: [Int]
    let nova: Bool
    let rtl: Bool

    var body: some View {
        var palette = Palette.neutralLight
        palette.card = Color(red: 0, green: 1, blue: 0)
        palette.foreground = Color(red: 1, green: 0, blue: 0)
        palette.input = Color(red: 0, green: 0, blue: 1)
        palette.border = .clear
        palette.ring = .clear
        let theme = nova ? Theme(preset: .nova, dark: palette) : Theme(light: palette)

        return InputOTP(code: Binding(get: { state.code }, set: { state.set($0) }), groupBreaks: groupBreaks)
            .disabled(!state.enabled)
            .frame(width: 320, height: 72)
            .background(Color.white)
            .shadcnTheme(theme)
            .environment(\.colorScheme, nova ? .dark : .light)
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
    }
}

@main @MainActor
private struct MacInputOTPGeometryAudit {
    static func main() {
        let arguments = CommandLine.arguments
        let nova = arguments.contains("--nova")
        let unequal = arguments.contains("--unequal")
        let rtl = arguments.contains("--rtl")
        let breaks = nova ? [3] : unequal ? [2] : []
        let state = OTPAuditState()
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 106))
        let host = NSHostingView(rootView: OTPAuditFixture(state: state, groupBreaks: breaks, nova: nova, rtl: rtl))
        host.frame = NSRect(x: 0, y: 34, width: 320, height: 72)
        content.addSubview(host)
        let witness = NSTextField(frame: NSRect(x: 12, y: 6, width: 296, height: 22))
        content.addSubview(witness)
        let window = NSWindow(contentRect: content.bounds, styleMask: [.titled, .closable],
                              backing: .buffered, defer: false)
        window.contentView = content
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(400))
            require(window.isKeyWindow, "The OTP audit window must be key")

            let points = measure(host, nova: nova, unequal: unequal, rtl: rtl)
            let witnessPoint = witness.convert(NSPoint(x: witness.bounds.midX, y: witness.bounds.midY), to: nil)
            await click(witnessPoint, in: window)
            require(witness.currentEditor() != nil, "The native witness must receive focus")
            await pressDigit("1", code: 18, in: window)
            require((witness.currentEditor() as? NSTextView)?.string == "1",
                    "The native witness must receive one digit")

            await click(points.leading, in: window)
            require(witness.currentEditor() == nil && hasFieldEditor(in: window),
                    "The leading painted OTP region must focus its native editor")
            await pressDigit("1", code: 18, in: window)
            require(state.code == "1" && state.writes == 1, "The enabled OTP must record the typed digit once")

            await click(witnessPoint, in: window)
            require(witness.currentEditor() != nil, "The native witness must take focus away from the OTP")
            state.enabled = false
            await settle()
            await click(points.trailing, in: window)
            await pressDigit("2", code: 19, in: window)
            require(state.code == "1" && state.writes == 1, "A disabled OTP must keep its value and write count")

            state.code = ""
            state.enabled = true
            await settle()
            await click(points.trailing, in: window)
            require(witness.currentEditor() == nil && hasFieldEditor(in: window),
                    "The trailing painted OTP region must focus the re-enabled native editor")
            await pressDigit("2", code: 19, in: window)
            require(state.code == "2" && state.writes == 2, "The re-enabled OTP must record the typed digit once")

            print("PASS: InputOTP \(nova ? "Nova" : unequal ? "2+4" : "ungrouped") \(rtl ? "RTL" : "LTR") geometry and native editing")
            exit(0)
        }
        app.run()
    }

    private static func measure(
        _ host: NSView, nova: Bool, unequal: Bool, rtl: Bool
    ) -> (leading: NSPoint, trailing: NSPoint) {
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let bounds = host.bounds
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: bounds), bounds.width > 0 else {
            fail("Could not capture the native OTP window")
        }
        host.cacheDisplay(in: bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / bounds.width
        let verticalScale = CGFloat(bitmap.pixelsHigh) / bounds.height
        let midline = bitmap.pixelsHigh / 2
        func hasFill(_ color: NSColor) -> Bool {
            if nova {
                return color.blueComponent > color.redComponent + 0.10 && color.blueComponent > color.greenComponent + 0.10
            }
            return color.greenComponent > color.redComponent + 0.35 && color.greenComponent > color.blueComponent + 0.35
        }
        let spans = runs(upTo: bitmap.pixelsWide) { x in
            guard let color = bitmap.colorAt(x: x, y: midline)?.usingColorSpace(.sRGB) else { return false }
            return hasFill(color)
        }
        let widths = spans.map(\.count)
        guard spans.count == (nova ? 2 : 6), let minimum = widths.min(), let maximum = widths.max() else {
            fail("Unexpected painted spans: \(spans)")
        }
        require(maximum - minimum <= 1, "Painted widths differ by over one pixel: \(widths)")
        if nova {
            require(widths.allSatisfy { abs(CGFloat($0) - 96 * scale) <= 1 },
                    "Each Nova three-slot group must occupy 96 pt: \(widths)")
        }
        let middleX = (spans[0].lowerBound + spans[0].upperBound) / 2
        let height = runs(upTo: bitmap.pixelsHigh) { y in
            guard let color = bitmap.colorAt(x: middleX, y: y)?.usingColorSpace(.sRGB) else { return false }
            return hasFill(color)
        }.first { $0.contains(midline) }?.count ?? 0
        let expectedHeight: CGFloat = nova ? 32 : 44
        require(abs(CGFloat(height) - expectedHeight * verticalScale) <= 1.5,
                "Painted height differs from \(expectedHeight) pt: \(height) pixels")

        let gaps = zip(spans, spans.dropFirst()).map { $1.lowerBound - $0.upperBound }
        let separatorIndex = nova ? 0 : rtl ? 3 : 1
        for (index, gap) in gaps.enumerated() {
            let width: CGFloat = nova ? 16 : unequal && index == separatorIndex ? 26 : 5
            require(abs(CGFloat(gap) - width * scale) <= 1, "Unexpected gap at \(index): \(gaps)")
        }
        if nova || unequal {
            let marker = runs(upTo: bitmap.pixelsWide) { x in
                guard let color = bitmap.colorAt(x: x, y: midline)?.usingColorSpace(.sRGB) else { return false }
                return color.redComponent > color.greenComponent + 0.20 && color.redComponent > color.blueComponent + 0.20
            }
            require(marker.count == 1 && marker[0].lowerBound >= spans[separatorIndex].upperBound &&
                    marker[0].upperBound <= spans[separatorIndex + 1].lowerBound,
                    "The separator marker must be within the logical break")
        }

        print("InputOTP pixel widths=\(widths) gaps=\(gaps) height=\(height) scale=\(scale)")
        func point(_ span: Range<Int>, at fraction: CGFloat) -> NSPoint {
            let x = (CGFloat(span.lowerBound) + CGFloat(span.count) * fraction) / scale
            return host.convert(NSPoint(x: bounds.minX + x, y: bounds.midY), to: nil)
        }
        let left = point(spans[0], at: nova ? 1.0 / 6 : 0.5)
        let right = point(spans[spans.count - 1], at: nova ? 5.0 / 6 : 0.5)
        return rtl ? (right, left) : (left, right)
    }

    private static func runs(upTo count: Int, matching: (Int) -> Bool) -> [Range<Int>] {
        var result: [Range<Int>] = []
        var start: Int?
        for index in 0...count {
            if index < count && matching(index) {
                if start == nil { start = index }
            } else if let lower = start {
                result.append(lower..<index)
                start = nil
            }
        }
        return result
    }

    private static func hasFieldEditor(in window: NSWindow) -> Bool {
        (window.firstResponder as? NSTextView)?.isFieldEditor == true
    }

    private static func click(_ point: NSPoint, in window: NSWindow) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) {
                NSApp.postEvent(event, atStart: false)
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private static func pressDigit(_ digit: String, code: UInt16, in window: NSWindow) async {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: digit, charactersIgnoringModifiers: digit, isARepeat: false, keyCode: code) {
                NSApp.sendEvent(event)
            }
        }
        await settle()
    }

    private static func settle() async {
        try? await Task.sleep(for: .milliseconds(180))
    }

    private static func require(_ condition: Bool, _ message: String) {
        if !condition { fail(message) }
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL: \(message)")
        exit(1)
    }
}
