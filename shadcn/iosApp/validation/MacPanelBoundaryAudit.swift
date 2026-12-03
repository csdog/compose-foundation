import AppKit
import SwiftUI

@MainActor
private final class AuditState: ObservableObject {
    @Published var sidebarOpen = false
    @Published var outer: CGFloat = 0.5
    @Published var inner: CGFloat = 0.3
    @Published var disabled = false

    var focusedField: Field?
    var leftTaps = 0
    var rightTaps = 0
    var passthroughTaps = 0
    @Published var backgroundFirst = ""
    @Published var backgroundSecond = ""
    @Published var railFirst = ""
    @Published var railSecond = ""

    var focusTrace: [String] = []

    enum Field: String {
        case backgroundFirst, backgroundSecond, railFirst, railSecond
    }
}

private struct SidebarBoundaryFixture: View {
    @ObservedObject var state: AuditState
    @FocusState private var focus: AuditState.Field?
    let rtl: Bool

    var body: some View {
        Sidebar(isOpen: $state.sidebarOpen, side: .end, width: 160, compactWidth: 400) {
            VStack {
                TextField("Rail first", text: $state.railFirst).focused($focus, equals: .railFirst)
                TextField("Rail second", text: $state.railSecond).focused($focus, equals: .railSecond)
            }
        } content: {
            VStack(spacing: 12) {
                TextField("Background first", text: $state.backgroundFirst)
                    .frame(height: 22)
                    .focused($focus, equals: .backgroundFirst)
                TextField("Background second", text: $state.backgroundSecond).focused($focus, equals: .backgroundSecond)
                SidebarTrigger(isOpen: $state.sidebarOpen) { Text("Toggle sidebar") }
            }
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
        .onChange(of: focus) { _, value in
            state.focusedField = value
            state.focusTrace.append(value?.rawValue ?? "none")
        }
    }
}

private struct ResizableBoundaryFixture: View {
    @ObservedObject var state: AuditState
    let rtl: Bool

    var body: some View {
        ZStack {
            if state.disabled {
                Button("Behind the divider") { state.passthroughTaps += 1 }
                    .frame(width: 150, height: 32)
                ResizablePanelGroup(fraction: $state.outer) {
                    Color.clear.allowsHitTesting(false)
                } second: {
                    Color.clear.allowsHitTesting(false)
                }
                .disabled(true)
            } else {
                ResizablePanelGroup(fraction: $state.outer) {
                    ZStack(alignment: .topTrailing) {
                        ResizablePanelGroup(.vertical, fraction: $state.inner) {
                            Color.clear
                        } second: {
                            Color.clear
                        }
                        adjacentButton("A") { state.leftTaps += 1 }
                    }
                } second: {
                    ZStack(alignment: .bottomLeading) {
                        Color.clear
                        adjacentButton("B") { state.rightTaps += 1 }
                    }
                }
            }
        }
        .shadcnTheme(Theme(preset: .nova))
        .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
    }

    private func adjacentButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .frame(width: 14, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 5)
        .padding(.vertical, 18)
    }
}

@main @MainActor
enum MacPanelBoundaryAudit {
    static func main() {
        let app = NSApplication.shared
        let state = AuditState()
        let sidebar = CommandLine.arguments.contains("--sidebar")
        let rtl = CommandLine.arguments.contains("--rtl")
        let size = CGSize(width: sidebar ? 320 : 360, height: 220)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        if sidebar {
            window.contentView = NSHostingView(rootView: SidebarBoundaryFixture(state: state, rtl: rtl))
        } else {
            window.contentView = NSHostingView(rootView: ResizableBoundaryFixture(state: state, rtl: rtl))
        }
        app.setActivationPolicy(.regular)
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            await settle(450)
            check(window.isKeyWindow, "AppKit window is not key")
            if sidebar {
                await verifySidebar(state, window: window)
            } else {
                await verifyResizable(state, window: window, size: size, rtl: rtl)
            }
            print("PASS: \(sidebar ? "Sidebar" : "Resizable") boundary, RTL=\(rtl)")
            exit(0)
        }
        app.run()
    }

    private static func verifySidebar(_ state: AuditState, window: NSWindow) async {
        let content = window.contentLayoutRect
        await click(CGPoint(x: content.midX, y: content.maxY - 43), window: window)
        check(state.focusedField == .backgroundFirst,
              "Calibration requires the first background field, got \(state.focusTrace)")
        await key(48, "\t", window: window)
        await key(7, "x", window: window)
        check(state.focusedField == .backgroundSecond && state.backgroundSecond == "x",
              "Calibration failed: native Tab and text must reach the second background field, got \(state.focusTrace)")
        print("CALIBRATED: native Tab and text reached the second background field")

        await key(11, "b", modifiers: .command, window: window)
        await settle(200)
        check(state.sidebarOpen, "Command+B did not open compact Sidebar")
        state.focusTrace.removeAll()
        let responder = window.firstResponder
        print("OPEN: focused=\(String(describing: state.focusedField)), responder=\(String(describing: responder.map { type(of: $0) }))")
        await key(46, "m", window: window)
        var visitedRail = state.focusedField == .railFirst || state.focusedField == .railSecond
        for modifiers: NSEvent.ModifierFlags in [[], .shift] {
            let tab = modifiers.contains(.shift) ? "\u{19}" : "\t"
            for _ in 0..<4 {
                await key(48, tab, modifiers: modifiers, window: window)
                visitedRail = visitedRail || state.focusedField == .railFirst || state.focusedField == .railSecond
                await key(6, "z", window: window)
            }
        }
        print("FOCUS: \(state.focusTrace)")
        print("EDIT: background=\(state.backgroundFirst.debugDescription),\(state.backgroundSecond.debugDescription) " +
              "rail=\(state.railFirst.debugDescription),\(state.railSecond.debugDescription)")
        check(state.backgroundFirst.isEmpty && state.backgroundSecond == "x",
              "Keyboard edits reached the background while compact Sidebar was open")
        check(!state.focusTrace.contains("backgroundFirst") && !state.focusTrace.contains("backgroundSecond"),
              "Tab or Shift+Tab moved focus into the background while compact Sidebar was open")
        check(visitedRail && (state.railFirst + state.railSecond).contains("z"),
              "Neither rail focus nor real rail editing was observed")
    }

    private static func verifyResizable(_ state: AuditState, window: NSWindow, size: CGSize, rtl: Bool) async {
        let center = size.width / 2
        let direction: CGFloat = rtl ? -1 : 1
        let insideFirst = center - 12 * direction
        let insideSecond = center + 12 * direction
        await click(CGPoint(x: insideFirst, y: size.height - 28), window: window)
        await click(CGPoint(x: insideSecond, y: 28), window: window)
        check(state.leftTaps == 1 && state.rightTaps == 1,
              "Adjacent controls must both receive the click, taps=\(state.leftTaps),\(state.rightTaps)")
        check(abs(state.outer - 0.5) < 0.015, "Adjacent clicks altered the outer split")

        let innerOrigin = CGPoint(x: insideFirst, y: size.height - ((size.height - 1) * 0.3 + 0.5))
        await drag(from: innerOrigin, to: CGPoint(x: insideFirst, y: innerOrigin.y - 22), window: window)
        check(abs(state.inner - 0.4) < 0.015 && abs(state.outer - 0.5) < 0.015,
              "Nested divider drag must change only the inner split, inner=\(state.inner), outer=\(state.outer)")

        let grip = CGPoint(x: insideFirst, y: size.height / 2)
        await drag(from: grip, to: CGPoint(x: grip.x + 36 * direction, y: grip.y), window: window)
        check(abs(state.outer - 0.6) < 0.015, "Offset drag within the centered target must resize, outer=\(state.outer)")

        state.outer = 0.5
        state.disabled = true
        await settle(250)
        await click(CGPoint(x: center, y: size.height / 2), window: window)
        check(state.passthroughTaps == 1 && abs(state.outer - 0.5) < 0.015,
              "Disabled splitter must pass the click to its enabled sibling")
    }

    private static func key(
        _ code: UInt16, _ text: String, modifiers: NSEvent.ModifierFlags = [], window: NSWindow
    ) async {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers,
                                               timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil,
                                               characters: text, charactersIgnoringModifiers: code == 48 ? "\t" : text,
                                               isARepeat: false, keyCode: code) else {
                check(false, "Could not create AppKit key event \(code)")
                return
            }
            NSApp.sendEvent(event)
        }
        await settle(130)
    }

    private static func click(_ point: CGPoint, window: NSWindow) async {
        await mouse([(.leftMouseDown, point), (.leftMouseUp, point)], window: window)
    }

    private static func drag(from start: CGPoint, to end: CGPoint, window: NSWindow) async {
        let middle = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        await mouse([(.leftMouseDown, start), (.leftMouseDragged, middle),
                     (.leftMouseDragged, end), (.leftMouseUp, end)], window: window)
    }

    private static func mouse(_ events: [(NSEvent.EventType, CGPoint)], window: NSWindow) async {
        for (type, point) in events {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                 timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil,
                                                 eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) else {
                check(false, "Could not create AppKit mouse event at \(point)")
                return
            }
            NSApp.postEvent(event, atStart: false)
            await settle(130)
        }
    }

    private static func settle(_ milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }

    private static func check(_ result: Bool, _ cause: String) {
        guard result else {
            print("FAIL: \(cause)")
            exit(1)
        }
    }
}
