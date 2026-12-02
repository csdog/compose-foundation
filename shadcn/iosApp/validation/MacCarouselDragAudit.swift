import AppKit
import SwiftUI

@MainActor
private final class CarouselAuditState: ObservableObject {
    @Published var selection = 0
    var reduceMotion: Bool?
}

private struct CarouselAuditFixture: View {
    @ObservedObject var state: CarouselAuditState
    let rightToLeft: Bool
    var constantSelection = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let selection: Binding<Int> = constantSelection ? .constant(0) : $state.selection
        FoundationCarousel(pageCount: 3, selection: selection, navigation: .sides) { index in
            [Color.red, Color.blue, Color.green][index]
                .frame(height: 140)
        }
        .frame(width: 384)
        .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
        .frame(width: 500, height: 340)
        .foundationTheme(FoundationTheme(preset: .nova))
        .environment(\.colorScheme, .light)
        .background(Color.white)
        .onAppear { state.reduceMotion = reduceMotion }
    }
}

@main @MainActor
enum MacCarouselDragAudit {
    static func main() {
        let app = NSApplication.shared
        let state = CarouselAuditState()
        let rtl = CommandLine.arguments.contains("--rtl")
        let host = NSHostingView(rootView: CarouselAuditFixture(state: state, rightToLeft: rtl))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 340),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = host
        app.setActivationPolicy(.regular)
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(350))
            require(window.isKeyWindow, "The audit window needs focus")

            let direction: CGFloat = rtl ? 1 : -1
            let edge: CGFloat = rtl ? 132 : 368
            let previousX: CGFloat = rtl ? 420 : 80
            let nextX: CGFloat = rtl ? 80 : 420
            require(renderedNeighbor(in: host, x: edge) == false, "The viewport starts on the first page")
            if CommandLine.arguments.contains("--motion") {
                let reduced = CommandLine.arguments.contains("--reduced-motion")
                require(state.reduceMotion == reduced && NSWorkspace.shared.accessibilityDisplayShouldReduceMotion == reduced,
                        "Set system Reduce Motion to the requested mode before running the audit")
                await verifyRelease(in: host, window: window, state: state, direction: direction, reduced: reduced)
                if CommandLine.arguments.contains("--constant-selection") {
                    let constantHost = NSHostingView(rootView: CarouselAuditFixture(
                        state: CarouselAuditState(), rightToLeft: rtl, constantSelection: true
                    ))
                    window.contentView = constantHost
                    try? await Task.sleep(for: .milliseconds(350))
                    await verifyConstantSelection(in: constantHost, window: window, direction: direction)
                }
                exit(0)
            }
            let previousDisabled = arrowInk(in: host, x: previousX)

            await mouse(.leftMouseDown, x: 250, in: window)
            for step in 1...5 {
                await mouse(.leftMouseDragged, x: 250 + CGFloat(step) * 20 * direction, in: window)
            }
            require(state.selection == 0, "The binding should stay at page one during the drag")
            require(renderedNeighbor(in: host, x: edge), "The adjacent page should be visible before release")

            await mouse(.leftMouseUp, x: 250 + 100 * direction, in: window)
            try? await Task.sleep(for: .milliseconds(160))
            require(state.selection == 1, "The long drag should settle on page two")
            let previousEnabled = arrowInk(in: host, x: previousX)
            let nextEnabled = arrowInk(in: host, x: nextX)
            require(previousDisabled > 0 && previousDisabled < previousEnabled * 0.8,
                    "The first-page Previous arrow should remain visible and visibly dimmer")

            await click(x: previousX, in: window)
            require(state.selection == 0, "The previous side button should restore page one")
            await mouse(.leftMouseDown, x: 250, in: window)
            for step in 1...5 {
                await mouse(.leftMouseDragged, x: 250 - CGFloat(step) * 20 * direction, in: window)
            }
            await mouse(.leftMouseUp, x: 250 - 100 * direction, in: window)
            require(state.selection == 0, "The carousel must stop at its starting boundary")

            await click(x: nextX, in: window)
            require(state.selection == 1, "The next side button should advance the binding")
            await click(x: nextX, in: window)
            require(state.selection == 2, "The next side button should reach the final page")
            let nextDisabled = arrowInk(in: host, x: nextX)
            require(nextDisabled > 0 && nextDisabled < nextEnabled * 0.8,
                    "The last-page Next arrow should remain visible and visibly dimmer")
            await click(x: nextX, in: window)
            require(state.selection == 2, "The Next arrow should be disabled on the final page")
            print("PASS: \(rtl ? "RTL" : "LTR") Carousel drags continuously, settles, and dims disabled boundary arrows")
            exit(0)
        }
        app.run()
    }

    private static func verifyConstantSelection(in host: NSView, window: NSWindow, direction: CGFloat) async {
        let viewport: Range<CGFloat> = 114..<386
        let viewportWidth = viewport.upperBound - viewport.lowerBound
        func firstPageWidth() -> CGFloat {
            pageWidth(in: host, viewport: viewport) { color in
                color.redComponent > color.blueComponent + 0.2 && color.redComponent > color.greenComponent + 0.2
            }
        }

        let starting = firstPageWidth()
        require(starting > viewportWidth - 2 && neighborWidth(in: host, viewport: viewport) < 2,
                "The read-only fixture must start on page one")
        let start = 250 - direction * 80
        let distance = viewportWidth * 0.62
        await mouse(.leftMouseDown, x: start, in: window)
        for step in 1...5 {
            await mouse(.leftMouseDragged, x: start + direction * distance * CGFloat(step) / 5, in: window)
        }
        try? await Task.sleep(for: .milliseconds(80))
        let held = neighborWidth(in: host, viewport: viewport)
        require(held > viewportWidth * 0.25 + 4, "The drag must expose page two beyond the paging threshold: \(held) pt")

        await mouse(.leftMouseUp, x: start + direction * distance, in: window)
        try? await Task.sleep(for: .milliseconds(1000))
        let finalFirst = firstPageWidth()
        let finalNeighbor = neighborWidth(in: host, viewport: viewport)
        print("Carousel constant(0): page one started at \(starting) pt; page two held at \(held) pt; " +
              "released with page one at \(finalFirst) pt and page two at \(finalNeighbor) pt")
        require(finalFirst > viewportWidth - 2 && finalNeighbor < 2,
                "A declined selection must restore the entire first page after release")
        print("PASS: \(direction > 0 ? "RTL" : "LTR") Carousel returns to page one after a read-only selection rejects the drag")
    }

    private static func verifyRelease(
        in host: NSView, window: NSWindow, state: CarouselAuditState, direction: CGFloat, reduced: Bool
    ) async {
        let dragStart = 250 - direction * 80
        // The fixture's 272 pt viewport uses the same 15% and 62% displacements as the Web probe.
        let viewport: Range<CGFloat> = 114..<386
        let viewportWidth = viewport.upperBound - viewport.lowerBound
        for (distance, expectedSelection) in [(CGFloat(41), 0), (CGFloat(169), 1)] {
            await mouse(.leftMouseDown, x: dragStart, in: window)
            for step in 1...5 {
                await mouse(.leftMouseDragged, x: dragStart + direction * distance * CGFloat(step) / 5, in: window)
            }
            let heldWidth = neighborWidth(in: host, viewport: viewport)
            require(state.selection == 0 && heldWidth > 20, "Dragging should reveal page two without selecting it")
            let endX = dragStart + direction * distance
            let clock = ContinuousClock()
            var delivered: ContinuousClock.Instant?
            let monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { event in
                if event.windowNumber == window.windowNumber, event.locationInWindow == NSPoint(x: endX, y: 170) {
                    delivered = clock.now
                }
                return event
            }
            postMouse(.leftMouseUp, x: endX, in: window)
            let deadline = clock.now + .milliseconds(300)
            while delivered == nil && clock.now < deadline {
                try? await clock.sleep(for: .milliseconds(2))
            }
            if let monitor { NSEvent.removeMonitor(monitor) }
            guard let delivered else {
                require(false, "AppKit did not deliver the release to the audit window")
                return
            }
            var samples: [(elapsed: Duration, width: CGFloat)] = []
            for time in stride(from: 8, through: 1000, by: 16) {
                try? await clock.sleep(until: delivered + .milliseconds(time))
                samples.append((delivered.duration(to: clock.now), neighborWidth(in: host, viewport: viewport)))
            }
            let finalWidth = samples.last!.width
            let stable = samples.lastIndex { abs($0.width - finalWidth) > 1 }.map { $0 + 1 } ?? 0
            print("Carousel release distance=\(distance) held=\(heldWidth) stable=\(samples[stable].elapsed) samples=\(samples)")
            require(state.selection == expectedSelection, "The selection must reflect the settled page")
            require(expectedSelection == 0 ? finalWidth < 2 : finalWidth > viewportWidth - 2,
                    "Release must visibly return to page one or snap to page two")
            if reduced {
                require(samples[stable].elapsed <= .milliseconds(45), "Reduce Motion must settle without a visible transition")
            } else {
                let range = min(heldWidth, finalWidth) + 2 ... max(heldWidth, finalWidth) - 2
                require(samples.contains { range.contains($0.width) }, "Normal release must show a moving intermediate frame")
                let measured = samples[stable].elapsed
                let reference: Duration = .milliseconds(expectedSelection == 0 ? 583 : 700)
                let tolerance: Duration = .milliseconds(120)
                require((reference - tolerance ... reference + tolerance).contains(measured),
                        "The Nova settling time should follow the measured release model")
            }
        }
        if !reduced {
            await verifyInterruptedRelease(in: host, window: window, state: state, direction: direction, viewport: viewport)
        }
        print("PASS: \(direction > 0 ? "RTL" : "LTR") Carousel release trace with system Reduce Motion \(reduced)")
    }

    private static func verifyInterruptedRelease(
        in host: NSView, window: NSWindow, state: CarouselAuditState, direction: CGFloat, viewport: Range<CGFloat>
    ) async {
        let start = await beginSettlingOnPageTwo(in: window, state: state, direction: direction)
        let before = neighborWidth(in: host, viewport: viewport)
        require((180...245).contains(before) && state.selection == 1,
                "The second gesture must begin while page two is still visibly settling")
        postMouse(.leftMouseDown, x: start, in: window)
        try? await Task.sleep(for: .milliseconds(70))
        let pressed = neighborWidth(in: host, viewport: viewport)
        require(abs(before - pressed) < 12, "Pressing while settling should hold the visible position: \(before) → \(pressed) pt")
        let reversal = start - direction * 24
        postMouse(.leftMouseDragged, x: reversal, in: window)
        try? await Task.sleep(for: .milliseconds(26))
        let after = neighborWidth(in: host, viewport: viewport)
        require((5...42).contains(pressed - after) && state.selection == 1,
                "Reversing the drag should move from the visible position: \(pressed) → \(after) pt")
        // Let the reverse movement come to rest so release tests distance, rather than a flick.
        try? await Task.sleep(for: .milliseconds(220))
        let beforeRelease = neighborWidth(in: host, viewport: viewport)
        require(abs(beforeRelease - after) < 2,
                "The reverse drag must keep its displayed position under a stationary pointer: \(after) → \(beforeRelease) pt")
        await mouse(.leftMouseUp, x: reversal, in: window)
        try? await Task.sleep(for: .milliseconds(900))
        let settled = neighborWidth(in: host, viewport: viewport)
        require(state.selection == 1 && settled > viewport.upperBound - viewport.lowerBound - 2,
                "The short reverse drag should settle back on page two: selection=\(state.selection + 1), width=\(settled) pt")
        print("Carousel interruption starts at \(before) pt, holds at \(pressed) pt, and moves to \(after) pt")

        let tap = await beginSettlingOnPageTwo(in: window, state: state, direction: direction)
        let beforeTap = neighborWidth(in: host, viewport: viewport)
        require((180...245).contains(beforeTap) && state.selection == 1,
                "The stationary press must begin while page two is still visibly settling")
        postMouse(.leftMouseDown, x: tap, in: window)
        try? await Task.sleep(for: .milliseconds(70))
        let held = neighborWidth(in: host, viewport: viewport)
        require(abs(beforeTap - held) < 12, "A stationary press must hold the visible position: \(beforeTap) → \(held) pt")
        await mouse(.leftMouseUp, x: tap, in: window)
        try? await Task.sleep(for: .milliseconds(900))
        let released = neighborWidth(in: host, viewport: viewport)
        require(state.selection == 1 && released > viewport.upperBound - viewport.lowerBound - 2,
                "Releasing a stationary press must resume settling on page two: \(held) → \(released) pt")
    }

    private static func beginSettlingOnPageTwo(
        in window: NSWindow, state: CarouselAuditState, direction: CGFloat
    ) async -> CGFloat {
        state.selection = 0
        try? await Task.sleep(for: .milliseconds(1000))
        let start = 250 - direction * 80
        await mouse(.leftMouseDown, x: start, in: window)
        for step in 1...5 {
            await mouse(.leftMouseDragged, x: start + direction * 169 * CGFloat(step) / 5, in: window)
        }
        postMouse(.leftMouseUp, x: start + direction * 169, in: window)
        try? await Task.sleep(for: .milliseconds(90))
        return start
    }

    private static func renderedBitmap(of view: NSView) -> NSBitmapImageRep? {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap
    }

    private static func renderedNeighbor(in view: NSView, x: CGFloat) -> Bool {
        guard let bitmap = renderedBitmap(of: view) else { return false }
        let pixelX = Int(x * CGFloat(bitmap.pixelsWide) / view.bounds.width)
        guard let color = bitmap.colorAt(x: pixelX, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.deviceRGB) else { return false }
        return color.blueComponent > color.redComponent
    }

    private static func neighborWidth(in view: NSView, viewport: Range<CGFloat>) -> CGFloat {
        pageWidth(in: view, viewport: viewport) { color in
            color.blueComponent > color.redComponent + 0.2 && color.blueComponent > color.greenComponent + 0.2
        }
    }

    private static func pageWidth(in view: NSView, viewport: Range<CGFloat>, matching matches: (NSColor) -> Bool) -> CGFloat {
        guard let bitmap = renderedBitmap(of: view) else {
            require(false, "Could not capture the Carousel viewport")
            return 0
        }
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        let pixels = Int(viewport.lowerBound * scale)..<Int(viewport.upperBound * scale)
        let pixelCount = pixels.count { x in
            guard let color = bitmap.colorAt(x: x, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.deviceRGB) else {
                return false
            }
            return matches(color)
        }
        return CGFloat(pixelCount) / scale
    }

    private static func arrowInk(in view: NSView, x: CGFloat) -> CGFloat {
        guard let bitmap = renderedBitmap(of: view) else { return 0 }
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        let centerX = Int(x * scale)
        let centerY = bitmap.pixelsHigh / 2
        let radius = Int(16 * scale)
        var ink: CGFloat = 0
        for row in (centerY - radius)...(centerY + radius) {
            for column in (centerX - radius)...(centerX + radius) {
                guard let color = bitmap.colorAt(x: column, y: row)?.usingColorSpace(.deviceRGB) else { continue }
                ink += 1 - (color.redComponent + color.greenComponent + color.blueComponent) / 3
            }
        }
        return ink
    }

    private static func click(x: CGFloat, in window: NSWindow) async {
        await mouse(.leftMouseDown, x: x, in: window)
        await mouse(.leftMouseUp, x: x, in: window)
    }

    private static func mouse(_ type: NSEvent.EventType, x: CGFloat, in window: NSWindow) async {
        postMouse(type, x: x, in: window)
        try? await Task.sleep(for: .milliseconds(120))
    }

    private static func postMouse(_ type: NSEvent.EventType, x: CGFloat, in window: NSWindow) {
        guard let event = NSEvent.mouseEvent(
            with: type, location: NSPoint(x: x, y: 170), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
        ) else { return }
        NSApplication.shared.postEvent(event, atStart: false)
    }

    private static func require(_ condition: Bool, _ message: String) {
        if !condition {
            print("FAIL: \(message)")
            exit(1)
        }
    }
}
