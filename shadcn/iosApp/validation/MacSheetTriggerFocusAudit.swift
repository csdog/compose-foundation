import AppKit
import SwiftUI

private enum SheetAuditControl: String, Hashable {
    case calibration, first, second, innerNative
}

private struct SheetAuditControlKey: FocusedValueKey {
    typealias Value = SheetAuditControl
}

private extension FocusedValues {
    var sheetAuditControl: SheetAuditControl? {
        get { self[SheetAuditControlKey.self] }
        set { self[SheetAuditControlKey.self] = newValue }
    }
}

@MainActor
private final class SheetTriggerAuditState: ObservableObject {
    @Published var presented = false {
        didSet {
            if presented && !oldValue { openings += 1 }
        }
    }
    @Published var innerEdgePresented = false
    @Published var innerNativePresented = false
    var innerNativeMounted = false
    var innerNativeDismissals = 0
    var focusedControl: SheetAuditControl?
    var focusedPanelClose: UUID?
    var calibrationActions = 0
    var openings = 0
    var dismissals = 0
    var panelMounted = false
    var reduceMotion: Bool?
    @Published var draft = "Pedro"
    weak var editorWitness: NSView?

    func trace(_ label: String) {
        print("\(ProcessInfo.processInfo.systemUptime) \(label): focus=\(focusedControl?.rawValue ?? "none"), presented=\(presented), " +
              "panelMounted=\(panelMounted), openings=\(openings), dismissals=\(dismissals), " +
              "calibrationActions=\(calibrationActions)")
    }
}

private struct SheetEditorWitness: NSViewRepresentable {
    let state: SheetTriggerAuditState

    func makeNSView(context: Context) -> NSView {
        let witness = NoninteractiveEditorWitness()
        state.editorWitness = witness
        return witness
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

private final class NoninteractiveEditorWitness: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@available(macOS 14, *)
private struct StockSheetTriggerFixture: View {
    @ObservedObject var state: SheetTriggerAuditState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusedValue(\.sheetAuditControl) private var focusedControl
    #if SHEET_TRIGGER_FOCUS_TRACE
    @FocusedValue(\.sheetAuditPanelCloseID) private var focusedPanelClose
    #endif
    @FocusState private var callerFocus: Bool
    let overridesTriggerFocus: Bool
    let verifiesNestedHost: Bool
    let verifiesEditedRTL: Bool

    var body: some View {
        hostContent
            .modifier(Sheet(
                isPresented: $state.presented, title: "Stock Sheet trigger audit",
                side: .trailing, onDismiss: {
                    state.dismissals += 1
                    if overridesTriggerFocus { callerFocus = true }
                }
            ) {
                Group {
                    if verifiesEditedRTL {
                        Input("الاسم", text: $state.draft)
                            .background(SheetEditorWitness(state: state))
                    } else {
                        Text("Sheet content")
                    }
                }
                .onAppear { state.panelMounted = true }
                .onDisappear { state.panelMounted = false }
            })
            .shadcnTheme(Theme(preset: .nova))
            .environment(\.layoutDirection, verifiesEditedRTL ? .rightToLeft : .leftToRight)
            .onChange(of: reduceMotion, initial: true) { _, value in state.reduceMotion = value }
    }

    @ViewBuilder
    private var hostContent: some View {
        if verifiesNestedHost {
            triggers
                .modifier(Sheet(isPresented: $state.innerNativePresented, title: "Independent native Sheet", onDismiss: {
                    state.innerNativeDismissals += 1
                }) {
                    Text("Native Sheet content")
                        .onAppear { state.innerNativeMounted = true }
                        .onDisappear { state.innerNativeMounted = false }
                })
                .modifier(Sheet(isPresented: $state.innerEdgePresented, title: "Unopened inner edge", side: .leading) {
                    Text("Inner edge Sheet content")
                })
        } else {
            triggers
        }
    }

    private var triggers: some View {
        HStack(spacing: 20) {
            calibrationButton
            SheetTrigger("First trigger", isPresented: $state.presented)
                .focusedValue(\.sheetAuditControl, .first)
            SheetTrigger("Second trigger", isPresented: $state.presented)
                .focusedValue(\.sheetAuditControl, .second)
            if verifiesNestedHost {
                SheetTrigger("Inner native trigger", isPresented: $state.innerNativePresented)
                    .focusedValue(\.sheetAuditControl, .innerNative)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: focusedControl, initial: true) { _, value in
            state.focusedControl = value
            state.trace("Focused value changed")
        }
        #if SHEET_TRIGGER_FOCUS_TRACE
        .onChange(of: focusedPanelClose, initial: true) { _, identifier in
            state.focusedPanelClose = identifier
            state.trace("Passive panel Close focus changed: \(String(describing: identifier))")
        }
        #endif
    }

    @ViewBuilder
    private var calibrationButton: some View {
        let control = Button("Keyboard control") { state.calibrationActions += 1 }
            .focusedValue(\.sheetAuditControl, .calibration)
        if overridesTriggerFocus {
            control.focused($callerFocus)
        } else {
            control
        }
    }
}

@available(macOS 14, *)
@main @MainActor
enum MacSheetTriggerFocusAudit {
    static func main() {
        let scenario = CommandLine.arguments.dropFirst().first
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let state = SheetTriggerAuditState()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 340),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "SwiftUI SheetTrigger focus audit"
        window.contentView = NSHostingView(rootView: StockSheetTriggerFixture(
            state: state, overridesTriggerFocus: scenario == "caller-override", verifiesNestedHost: scenario == "nested-host",
            verifiesEditedRTL: scenario?.hasPrefix("rtl-edited-") == true
        ))
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            guard await waitUntil({ window.isKeyWindow }) else { inconclusive("Audit window did not become key") }
            let keyboardNavigation = app.isFullKeyboardAccessEnabled
            print("AppKit isFullKeyboardAccessEnabled (Keyboard navigation): \(keyboardNavigation)")
            guard keyboardNavigation else {
                inconclusive("AppKit did not observe Keyboard navigation enabled before native Tab calibration")
            }

            guard await tab(to: .calibration, app: app, window: window, state: state) else {
                inconclusive("Native Tab did not produce an observable focus on the stock Button")
            }
            press(49, " ", app: app, window: window)
            guard await waitUntil({ state.calibrationActions == 1 }), !state.presented else {
                inconclusive("Native Space did not activate the calibrated stock Button exactly once")
            }
            state.trace("Calibration: native Tab and Space activated the independent Button")

            switch scenario {
            case "rtl-edited-normal", "rtl-edited-reduced":
                let expected = scenario == "rtl-edited-reduced"
                guard NSWorkspace.shared.accessibilityDisplayShouldReduceMotion == expected,
                      await waitUntil({ state.reduceMotion == expected }) else {
                    inconclusive("AppKit and SwiftUI did not observe the requested Reduce Motion setting")
                }
                print("RTL edited backdrop Reduce Motion=\(expected)")
                await verifyEditedRTLBackdrop(app: app, window: window, state: state)
            case "reduced-return":
                let systemReduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                let swiftUIReduced = await waitUntil { state.reduceMotion == true }
                print("Reduce Motion system=\(systemReduced), SwiftUI=\(String(describing: state.reduceMotion))")
                guard systemReduced, swiftUIReduced else {
                    inconclusive("Both AppKit and SwiftUI must observe Reduce Motion enabled")
                }
                await verifyTrigger(.first, app: app, window: window, state: state, usesReturnFirst: true)
            case "first":
                await verifyTrigger(.first, app: app, window: window, state: state)
            case "second":
                await verifyTrigger(.second, app: app, window: window, state: state)
            case "caller-override":
                await verifyTrigger(.first, app: app, window: window, state: state, callerOverride: true)
            case "nested-host":
                await verifyNestedHost(app: app, window: window, state: state)
            case "programmatic":
                await verifyProgrammatic(app: app, window: window, state: state)
            default:
                fail("Specify first, second, caller-override, nested-host, or programmatic", state)
            }
            print("COMPLETE: \(scenario ?? "unknown")")
            exit(0)
        }
        app.run()
    }

    private static func verifyEditedRTLBackdrop(app: NSApplication, window: NSWindow, state: SheetTriggerAuditState) async {
        guard await tab(to: .first, app: app, window: window, state: state) else {
            fail("Native Tab did not reach the first RTL SheetTrigger", state)
        }
        press(49, " ", app: app, window: window)
        guard await waitUntil({ state.presented && state.panelMounted && state.editorWitness?.window === window }),
              let witness = state.editorWitness, !witness.bounds.isEmpty else {
            fail("Native Space did not open the editable RTL Sheet", state)
        }
        let fieldPoint = witness.convert(NSPoint(x: witness.bounds.midX, y: witness.bounds.midY), to: nil)
        click(fieldPoint, app: app, window: window)
        guard await waitUntil({ (window.firstResponder as? NSTextView)?.isFieldEditor == true }),
              let editor = window.firstResponder as? NSTextView else {
            fail("The RTL input did not receive a native field editor", state)
        }
        editor.setSelectedRange(NSRange(location: state.draft.utf16.count, length: 0))
        press(0, "a", app: app, window: window)
        guard await waitUntil({ state.draft == "Pedroa" }) else { fail("The RTL field did not accept text", state) }

        let backdrop = NSPoint(x: window.contentLayoutRect.maxX - 12, y: 20)
        var phases: [NSEvent.EventType] = []
        let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
            if event.windowNumber == window.windowNumber, event.locationInWindow == backdrop {
                phases.append(event.type)
            }
            return event
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        click(backdrop, app: app, window: window)
        guard await waitUntil({ !state.presented && !state.panelMounted && state.dismissals == 1 }),
              phases == [.leftMouseDown, .leftMouseUp], window.isKeyWindow else {
            fail("The RTL backdrop did not deliver both pointer phases and dismiss once", state)
        }
        guard await waitUntil({ state.focusedControl == .first }) else {
            fail("Edited RTL Sheet did not restore the original stock trigger", state)
        }
        let previousClose = state.focusedPanelClose
        press(49, " ", app: app, window: window)
        guard await waitUntil({ state.presented && state.panelMounted }), state.openings == 2 else {
            fail("Space did not reopen the RTL Sheet from the restored trigger", state)
        }
        await dismiss(expected: 2, previousClose: previousClose, app: app, window: window, state: state)
        guard await waitUntil({ state.focusedControl == .first }), state.dismissals == 2 else {
            fail("Escape did not restore the same RTL trigger after reopening", state)
        }
        print("PASS: The stock RTL SheetTrigger regained keyboard focus after editing and backdrop dismissal.")
    }

    private static func verifyTrigger(
        _ control: SheetAuditControl, app: NSApplication, window: NSWindow,
        state: SheetTriggerAuditState, callerOverride: Bool = false, usesReturnFirst: Bool = false
    ) async {
        guard await tab(to: control, app: app, window: window, state: state) else {
            fail("Calibrated Tab did not reach the \(control.rawValue) stock SheetTrigger", state)
        }
        state.trace("Before first native Space on \(control.rawValue)")
        let previousClose = state.focusedPanelClose
        press(49, " ", app: app, window: window)
        guard await waitUntil({ state.presented && state.panelMounted }),
              state.openings == 1, state.dismissals == 0, state.calibrationActions == 1 else {
            fail("Native Space did not open the Sheet from the \(control.rawValue) stock trigger", state)
        }
        await dismiss(expected: 1, previousClose: previousClose, app: app, window: window, state: state,
                      usesReturn: usesReturnFirst)
        if callerOverride {
            await verifyReturnToCalibration(state, window: window, app: app, label: "Caller onDismiss override")
            return
        }

        let observed = await waitUntil({ state.focusedControl == control })
        state.trace("Before native Space without Tab (same trigger observed=\(observed))")
        let previousReopenClose = state.focusedPanelClose
        press(49, " ", app: app, window: window)
        guard await waitUntil({ state.presented && state.panelMounted }),
              state.openings == 2, state.dismissals == 1, state.calibrationActions == 1 else {
            fail("Native Space did not reopen after keyboard dismissal without Tab", state)
        }
        guard observed else {
            fail("Space reopened, but focus did not identify the same \(control.rawValue) trigger", state)
        }
        await dismiss(expected: 2, previousClose: previousReopenClose, app: app, window: window, state: state)
        try? await Task.sleep(for: .milliseconds(250))
        guard !state.presented, state.dismissals == 2 else {
            fail("The final dismissal must remain at exactly two callbacks", state)
        }
        print("PASS: \(control.rawValue) stock SheetTrigger regained focus and reopened by native Space without Tab")
    }

    private static func verifyNestedHost(app: NSApplication, window: NSWindow, state: SheetTriggerAuditState) async {
        guard await tab(to: .innerNative, app: app, window: window, state: state) else {
            fail("Calibrated Tab did not reach the independent native trigger", state)
        }
        press(49, " ", app: app, window: window)
        guard await waitUntil({ state.innerNativePresented && state.innerNativeMounted }),
              !state.presented, !state.innerEdgePresented else {
            fail("The inner trigger did not open only its own native Sheet", state)
        }
        press(53, "\u{001b}", app: app, window: app.keyWindow ?? window)
        guard await waitUntil({
            !state.innerNativePresented && !state.innerNativeMounted && state.innerNativeDismissals == 1 && window.isKeyWindow
        }), !state.presented, !state.innerEdgePresented, state.dismissals == 0 else {
            fail("Closing the independent native Sheet did not leave the outer and inner edge Sheets closed", state)
        }
        print("Independent inner native Sheet left both enclosing edge presentations untouched")
        await verifyTrigger(.first, app: app, window: window, state: state)
        guard !state.innerEdgePresented, !state.innerNativePresented, state.innerNativeDismissals == 1 else {
            fail("Keyboard reopening the outer Sheet unexpectedly touched an inner Sheet", state)
        }
        print("PASS: a stock trigger beneath the nested native and edge hosts restored the outer Sheet focus")
    }

    private static func verifyProgrammatic(app: NSApplication, window: NSWindow, state: SheetTriggerAuditState) async {
        guard state.focusedControl == .calibration else {
            inconclusive("The independent Button lost its calibrated focus before programmatic presentation")
        }
        state.presented = true
        guard await waitUntil({ state.presented && state.panelMounted }), state.openings == 1 else {
            fail("Programmatic binding did not present the Sheet", state)
        }
        await dismiss(expected: 1, app: app, window: window, state: state)

        await verifyReturnToCalibration(state, window: window, app: app, label: "Programmatic opening")
    }

    private static func verifyReturnToCalibration(
        _ state: SheetTriggerAuditState, window: NSWindow, app: NSApplication, label: String
    ) async {
        let observed = await waitUntil({ state.focusedControl == .calibration })
        state.trace("\(label) after dismissal (independent control observed=\(observed))")
        press(49, " ", app: app, window: window)
        guard await waitUntil({ state.calibrationActions >= 2 || state.presented }),
              state.calibrationActions == 2, !state.presented, state.openings == 1, state.dismissals == 1 else {
            fail("\(label) did not return native Space to the independent Button", state)
        }
        guard observed else { fail("\(label) handled Space without observable focus identity", state) }
        try? await Task.sleep(for: .milliseconds(250))
        guard !state.presented, state.dismissals == 1, state.calibrationActions == 2 else {
            fail("\(label) dismissal or independent control activation repeated", state)
        }
        print("PASS: \(label) returned native Space to the independently focused Button")
    }

    private static func dismiss(
        expected: Int, previousClose: UUID? = nil, app: NSApplication,
        window: NSWindow, state: SheetTriggerAuditState, usesReturn: Bool = false
    ) async {
        let keyCode: UInt16 = usesReturn ? 36 : 53
        let keyName = usesReturn ? "Return" : "Escape"
        let requiresFocus = CommandLine.arguments.contains("--require-edge-close-focus")
        var phases: [NSEvent.EventType] = []
        var monitor: Any? = nil
        if requiresFocus {
            let ready = await waitUntil {
                state.presented && state.panelMounted && app.keyWindow === window &&
                    state.focusedPanelClose != nil && state.focusedPanelClose != previousClose
            }
            let responder = app.keyWindow?.firstResponder.map { String(describing: type(of: $0)) } ?? "none"
            state.trace("Close readiness: observed=\(String(describing: state.focusedPanelClose)) " +
                        "previous=\(String(describing: previousClose)) owner=\(window.windowNumber) " +
                        "key=\(app.keyWindow.map { String($0.windowNumber) } ?? "none") responder=\(responder)")
            guard ready else {
                fail(app.keyWindow === window ? "No fresh focused Close in the mounted edge panel before \(keyName)"
                                              : "The edge panel owner did not remain the key window before \(keyName)", state)
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
                if event.keyCode == keyCode, event.windowNumber == window.windowNumber {
                    phases.append(event.type)
                    state.trace("AppKit \(keyName) receipt: phase=\(event.type.rawValue) eventWindow=\(event.windowNumber) " +
                                "owner=\(window.windowNumber) Close=\(String(describing: state.focusedPanelClose))")
                }
                return event
            }
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        press(keyCode, usesReturn ? "\r" : "\u{001b}", app: app, window: window)
        if requiresFocus {
            guard await waitUntil({ phases == [.keyDown, .keyUp] }) else {
                fail("The owner window did not receive both \(keyName) phases exactly once", state)
            }
        }
        guard await waitUntil({ !state.presented && !state.panelMounted && state.dismissals >= expected }),
              state.dismissals == expected, window.isKeyWindow else {
            fail("Native \(keyName) did not dismiss exactly once and return to the key owner window", state)
        }
        state.trace("After \(keyName)")
    }

    private static func tab(
        to control: SheetAuditControl, app: NSApplication, window: NSWindow, state: SheetTriggerAuditState
    ) async -> Bool {
        for _ in 0..<8 {
            press(48, "\t", app: app, window: window)
            if await waitUntil(attempts: 10, { state.focusedControl == control }) { return true }
        }
        return false
    }

    private static func press(_ keyCode: UInt16, _ characters: String, app: NSApplication, window: NSWindow) {
        for phase in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: phase, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
            ) else { inconclusive("Could not construct an AppKit keyboard event") }
            app.postEvent(event, atStart: false)
        }
    }

    private static func click(_ point: NSPoint, app: NSApplication, window: NSWindow) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0
            ) else { inconclusive("Could not construct an AppKit mouse event") }
            app.postEvent(event, atStart: false)
        }
    }

    private static func waitUntil(attempts: Int = 100, _ predicate: () -> Bool) async -> Bool {
        for _ in 0..<attempts {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return predicate()
    }

    private static func inconclusive(_ message: String) -> Never {
        print("INCONCLUSIVE: \(message)")
        exit(2)
    }

    private static func fail(_ message: String, _ state: SheetTriggerAuditState) -> Never {
        state.trace("Final state")
        print("FAIL: \(message)")
        exit(1)
    }
}
