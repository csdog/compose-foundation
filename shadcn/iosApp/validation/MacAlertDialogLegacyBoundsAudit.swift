import AppKit
import SwiftUI

@MainActor
private final class BoundsState: ObservableObject {
    @Published var presented = false
    @Published var long = false
    var hostActions = 0
    var cancelled = 0
    var confirmed = 0
    weak var hostActionAnchor: NSView?
}

private struct HostActionAnchor: NSViewRepresentable {
    let state: BoundsState

    func makeNSView(context: Context) -> NSView {
        let view = NoninteractiveAnchor()
        state.hostActionAnchor = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        state.hostActionAnchor = view
    }

    private final class NoninteractiveAnchor: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

private struct BoundsProbe: View {
    @ObservedObject var state: BoundsState
    let preset: StylePreset

    var body: some View {
        let longMessage = (1...24).map { "Line \($0) must remain readable before continuing." }.joined(separator: "\n")
        var palette = Palette.neutralLight
        palette.primary = Color(red: 1, green: 0, blue: 1)
        return ZStack(alignment: .bottomLeading) {
            Color.white
            Button { state.hostActions += 1 } label: {
                ZStack {
                    Color.white
                    Text("Host").font(.caption2)
                }
                .frame(width: 28, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle())
            .background(HostActionAnchor(state: state).allowsHitTesting(false).accessibilityHidden(true))
        }
        .frame(width: 360, height: 280)
        .modifier(AlertDialog(
            isPresented: $state.presented, title: "Alert Dialog overflow", message: state.long ? longMessage : "Short message.",
            size: .regular, onCancel: { state.cancelled += 1 }, onConfirm: { state.confirmed += 1 }
        ))
        .shadcnTheme(Theme(preset: preset, light: palette))
        .environment(\.colorScheme, .light)
    }
}

@main @MainActor
struct MacAlertDialogLegacyBoundsAudit {
    static func main() {
        if #available(macOS 13, *), !CommandLine.arguments.contains("--forced-legacy-layout") {
            fail("Use macOS 11–12, or build the diagnostic copy with the legacy layout selected")
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let state = BoundsState()
        let preset: StylePreset = CommandLine.arguments.contains("--rhea") ? .rhea : .nova
        let host = NSHostingView(rootView: BoundsProbe(state: state, preset: preset))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 280),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = host
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            let outside = await calibrateOutsideClick(state, in: window, app: app)
            let uncovered = rendered(host)

            state.presented = true
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard scrollView(in: host) == nil else { fail("A fitting legacy Alert Dialog mounted a scroll viewport") }
            guard shade(rendered(host)) < shade(uncovered) - 0.05 else { fail("Short dialog did not dim the host") }
            guard hostActionPoint(state, in: window) == outside else { fail("Short dialog moved the host button") }
            click(outside, in: window)
            try? await Task.sleep(nanoseconds: 130_000_000)
            guard state.presented, state.hostActions == 1 else { fail("The short dialog allowed the outside action") }
            state.presented = false
            try? await Task.sleep(nanoseconds: 220_000_000)
            state.long = true

            for label in ["Cancel", "Continue"] {
                state.presented = true
                guard await wait({ scrollView(in: host) != nil }),
                      let scroll = scrollView(in: host), let document = scroll.documentView else {
                    fail("The overflowing message needs a native scroll viewport")
                }
                try? await Task.sleep(nanoseconds: 130_000_000)
                let clip = scroll.contentView
                let viewport = clip.convert(clip.bounds, to: nil)
                let opening = rendered(host)
                let footerBefore = confirmBand(opening)
                let initialOffset = scroll.documentVisibleRect.minY
                print("TRACE \(label) before click: document=\(document.bounds) viewport=\(viewport) footer=\(footerBefore)")
                guard viewport.width < host.bounds.width, viewport.height < host.bounds.height - 44 else {
                    fail("The legacy scroll viewport should be contained in the card above its actions")
                }
                guard hostActionPoint(state, in: window) == outside, outside.x < viewport.minX else {
                    fail("The long dialog moved or covered the outside test point with its card")
                }
                click(outside, in: window)
                try? await Task.sleep(nanoseconds: 130_000_000)
                guard state.presented, state.hostActions == 1 else { fail("The long dialog allowed the outside action") }

                if label == "Continue" {
                    await scrollBody(scroll, document: document)
                    let scrolled = rendered(host)
                    print("TRACE after wheel: visible=\(scroll.documentVisibleRect) footer=\(confirmBand(scrolled))")
                    guard abs(scroll.documentVisibleRect.minY - initialOffset) > 100 else { fail("Message did not scroll") }
                    guard confirmBand(scrolled) == footerBefore else { fail("The footer moved during the body scroll") }
                    guard abs(shade(scrolled) - shade(opening)) < 0.02 else { fail("The outside scrim changed during scroll") }
                }
                // The compact footer sits directly below the body viewport and stacks its 44-point buttons.
                let offset: CGFloat = label == "Continue" ? 39 : 91
                let point = NSPoint(x: viewport.midX, y: viewport.minY - offset)
                guard host.bounds.contains(host.convert(point, from: nil)) else { fail("Action point is outside the window") }
                click(point, in: window)
                let confirmations = label == "Continue" ? 1 : 0
                guard await wait({ !state.presented && state.cancelled == 1 && state.confirmed == confirmations }) else {
                    fail("\(label) did not receive the real click below the scrolling body")
                }
                guard await wait({ scrollView(in: host) == nil }) else { fail("Previous panel did not unmount") }
            }
            guard await wait({ hostActionPoint(state, in: window) == outside }) else {
                fail("The host button did not return to the original outside point")
            }
            click(outside, in: window)
            guard await wait({ !state.presented && state.hostActions == 2 }) else {
                fail("The same host point was not clickable after the dialogs closed")
            }
            print("PASS: \(preset.rawValue) legacy Alert Dialog scrolls only overflow, holds its footer and blocks outside actions")
            exit(0)
        }
        app.run()
    }

    private static func calibrateOutsideClick(_ state: BoundsState, in window: NSWindow, app: NSApplication) async -> NSPoint {
        for attempt in 1...3 {
            guard !state.presented, state.hostActions == 0 else { fail("Outside calibration retry must start with zero actions") }
            if #available(macOS 14, *) { app.activate() }
            else { app.activate(ignoringOtherApps: true) }
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            guard await wait({ app.isActive && window.isKeyWindow && hostActionPoint(state, in: window) != nil }),
                  let outside = hostActionPoint(state, in: window) else {
                print("TRACE calibration \(attempt): appActive=\(app.isActive) windowKey=\(window.isKeyWindow) "
                    + "outside=\(String(describing: hostActionPoint(state, in: window)))")
                continue
            }
            guard state.hostActions == 0 else { fail("A delayed host action interrupted outside calibration") }
            var delivered: [NSEvent.EventType] = []
            let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
                if event.windowNumber == window.windowNumber && event.locationInWindow == outside {
                    delivered.append(event.type)
                }
                return event
            }
            postMouse(.leftMouseDown, at: outside, in: window)
            try? await Task.sleep(nanoseconds: 45_000_000)
            postMouse(.leftMouseUp, at: outside, in: window)
            _ = await wait({ state.hostActions > 0 })
            if let monitor { NSEvent.removeMonitor(monitor) }
            print("TRACE calibration \(attempt): point=\(outside) appActive=\(app.isActive) windowKey=\(window.isKeyWindow) "
                + "delivered=\(delivered.map(\.rawValue)) actions=\(state.hostActions)")
            if state.hostActions != 0 {
                guard state.hostActions == 1, delivered == [.leftMouseDown, .leftMouseUp] else {
                    fail("The outside calibration did not deliver one click and one action")
                }
                print("TRACE calibrated the outside point with one real host click")
                return outside
            }
        }
        fail("The outside click must hit the uncovered host")
    }

    private static func hostActionPoint(_ state: BoundsState, in window: NSWindow) -> NSPoint? {
        guard let anchor = state.hostActionAnchor, anchor.window === window, !anchor.bounds.isEmpty,
              let host = window.contentView else { return nil }
        let point = anchor.convert(NSPoint(x: anchor.bounds.midX, y: anchor.bounds.midY), to: nil)
        let hostFrame = host.convert(host.bounds, to: nil)
        let cardWidth = min(320, hostFrame.width - 32)
        return hostFrame.contains(point) && point.x < hostFrame.midX - cardWidth / 2 ? point : nil
    }

    private static func rendered(_ host: NSView) -> NSBitmapImageRep {
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { fail("Could not render the host") }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return bitmap
    }

    private static func shade(_ bitmap: NSBitmapImageRep) -> CGFloat {
        guard let color = bitmap.colorAt(x: bitmap.pixelsWide / 45, y: bitmap.pixelsHigh / 2),
              let rgb = color.usingColorSpace(.sRGB) else { fail("The outside scrim sample could not be read") }
        return rgb.redComponent
    }

    private static func confirmBand(_ bitmap: NSBitmapImageRep) -> ClosedRange<Int> {
        let x = bitmap.pixelsWide / 4
        let rows = (0..<bitmap.pixelsHigh).filter { y in
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
            return color.redComponent > 0.8 && color.blueComponent > 0.8 && color.greenComponent < 0.3
        }
        guard let first = rows.first, let last = rows.last, last > first else { fail("The fixed Confirm control was not rendered") }
        return first...last
    }

    private static func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    private static func scrollBody(_ scroll: NSScrollView, document: NSView) async {
        for _ in 0..<8 {
            let visible = scroll.documentVisibleRect
            let remaining = document.isFlipped ? document.bounds.maxY - visible.maxY : visible.minY - document.bounds.minY
            if remaining <= 2 { return }
            guard let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                      wheel1: -400, wheel2: 0, wheel3: 0),
                  let event = NSEvent(cgEvent: wheel) else { fail("Could not create native wheel input") }
            scroll.scrollWheel(with: event)
            try? await Task.sleep(nanoseconds: 140_000_000)
        }
    }

    private static func click(_ point: NSPoint, in window: NSWindow) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            postMouse(type, at: point, in: window)
        }
    }

    private static func postMouse(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) {
        guard let event = NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
            pressure: type == .leftMouseDown ? 1 : 0
        ) else { fail("Could not create pointer input") }
        NSApp.postEvent(event, atStart: false)
    }

    private static func wait(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<150 {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 15_000_000)
        }
        return condition()
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL: \(message)")
        exit(1)
    }
}
