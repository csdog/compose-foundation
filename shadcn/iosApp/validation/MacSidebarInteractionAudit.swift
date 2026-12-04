import AppKit
import SwiftUI

private struct SidebarEdgeKey: PreferenceKey {
    static let defaultValue: CGFloat? = nil

    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        value = nextValue() ?? value
    }
}

@MainActor
private final class SidebarAuditState: ObservableObject {
    @Published var isOpen = false
    @Published var triggerEnabled = true
    var acceptsRequests = true
    var requests: [Bool] = []
    var railEdge: CGFloat?

    var visibility: Binding<Bool> {
        Binding(get: { self.isOpen }, set: { open in
            self.requests.append(open)
            if self.acceptsRequests { self.isOpen = open }
        })
    }
}

private struct SidebarInteractionFixture: View {
    @ObservedObject var state: SidebarAuditState
    let width: CGFloat
    let rightToLeft: Bool
    let usesStart: Bool

    var body: some View {
        Sidebar(isOpen: state.visibility, side: usesStart ? .start : .end, width: 160, compactWidth: 400) {
            Text("Projects")
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    GeometryReader { geometry in
                        Color.clear.preference(key: SidebarEdgeKey.self,
                                               value: geometry.frame(in: .named("sidebar-audit")).minX)
                    }
                }
        } content: {
            SidebarTrigger(isOpen: state.visibility) { Text("Toggle Sidebar") }
                .disabled(!state.triggerEnabled)
        }
        .frame(width: width, height: 220)
        .coordinateSpace(name: "sidebar-audit")
        .onPreferenceChange(SidebarEdgeKey.self) { edge in
            Task { @MainActor in state.railEdge = edge }
        }
        .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
    }
}

@main @MainActor
struct MacSidebarInteractionAudit: App {
    @StateObject private var state = SidebarAuditState()
    private let compact = CommandLine.arguments.contains("--compact")
    private let rightToLeft = CommandLine.arguments.contains("--rtl")
    private let usesStart = CommandLine.arguments.contains("--start")

    var body: some Scene {
        WindowGroup {
            SidebarInteractionFixture(state: state, width: compact ? 320 : 540,
                                      rightToLeft: rightToLeft, usesStart: usesStart)
                .task { await run() }
        }
        .windowResizability(.contentSize)
    }

    private func run() async {
        NSApp.activate(ignoringOtherApps: true)
        for _ in 0..<10 where NSApp.keyWindow == nil {
            try? await Task.sleep(for: .milliseconds(200))
        }
        guard let window = NSApp.keyWindow else { fail("The audit window needs focus") }

        state.triggerEnabled = false
        try? await Task.sleep(for: .milliseconds(150))
        await press(code: 11, text: "b", modifiers: .command, window: window)
        guard !state.isOpen, state.requests.isEmpty else { fail("The disabled trigger must not request a write") }

        state.triggerEnabled = true
        state.acceptsRequests = false
        try? await Task.sleep(for: .milliseconds(150))
        await press(code: 11, text: "b", modifiers: .command, window: window)
        guard !state.isOpen, state.requests == [true] else { fail("A vetoed open must leave the sidebar closed") }
        state.acceptsRequests = true
        await press(code: 11, text: "b", modifiers: .command, window: window)
        guard state.isOpen, let edge = state.railEdge else { fail("Command+B must open the sidebar") }
        let railIsOnLeft = usesStart != rightToLeft
        guard railIsOnLeft ? edge < 40 : edge > 120 else { fail("Sidebar appeared at x=\(edge)") }

        if compact {
            state.acceptsRequests = false
            await press(code: 53, text: "\u{1B}", modifiers: [], window: window)
            guard state.isOpen, state.requests == [true, true, false] else {
                fail("A vetoed Escape must leave the sidebar open")
            }
            state.acceptsRequests = true
            await press(code: 53, text: "\u{1B}", modifiers: [], window: window)
            guard !state.isOpen else { fail("Escape must close the compact sidebar") }
            await press(code: 11, text: "b", modifiers: .command, window: window)
            guard state.isOpen else { fail("Command+B must reopen the compact sidebar") }
        }

        await press(code: 11, text: "b", modifiers: .command, window: window)
        guard !state.isOpen else { fail("Command+B must close the sidebar") }
        let expected = compact ? [true, true, false, false, true, false] : [true, true, false]
        guard state.requests == expected else { fail("Unexpected binding writes: \(state.requests)") }
        print("PASS: Sidebar logical edges and controlled keyboard, compact=\(compact), RTL=\(rightToLeft), start=\(usesStart)")
        exit(0)
    }

    private func press(code: UInt16, text: String, modifiers: NSEvent.ModifierFlags, window: NSWindow) async {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers,
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil,
                                           characters: text, charactersIgnoringModifiers: text,
                                           isARepeat: false, keyCode: code) { NSApp.sendEvent(event) }
        }
        try? await Task.sleep(for: .milliseconds(350))
    }

    private func fail(_ message: String) -> Never {
        print("FAIL: \(message)")
        exit(1)
    }
}
