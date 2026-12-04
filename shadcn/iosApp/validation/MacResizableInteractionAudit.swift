import AppKit
import SwiftUI

@MainActor
private final class ResizableAuditState: ObservableObject {
    @Published var fraction: CGFloat = 0.25
    @Published var enabled = true
    @Published var nestedFraction: CGFloat = 0.25
    var outerWrites = 0
    var innerWrites = 0
    var buttonActions = 0
    var innerBounds: CGRect?
}

private struct ResizableAuditFixture: View {
    @ObservedObject var state: ResizableAuditState
    let vertical: Bool
    let rightToLeft: Bool

    var body: some View {
        ResizablePanelGroup(vertical ? .vertical : .horizontal, fraction: $state.fraction, limits: 0.2...0.8,
                            showsHandle: !vertical) {
            Text("First")
        } second: {
            Text("Second")
        }
        .disabled(!state.enabled)
        .shadcnTheme(Theme(preset: .nova))
        .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
    }
}

private struct NestedResizableAuditFixture: View {
    private struct InnerBoundsKey: PreferenceKey {
        static let defaultValue: CGRect? = nil
        static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
            value = nextValue() ?? value
        }
    }

    @ObservedObject var state: ResizableAuditState
    let rightToLeft: Bool
    let parallel: Bool

    var body: some View {
        let outer = Binding(get: { state.fraction }, set: {
            state.outerWrites += 1
            state.fraction = $0
        })
        let inner = Binding(get: { state.nestedFraction }, set: {
            state.innerWrites += 1
            state.nestedFraction = $0
        })
        return ResizablePanelGroup(fraction: outer) {
            Text("One")
        } second: {
            ResizablePanelGroup(parallel ? .horizontal : .vertical, fraction: inner) {
                Button { state.buttonActions += 1 } label: {
                    Text("Two").frame(width: 28, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(PlainButtonStyle())
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } second: {
                Text("Three")
            }
            .background(GeometryReader { geometry in
                Color.clear.preference(key: InnerBoundsKey.self, value: geometry.frame(in: .named("nested-audit")))
            })
        }
        .padding(1)
        .coordinateSpace(name: "nested-audit")
        .onPreferenceChange(InnerBoundsKey.self) { bounds in
            Task { @MainActor in state.innerBounds = bounds }
        }
        .disabled(!state.enabled)
        .shadcnTheme(Theme(preset: .nova))
        .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
    }
}

@main @MainActor
enum MacResizableInteractionAudit {
    static func main() {
        let app = NSApplication.shared
        let state = ResizableAuditState()
        let vertical = CommandLine.arguments.contains("--vertical")
        let rightToLeft = CommandLine.arguments.contains("--rtl")
        let nested = CommandLine.arguments.contains("--nested")
        let parallel = CommandLine.arguments.contains("--parallel")
        let size = nested ? CGSize(width: 384, height: 202) : CGSize(width: 320, height: 180)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        if nested {
            state.fraction = 0.5
            if parallel { state.nestedFraction = 0.15 }
            window.contentView = NSHostingView(rootView: NestedResizableAuditFixture(
                state: state, rightToLeft: rightToLeft, parallel: parallel
            ))
        } else {
            window.contentView = NSHostingView(rootView: ResizableAuditFixture(
                state: state, vertical: vertical, rightToLeft: rightToLeft
            ))
        }
        app.setActivationPolicy(.regular)
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(450))
            guard window.isKeyWindow else { fail("The audit window needs focus") }

            if nested {
                await auditNested(state, size: size, rightToLeft: rightToLeft, parallel: parallel, in: window)
                exit(0)
            }

            let forward: (UInt16, String) = vertical ? (125, "\u{F701}") :
                rightToLeft ? (123, "\u{F702}") : (124, "\u{F703}")
            let backward: (UInt16, String) = vertical ? (126, "\u{F700}") :
                rightToLeft ? (124, "\u{F703}") : (123, "\u{F702}")
            await press(forward, window)
            require(state, 0.35, "Forward arrow resizes by one step")
            await press(backward, window)
            require(state, 0.25, "Backward arrow returns to the original size")
            await press(vertical ? (124, "\u{F703}") : (125, "\u{F701}"), window)
            require(state, 0.25, "An arrow across the resize axis leaves the fraction unchanged")
            await press((115, "\u{F729}"), window)
            require(state, 0.2, "Home clamps to the lower bound")
            await press((119, "\u{F72B}"), window)
            require(state, 0.8, "End clamps to the upper bound")
            await press(forward, window)
            require(state, 0.8, "The bound remains stable on another key press")

            state.fraction = 0.25
            try? await Task.sleep(for: .milliseconds(250))
            let available = (vertical ? size.height : size.width) - 1
            let divider = available * 0.25 + 0.5
            let offset: CGFloat = 14
            let start = vertical
                ? CGPoint(x: size.width / 2, y: size.height - divider - offset)
                : CGPoint(x: (rightToLeft ? size.width - divider : divider) + offset, y: size.height / 2)
            let delta = available * 0.1
            let end = vertical ? CGPoint(x: start.x, y: start.y - delta)
                : CGPoint(x: start.x + (rightToLeft ? -delta : delta), y: start.y)
            await drag(start, end, window)
            require(state, 0.35, "Dragging inside the hit target expands the first panel")

            state.enabled = false
            try? await Task.sleep(for: .milliseconds(250))
            await press(forward, window)
            require(state, 0.35, "Disabled keyboard resizing leaves the fraction unchanged")
            // The preceding drag moved the divider by the same translation.
            await drag(end, CGPoint(x: 2 * end.x - start.x, y: 2 * end.y - start.y), window)
            require(state, 0.35, "Disabled pointer resizing leaves the fraction unchanged")
            print("PASS: Resizable keyboard, bounds and divider drag, vertical=\(vertical), RTL=\(rightToLeft)")
            exit(0)
        }
        app.run()
    }

    private static func auditNested(
        _ state: ResizableAuditState, size: CGSize, rightToLeft: Bool, parallel: Bool, in window: NSWindow
    ) async {
        let available = size.height - 3 // The pinned fixture has a 1 pt border on both edges and a 1 pt divider.
        let direction: CGFloat = rightToLeft ? -1 : 1
        let x = size.width / 2 + direction * 14
        let button = CGPoint(x: x, y: parallel ? size.height / 2 : size.height - 1 - available * 0.25 / 2)
        await pointer([(.leftMouseDown, button), (.leftMouseUp, button)], window)
        guard state.buttonActions == 1, state.outerWrites == 0, state.innerWrites == 0 else {
            fail("Native tap 14 pt inside the second pane must activate its button without resizing")
        }

        if parallel {
            let innerAvailable = (size.width - 3) / 2 - 1
            await drag(button, CGPoint(x: x + direction * innerAvailable * 0.1, y: button.y), window)
        } else {
            let intersection = CGPoint(x: x, y: size.height - 1 - available * 0.25 - 0.5)
            await drag(intersection, CGPoint(x: x, y: intersection.y - available * 0.1), window)
        }
        guard abs(state.nestedFraction - (parallel ? 0.25 : 0.35)) < 0.015, state.innerWrites == 1,
              state.fraction == 0.5, state.outerWrites == 0, state.buttonActions == 1 else {
            fail("Native drag at the crossing must resize only the inner panel. Inner \(state.nestedFraction), "
                 + "outer \(state.fraction), writes \(state.innerWrites)/\(state.outerWrites), actions \(state.buttonActions)")
        }
        print("PASS: Resizable nested divider and adjacent button, RTL=\(rightToLeft), parallel=\(parallel)")

        state.nestedFraction = parallel ? 0.15 : 0.25
        state.innerWrites = 0
        try? await Task.sleep(for: .milliseconds(250))
        if parallel {
            await auditMovingOverlap(state, size: size, direction: direction, in: window)
        } else {
            let start = CGPoint(x: x, y: size.height - 1 - available * 0.25 - 0.5)
            let down = CGPoint(x: x, y: start.y - 15)
            let end = CGPoint(x: x + direction * 54, y: start.y - available * 0.1)
            await pointer([(.leftMouseDown, start), (.leftMouseDragged, down),
                           (.leftMouseDragged, end), (.leftMouseUp, end)], window)
            guard abs(state.nestedFraction - 0.35) < 0.015, state.innerWrites == 1,
                  state.fraction == 0.5, state.outerWrites == 0 else {
                fail("A vertical-first curve must resize only the inner panel after horizontal movement dominates")
            }
            print("PASS: Resizable vertical-first curved drag retains its owner, RTL=\(rightToLeft)")
        }
    }

    private static func auditMovingOverlap(
        _ state: ResizableAuditState, size: CGSize, direction: CGFloat, in window: NSWindow
    ) async {
        let start = CGPoint(x: size.width / 2, y: size.height / 2)
        let middle = CGPoint(x: start.x - direction * 16, y: start.y)
        let end = CGPoint(x: start.x - direction * (size.width - 3) * 0.1, y: start.y)
        func innerBandContainsStart() -> Bool? {
            guard let bounds = state.innerBounds else { return nil }
            let offset = (bounds.width - 1) * state.nestedFraction + 0.5
            let center = direction > 0 ? bounds.minX + offset : bounds.maxX - offset
            return bounds.minX <= start.x && start.x <= bounds.maxX && abs(start.x - center) <= 22
        }

        guard innerBandContainsStart() == false else { fail("The original drag start must be outside the inner band") }
        await pointer([(.leftMouseDown, start), (.leftMouseDragged, middle), (.leftMouseDragged, end)], window)
        guard innerBandContainsStart() == true, state.outerWrites == 0, state.innerWrites == 0 else {
            fail("The live outer drag must move the inner band across the original start before any binding write")
        }
        await pointer([(.leftMouseUp, end)], window)
        guard abs(state.fraction - 0.4) < 0.015, state.outerWrites == 1,
              state.nestedFraction == 0.15, state.innerWrites == 0 else {
            fail("The originally owned outer drag must commit once after the inner hit band moves across its start")
        }
        print("PASS: Resizable outer drag retains ownership after the inner band crosses its origin, RTL=\(direction < 0)")

        state.fraction = 0.5
        state.outerWrites = 0
        try? await Task.sleep(for: .milliseconds(250))
        let restingBounds = state.innerBounds
        await pointer([(.leftMouseDown, start), (.leftMouseDragged, middle)], window)
        guard let restingBounds, state.innerBounds != restingBounds, state.outerWrites == 0 else {
            fail("An active drag preview must be visible before disabling")
        }
        state.enabled = false
        try? await Task.sleep(for: .milliseconds(200))
        await pointer([(.leftMouseUp, end)], window)
        guard state.fraction == 0.5, state.outerWrites == 0, state.innerWrites == 0 else {
            fail("Disabling an active drag must cancel without writing either binding")
        }
        print("PASS: Resizable disable cancels active drag, RTL=\(direction < 0)")
        state.enabled = true
        try? await Task.sleep(for: .milliseconds(200))
        await pointer([(.leftMouseDown, start), (.leftMouseDragged, middle),
                       (.leftMouseDragged, end), (.leftMouseUp, end)], window)
        guard abs(state.fraction - 0.4) < 0.015, state.outerWrites == 1, state.innerWrites == 0 else {
            fail("The first enabled drag at the same point must start with fresh ownership and commit once")
        }
    }

    private static func press(_ key: (UInt16, String), _ window: NSWindow) async {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil,
                                           characters: key.1, charactersIgnoringModifiers: key.1,
                                           isARepeat: false, keyCode: key.0) { NSApp.sendEvent(event) }
        }
        try? await Task.sleep(for: .milliseconds(170))
    }

    private static func drag(_ start: CGPoint, _ end: CGPoint, _ window: NSWindow) async {
        let middle = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        await pointer([
            (.leftMouseDown, start), (.leftMouseDragged, middle), (.leftMouseDragged, end), (.leftMouseUp, end),
        ], window)
    }

    private static func pointer(_ events: [(NSEvent.EventType, CGPoint)], _ window: NSWindow) async {
        for (type, point) in events {
            if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                             clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1) {
                NSApp.postEvent(event, atStart: false)
            }
            try? await Task.sleep(for: .milliseconds(130))
        }
    }

    private static func require(_ state: ResizableAuditState, _ expected: CGFloat, _ message: String) {
        guard abs(state.fraction - expected) < 0.015 else {
            fail("\(message). Expected \(expected), got \(state.fraction)")
        }
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL: \(message)")
        exit(1)
    }
}
