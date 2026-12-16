import AppKit
import SwiftUI

@MainActor
private final class CarouselAuditState: ObservableObject {
    @Published var selection = 0
}

private struct CarouselAuditFixture: View {
    @ObservedObject var state: CarouselAuditState
    let rightToLeft: Bool

    var body: some View {
        Carousel(pageCount: 3, selection: $state.selection, navigation: .sides) { index in
            [Color.red, Color.blue, Color.green][index]
                .frame(height: 140)
        }
        .frame(width: 384)
        .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
        .frame(width: 500, height: 340)
        .shadcnTheme(Theme(preset: .nova))
        .environment(\.colorScheme, .light)
        .background(Color.white)
    }
}

@main @MainActor
enum MacCarouselDragAudit {
    static func main() {
        verifyDragBounds()
        if CommandLine.arguments.contains("--bounds-only") { return }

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

    private static func verifyDragBounds() {
        let pull = CGFloat(200) / 272
        let edgeOffset = (pull - 0.1) * 0.26
        let veryLargeLastPage = Int.max - 1
        let roundedLastPage = CGFloat(veryLargeLastPage)
        require(CarouselDragBounds.clampedPage(roundedLastPage, lastPage: veryLargeLastPage) == veryLargeLastPage,
                "A page that rounds above Int.max must map to the last page without trapping")
        require(CarouselDragBounds.destination(from: roundedLastPage, releaseOffset: 0.5, threshold: 0.25,
                                               selectedPage: veryLargeLastPage, lastPage: veryLargeLastPage) == veryLargeLastPage,
                "A release at the last page must stay within the integer range")
        let first = CarouselDragBounds.position(from: 0.1, offset: -pull, lastPage: 2)
        let last = CarouselDragBounds.position(from: 1.9, offset: pull, lastPage: 2)
        require(abs(first + edgeOffset) < 0.0001, "An interrupted drag resists beyond the first page")
        require(abs(last - (2 + edgeOffset)) < 0.0001, "The last page applies the same bound")
        require(CarouselDragBounds.position(from: 0.1, offset: -8, lastPage: 2) == -0.18,
                "The first-page overscroll never exceeds 18% of the viewport")
        require(CarouselDragBounds.position(from: 1.9, offset: 8, lastPage: 2) == 2.18,
                "The last-page overscroll never exceeds 18% of the viewport")
        require(CarouselDragBounds.position(from: 0.25, offset: 0.5, lastPage: 2) == 0.75,
                "Interior drags retain the full pointer displacement")
        require(abs(CarouselDragBounds.position(from: -0.1, offset: 0.04, lastPage: 2) + 0.06) < 0.0001,
                "Grabbing an overscrolled page does not apply resistance on the way back")
        require(CarouselDragBounds.destination(from: 0.1, releaseOffset: 0.3, threshold: 0.25,
                                               selectedPage: 1, lastPage: 2) == 1,
                "A forward drag near the previous page must not skip the adjacent page")
        require(CarouselDragBounds.destination(from: 1.9, releaseOffset: -0.3, threshold: 0.25,
                                               selectedPage: 1, lastPage: 2) == 1,
                "A reverse drag near the previous page must not skip the adjacent page")
        require(CarouselDragBounds.destination(from: 0.8, releaseOffset: 0.8, threshold: 0.25,
                                               selectedPage: 1, lastPage: 2) == 1,
                "A projected release may advance only to the next visible snap point")
        require(CarouselDragBounds.destination(from: 1, releaseOffset: 0.3, threshold: 0.25,
                                               selectedPage: 1, lastPage: 2) == 2,
                "A drag from a settled page advances normally")
        require(CarouselDragBounds.destination(from: 0.1, releaseOffset: 0.12, threshold: 0.25,
                                               selectedPage: 1, lastPage: 2) == 1,
                "A below-threshold release resumes the interrupted selection")
        print("PASS: Interrupted Carousel drags respect both viewport boundaries")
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
        guard let event = NSEvent.mouseEvent(
            with: type, location: NSPoint(x: x, y: 170), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
        ) else { return }
        NSApplication.shared.postEvent(event, atStart: false)
        try? await Task.sleep(for: .milliseconds(120))
    }

    private static func require(_ condition: Bool, _ message: String) {
        if !condition {
            print("FAIL: \(message)")
            exit(1)
        }
    }
}
