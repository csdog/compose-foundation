import AppKit
import SwiftUI

private struct ControlGeometry: Equatable, Sendable {
    let identity: UUID
    let frame: CGRect

    var origin: CGPoint { frame.origin }
}

private struct ControlGeometryKey: PreferenceKey {
    static let defaultValue: ControlGeometry? = nil
    static func reduce(value: inout ControlGeometry?, nextValue: () -> ControlGeometry?) {
        value = nextValue() ?? value
    }
}

@MainActor
private final class FieldLayoutAuditState: ObservableObject {
    @Published var width: CGFloat = 512
    @Published var rightToLeft = false
    var geometry: ControlGeometry?
}

private struct FieldLayoutAuditControl: View {
    static let width: CGFloat = 128
    let flexible: Bool
    @State private var identity = UUID()

    var body: some View {
        control.background {
            GeometryReader { geometry in
                Color.clear.preference(key: ControlGeometryKey.self, value: ControlGeometry(
                    identity: identity,
                    frame: geometry.frame(in: .named("form-field"))
                ))
            }
        }
    }

    @ViewBuilder private var control: some View {
        if flexible {
            Input("Name", text: .constant(""))
        } else {
            TextField("Name", text: .constant(""))
                .frame(width: Self.width, height: 28)
        }
    }
}

private struct FieldLayoutAuditFixture: View {
    @ObservedObject var state: FieldLayoutAuditState
    let horizontal: Bool
    let shortLabel: Bool
    let leadingControl: Bool
    let flexibleControl: Bool

    var body: some View {
        Field(shortLabel ? "ID" : "Name", description: shortLabel ? nil : "Provide your full name for identification",
                        orientation: horizontal ? .horizontal : .responsive,
                        controlPlacement: leadingControl ? .leading : .trailing) {
            FieldLayoutAuditControl(flexible: flexibleControl)
        }
        .frame(width: state.width, alignment: .leading)
        .coordinateSpace(name: "form-field")
        .onPreferenceChange(ControlGeometryKey.self) { geometry in
            Task { @MainActor in state.geometry = geometry }
        }
        .environment(\.layoutDirection, state.rightToLeft ? .rightToLeft : .leftToRight)
        .shadcnTheme(Theme(preset: .nova))
        .frame(width: 640, height: 200)
    }
}

@main @MainActor
enum MacFieldLayoutAudit {
    static func main() {
        let app = NSApplication.shared
        let state = FieldLayoutAuditState()
        let horizontal = CommandLine.arguments.contains("--horizontal")
        let flexible = CommandLine.arguments.contains("--flexible")
        let expectStarved = CommandLine.arguments.contains("--expect-starved")
        let shortLabel = flexible || CommandLine.arguments.contains("--short-label")
        let leadingControl = shortLabel ? CommandLine.arguments.contains("--leading") : horizontal
        require(flexible || !expectStarved, "The compression witness requires a flexible Input")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 200),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: FieldLayoutAuditFixture(
            state: state, horizontal: horizontal, shortLabel: shortLabel, leadingControl: leadingControl,
            flexibleControl: flexible
        ))
        app.setActivationPolicy(.regular)
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate(ignoringOtherApps: true)
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            if flexible {
                await verifyFlexible(state, horizontal: horizontal, leadingControl: leadingControl,
                                     expectStarved: expectStarved)
                exit(0)
            }
            if shortLabel {
                await verifyEdges(state, horizontal: horizontal, leadingControl: leadingControl)
                exit(0)
            }
            let wide = await geometry(state)
            if horizontal {
                require(wide.origin.x < 4 && wide.origin.y < 4, "Leading horizontal control sits beside the label")
            } else {
                require(wide.origin.x > 70 && wide.origin.y < 4, "Wide responsive control sits beside the label")
                state.width = 320
                let compact = await geometry(state)
                require(compact.origin.x < 4 && compact.origin.y > 24, "Narrow responsive control moves below the label")
                require(compact.identity == wide.identity, "Responsive layout preserves control state")
                state.width = 512
                state.rightToLeft = true
                let rtl = await geometry(state)
                require(rtl.origin.x + 128 < 300 && rtl.origin.y < 4, "RTL moves the trailing control to the left")
                require(rtl.identity == wide.identity, "Returning to a wide layout preserves control state")
            }
            print("PASS: Field \(horizontal ? "horizontal" : "responsive width, RTL and state identity")")
            exit(0)
        }
        app.run()
    }

    private static func verifyFlexible(_ state: FieldLayoutAuditState, horizontal: Bool,
                                       leadingControl: Bool, expectStarved: Bool) async {
        @MainActor func requireSideBySide(_ geometry: ControlGeometry, width: CGFloat, rtl: Bool) {
            let frame = geometry.frame
            let scenario = "\(rtl ? "RTL" : "LTR") row width=\(width), unconstrained Input frame=\(frame)"
            print("TRACE: \(scenario)")
            let edge = leadingControl != rtl ? abs(frame.minX) : abs(frame.maxX - width)
            require(edge < 2 && abs(frame.minY) < 10, "Input must stay at its logical row edge; \(scenario)")
            // Allow native sizing differences while detecting a control compressed to its intrinsic minimum.
            require(frame.width > 0 && (expectStarved ? frame.width < width / 3 : frame.width > width / 3),
                    "Expected \(expectStarved ? "compression" : "a usable share of the row") for \(scenario)")
        }

        let ltr = await geometry(state)
        requireSideBySide(ltr, width: state.width, rtl: false)
        if !horizontal {
            state.width = 320
            let compact = await geometry(state)
            print("TRACE: compact row width=\(state.width), unconstrained Input frame=\(compact.frame)")
            require(abs(compact.frame.minX) < 2 && compact.frame.width > state.width / 3,
                    "Responsive Input must stay usable in the compact column")
            require(leadingControl ? abs(compact.frame.minY) < 2 : compact.frame.minY > 14,
                    "Compact Input must retain its order relative to the label")
            require(compact.identity == ltr.identity, "Responsive layout must preserve the same Input")
            state.width = 512
        }

        state.rightToLeft = true
        let rtl = await geometry(state)
        requireSideBySide(rtl, width: state.width, rtl: true)
        require(rtl.identity == ltr.identity, "RTL must preserve the same Input")
        print("PASS: Field \(expectStarved ? "reproduces" : "prevents") flexible Input compression in "
            + "\(horizontal ? "horizontal" : "responsive") \(leadingControl ? "leading" : "trailing") layout")
    }

    private static func verifyEdges(_ state: FieldLayoutAuditState, horizontal: Bool, leadingControl: Bool) async {
        let ltr = await geometry(state)
        let trailingEdge = state.width - FieldLayoutAuditControl.width
        let expectedLTR: CGFloat = leadingControl ? 0 : trailingEdge
        let expectedRTL: CGFloat = leadingControl ? trailingEdge : 0
        require(abs(ltr.origin.x - expectedLTR) < 2 && abs(ltr.origin.y) < 10,
                "LTR short label expected control x=\(expectedLTR), got \(ltr.origin)")

        if !horizontal {
            state.width = 320
            let compact = await geometry(state)
            require(abs(compact.origin.x) < 2, "Compact control stays at the leading edge, got \(compact.origin)")
            require(leadingControl ? abs(compact.origin.y) < 2 : compact.origin.y > 14,
                    "Compact control retains its order relative to the label, got \(compact.origin)")
            require(compact.identity == ltr.identity, "Compact layout retains the same control")
            state.width = 512
        }

        state.rightToLeft = true
        let rtl = await geometry(state)
        require(abs(rtl.origin.x - expectedRTL) < 2 && abs(rtl.origin.y) < 10,
                "RTL short label expected control x=\(expectedRTL), got \(rtl.origin)")
        require(rtl.identity == ltr.identity, "RTL layout retains the same control")
        print("PASS: Field short label \(horizontal ? "horizontal" : "responsive") "
            + "\(leadingControl ? "leading" : "trailing") control, LTR x=\(ltr.origin.x), RTL x=\(rtl.origin.x)")
    }

    private static func geometry(_ state: FieldLayoutAuditState) async -> ControlGeometry {
        try? await Task.sleep(for: .milliseconds(500))
        guard let geometry = state.geometry else {
            print("FAIL: missing control layout coordinates")
            exit(1)
        }
        return geometry
    }

    private static func require(_ condition: Bool, _ message: String) {
        guard condition else {
            print("FAIL: \(message)")
            exit(1)
        }
    }
}
