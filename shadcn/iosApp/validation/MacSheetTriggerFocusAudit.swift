import AppKit
import SwiftUI

private enum SheetAuditControl: String, Hashable {
    case calibration, first, second, innerNative
    case customClose, disabledClose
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
    var disabledCloseWasFocused = false

    func trace(_ label: String) {
        print("\(ProcessInfo.processInfo.systemUptime) \(label): focus=\(focusedControl?.rawValue ?? "none"), presented=\(presented), " +
              "panelMounted=\(panelMounted), openings=\(openings), dismissals=\(dismissals), " +
              "calibrationActions=\(calibrationActions)")
    }
}

@available(macOS 14, *)
private struct StockSheetTriggerFixture: View {
    @ObservedObject var state: SheetTriggerAuditState
    @FocusedValue(\.sheetAuditControl) private var focusedControl
    #if SHEET_TRIGGER_FOCUS_TRACE
    @FocusedValue(\.sheetAuditPanelCloseID) private var focusedPanelClose
    #endif
    @FocusState private var callerFocus: Bool
    let overridesTriggerFocus: Bool
    let verifiesNestedHost: Bool
    let verifiesCloseSlot: Bool
    let showsBuiltInClose: Bool

    var body: some View {
        hostContent
            .modifier(Sheet(
                isPresented: $state.presented, title: "Stock Sheet trigger audit",
                side: .trailing, onDismiss: {
                    state.dismissals += 1
                    if overridesTriggerFocus { callerFocus = true }
                }
            ) {
                VStack {
                    Text("Sheet content")
                    if verifiesCloseSlot {
                        SheetClose(accessibilityLabel: "Disabled close")
                            .disabled(true)
                            .focusedValue(\.sheetAuditControl, .disabledClose)
                        SheetClose(accessibilityLabel: "Close from content") {
                            Image(systemName: "checkmark")
                        }
                        .focusedValue(\.sheetAuditControl, .customClose)
                    }
                }
                .onAppear { state.panelMounted = true }
                .onDisappear { state.panelMounted = false }
            }.showCloseButton(showsBuiltInClose))
            .shadcnTheme(Theme(preset: .nova))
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
            if value == .disabledClose { state.disabledCloseWasFocused = true }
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
            verifiesCloseSlot: scenario == "close-slot" || scenario == "close-slot-only",
            showsBuiltInClose: scenario != "close-slot-only"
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
            case "first":
                await verifyTrigger(.first, app: app, window: window, state: state)
            case "second":
                await verifyTrigger(.second, app: app, window: window, state: state)
            case "caller-override":
                await verifyTrigger(.first, app: app, window: window, state: state, callerOverride: true)
            case "nested-host":
                await verifyNestedHost(app: app, window: window, state: state)
            case "close-slot", "close-slot-only":
                await verifyTrigger(.first, app: app, window: window, state: state, viaCloseSlot: true)
            case "programmatic":
                await verifyProgrammatic(app: app, window: window, state: state)
            default:
                fail("Specify first, second, caller-override, nested-host, close-slot, close-slot-only, or programmatic", state)
            }
            print("COMPLETE: \(scenario ?? "unknown")")
            exit(0)
        }
        app.run()
    }

    private static func verifyTrigger(
        _ control: SheetAuditControl, app: NSApplication, window: NSWindow,
        state: SheetTriggerAuditState, callerOverride: Bool = false, viaCloseSlot: Bool = false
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
        await dismiss(expected: 1, previousClose: previousClose, app: app, window: window, state: state, viaCloseSlot: viaCloseSlot)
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
            fail("Native Space did not reopen after dismissal without Tab", state)
        }
        guard observed else {
            fail("Space reopened, but focus did not identify the same \(control.rawValue) trigger", state)
        }
        await dismiss(expected: 2, previousClose: previousReopenClose, app: app, window: window, state: state, viaCloseSlot: viaCloseSlot)
        try? await Task.sleep(for: .milliseconds(250))
        guard !state.presented, state.dismissals == 2 else {
            fail("The final dismissal must remain at exactly two callbacks", state)
        }
        if viaCloseSlot {
            guard !state.disabledCloseWasFocused else { fail("Tab focused a disabled SheetClose", state) }
            print("PASS: Tab skips disabled SheetClose and Space invokes the custom slot exactly once per presentation")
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
        window: NSWindow, state: SheetTriggerAuditState, viaCloseSlot: Bool = false
    ) async {
        var monitor: Any? = nil
        if CommandLine.arguments.contains("--require-edge-close-focus") {
            let ready = await waitUntil {
                state.presented && state.panelMounted && app.keyWindow === window &&
                    state.focusedPanelClose != nil && state.focusedPanelClose != previousClose
            }
            let responder = app.keyWindow?.firstResponder.map { String(describing: type(of: $0)) } ?? "none"
            state.trace("Close readiness: observed=\(String(describing: state.focusedPanelClose)) " +
                        "previous=\(String(describing: previousClose)) owner=\(window.windowNumber) " +
                        "key=\(app.keyWindow.map { String($0.windowNumber) } ?? "none") responder=\(responder)")
            guard ready else {
                fail(app.keyWindow === window ? "No fresh focused Close in the mounted edge panel before Escape"
                                              : "The edge panel owner did not remain the key window before Escape", state)
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
                if event.keyCode == 53 {
                    state.trace("AppKit Escape receipt: phase=\(event.type.rawValue) eventWindow=\(event.windowNumber) " +
                                "owner=\(window.windowNumber) Close=\(String(describing: state.focusedPanelClose))")
                }
                return event
            }
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        if viaCloseSlot {
            guard await tab(to: .customClose, app: app, window: window, state: state),
                  state.focusedControl == .customClose, window.isKeyWindow else {
                fail("Native Tab did not focus the custom SheetClose before Space", state)
            }
            state.trace("Before native Space on custom SheetClose")
            press(49, " ", app: app, window: window)
        } else {
            press(53, "\u{001b}", app: app, window: window)
        }
        guard await waitUntil({ !state.presented && !state.panelMounted && state.dismissals >= expected }),
              state.dismissals == expected, window.isKeyWindow else {
            fail("Native dismissal did not complete once and return to the key owner window", state)
        }
        state.trace(viaCloseSlot ? "After SheetClose" : "After Escape")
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
