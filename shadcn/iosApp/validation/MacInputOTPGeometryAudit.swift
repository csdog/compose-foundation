import AppKit
import SwiftUI

@MainActor
private final class KeyDelivery {
    var count = 0
    var matchedEditor = true
}

private struct EditorIdentity: Equatable {
    let editor: ObjectIdentifier
    let owner: ObjectIdentifier
}

@MainActor
private final class OTPAuditState: ObservableObject {
    let name: String
    @Published private(set) var code = ""
    @Published var enabled = true
    private(set) var writes = 0
    private(set) var effectiveValues: [String] = []

    init(_ name: String) { self.name = name }

    func set(_ value: String) {
        let previous = code
        print("WRITE \(name) #\(writes + 1) \(String(reflecting: previous)) -> \(String(reflecting: value))")
        code = value
        writes += 1
        if previous != value {
            effectiveValues.append(value)
            print("CHANGE \(name) #\(effectiveValues.count) \(String(reflecting: previous)) -> \(String(reflecting: value))")
        }
    }
}

private struct StockTextFixture: View {
    @ObservedObject var state: OTPAuditState

    var body: some View {
        TextField("", text: Binding(get: { state.code }, set: { state.set($0) }), onEditingChanged: { editing in
            print("STOCK EDITING \(editing)")
        })
        .foregroundColor(.clear)
        .accentColor(.clear)
        .textFieldStyle(PlainTextFieldStyle())
        .accessibilityLabel(Text("Stock editor"))
        .frame(width: 296, height: 22)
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
        let state = OTPAuditState("OTP")
        let stock = OTPAuditState("SwiftUI stock")
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let menu = NSMenu()
        let appMenu = NSMenuItem()
        appMenu.submenu = NSMenu(title: "InputOTP Audit")
        menu.addItem(appMenu)
        let edit = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.submenu = editMenu
        menu.addItem(edit)
        app.mainMenu = menu
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 140))
        let host = NSHostingView(rootView: OTPAuditFixture(state: state, groupBreaks: breaks, nova: nova, rtl: rtl))
        host.frame = NSRect(x: 0, y: 68, width: 320, height: 72)
        content.addSubview(host)
        let witness = NSTextField(frame: NSRect(x: 12, y: 6, width: 296, height: 22))
        content.addSubview(witness)
        let swiftUIWitness = NSHostingView(rootView: StockTextFixture(state: stock)
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight))
        swiftUIWitness.frame = NSRect(x: 12, y: 40, width: 296, height: 22)
        content.addSubview(swiftUIWitness)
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
            require(app.isActive && window.isKeyWindow, "The OTP audit window must be active and key", inconclusive: true)

            let points = measure(host, nova: nova, unequal: unequal, rtl: rtl)
            let witnessPoint = witness.convert(NSPoint(x: witness.bounds.midX, y: witness.bounds.midY), to: nil)
            await click(witnessPoint, in: window)
            traceEditor("AppKit stock focus", in: window)
            require(witness.currentEditor() != nil, "The native witness must receive focus", inconclusive: true)
            await press("1", code: 18, in: window)
            require((witness.currentEditor() as? NSTextView)?.string == "1",
                    "The native witness must receive one digit", inconclusive: true)

            let stockPoint = swiftUIWitness.convert(
                NSPoint(x: swiftUIWitness.bounds.midX, y: swiftUIWitness.bounds.midY), to: nil
            )
            await click(stockPoint, in: window)
            traceEditor("SwiftUI stock focus", in: window)
            guard witness.currentEditor() == nil, let stockEditor = editorIdentity(in: window),
                  fieldEditor(in: window)?.string == "", stock.code.isEmpty, stock.effectiveValues.isEmpty else {
                fail("The empty stock SwiftUI TextField must take AppKit focus", inconclusive: true)
            }
            await press("1", code: 18, in: window, expectedEditor: stockEditor)
            traceEditor("SwiftUI stock digit", in: window)
            require(editorIdentity(in: window) == stockEditor && fieldEditor(in: window)?.string == "1"
                    && stock.code == "1" && stock.effectiveValues == ["1"],
                    "The same native stock field must receive one digit and one effective value change", inconclusive: true)
            await selectCode(in: window, inconclusive: true)
            require(editorIdentity(in: window) == stockEditor && stock.effectiveValues == ["1"],
                    "Selecting the stock digit must retain its editor and value", inconclusive: true)
            await press("2", code: 19, in: window, expectedEditor: stockEditor)
            traceEditor("SwiftUI stock replacement", in: window)
            require(editorIdentity(in: window) == stockEditor && fieldEditor(in: window)?.string == "2"
                    && stock.code == "2" && stock.effectiveValues == ["1", "2"],
                    "The same native stock field must replace the selected digit in one effective value change", inconclusive: true)
            print("PASS: same-window AppKit and SwiftUI stock text input")

            await click(points.leading, in: window)
            traceEditor("OTP leading focus", in: window)
            require(witness.currentEditor() == nil && fieldEditor(in: window)?.string == "",
                    "The leading painted OTP region must focus its native editor")
            await press("1", code: 18, in: window)
            traceEditor("OTP leading digit", in: window)
            require(stock.code == "2" && stock.effectiveValues == ["1", "2"], "The digit must leave the stock editor unchanged")
            require(state.code == "1" && state.writes == 1, "The enabled OTP must record the typed digit once")

            await click(witnessPoint, in: window)
            require(witness.currentEditor() != nil, "The native witness must take focus away from the OTP")
            state.enabled = false
            await settle()
            await click(points.trailing, in: window)
            traceEditor("OTP disabled tap", in: window)
            await press("2", code: 19, in: window)
            require(state.code == "1" && state.writes == 1, "A disabled OTP must keep its value and write count")

            state.enabled = true
            await settle()
            await click(points.trailing, in: window)
            traceEditor("OTP trailing focus", in: window)
            require(witness.currentEditor() == nil && fieldEditor(in: window)?.string == "1",
                    "The trailing painted OTP region must focus the re-enabled native editor")
            await selectCode(in: window)
            require(state.code == "1" && state.writes == 1, "Selecting the code must not write the binding")
            await press("2", code: 19, in: window)
            traceEditor("OTP trailing replacement", in: window)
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

    private static func fieldEditor(in window: NSWindow) -> NSTextView? {
        guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor else { return nil }
        return editor
    }

    private static func editorIdentity(in window: NSWindow) -> EditorIdentity? {
        guard let editor = fieldEditor(in: window), let owner = editor.delegate else { return nil }
        return EditorIdentity(editor: ObjectIdentifier(editor), owner: ObjectIdentifier(owner as AnyObject))
    }

    private static func traceEditor(_ step: String, in window: NSWindow) {
        guard let editor = fieldEditor(in: window) else {
            let responder = window.firstResponder.map { String(describing: type(of: $0)) } ?? "none"
            print("EDITOR \(step) no field editor responder=\(responder)")
            return
        }
        let delegate = editor.delegate.map { "\(type(of: $0)) \(ObjectIdentifier($0 as AnyObject))" } ?? "none"
        print("EDITOR \(step) editor=\(ObjectIdentifier(editor)) delegate=\(delegate) "
              + "text=\(String(reflecting: editor.string)) selected=\(editor.selectedRange())")
    }

    private static func selectCode(in window: NSWindow, inconclusive: Bool = false) async {
        await press("a", code: 0, modifiers: .command, in: window)
        traceEditor("Command-A selection", in: window)
        guard let editor = fieldEditor(in: window), !editor.string.isEmpty else {
            fail("Command-A lost the active editor or its text", inconclusive: inconclusive)
        }
        require(editor.selectedRange() == NSRange(location: 0, length: editor.string.utf16.count),
                "Command-A must select the entire existing code", inconclusive: inconclusive)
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

    private static func press(
        _ characters: String, code: UInt16, modifiers: NSEvent.ModifierFlags = [], in window: NSWindow,
        expectedEditor: EditorIdentity? = nil
    ) async {
        require(NSApp.isActive && window.isKeyWindow, "The input window lost native focus", inconclusive: true)
        let timestamp = ProcessInfo.processInfo.systemUptime
        let delivery = KeyDelivery()
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.window === window, event.keyCode == code,
               event.modifierFlags.contains(.command) == modifiers.contains(.command),
               event.characters == characters, abs(event.timestamp - timestamp) < 0.000_001 {
                delivery.count += 1
                if let expectedEditor {
                    delivery.matchedEditor = delivery.matchedEditor && editorIdentity(in: window) == expectedEditor
                }
                print("KEY delivered code=\(code) command=\(modifiers.contains(.command)) characters=\(String(reflecting: characters))")
            }
            return event
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers,
                timestamp: timestamp, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else {
                fail("AppKit could not construct the native key", inconclusive: true)
            }
            NSApp.postEvent(event, atStart: false)
        }
        await settle()
        require(delivery.count > 0, "The audit window did not receive the queued native key", inconclusive: true)
        if expectedEditor != nil {
            require(delivery.count == 1 && delivery.matchedEditor,
                    "The same native stock field must receive exactly one queued key-down", inconclusive: true)
        }
    }

    private static func settle() async {
        try? await Task.sleep(for: .milliseconds(180))
    }

    private static func require(_ condition: Bool, _ message: String, inconclusive: Bool = false) {
        if !condition { fail(message, inconclusive: inconclusive) }
    }

    private static func fail(_ message: String, inconclusive: Bool = false) -> Never {
        print("\(inconclusive ? "INCONCLUSIVE" : "FAIL"): \(message)")
        exit(inconclusive ? 2 : 1)
    }
}
