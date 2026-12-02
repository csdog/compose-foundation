import AppKit
import SwiftUI

@MainActor
private final class MessageScrollerAuditState: ObservableObject {
    @Published var count = 50 {
        didSet { print("TRACE count: \(oldValue) -> \(count)") }
    }
    @Published var followsLatest = true {
        didSet { print("TRACE follow binding: \(oldValue) -> \(followsLatest)") }
    }
}

private struct MessageScrollerAuditFixture: View {
    @ObservedObject var state: MessageScrollerAuditState

    var body: some View {
        MessageScroller(revision: state.count, followsLatest: $state.followsLatest) {
            ForEach(0..<state.count, id: \.self) { row in
                Text("Message \(row + 1)")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 32)
            }
        }
        .shadcnTheme(Theme(preset: .nova))
        .frame(width: 300, height: 220)
    }
}

@main @MainActor
enum MacMessageScrollerAudit {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let state = MessageScrollerAuditState()
        let host = NSHostingView(rootView: MessageScrollerAuditFixture(state: state))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 220),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = host
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            if #available(macOS 14, *) {
                app.activate()
            } else {
                app.activate(ignoringOtherApps: true)
            }
            await wait("The audit needs a native scrolling viewport") { scrollView(in: host)?.documentView != nil }
            guard let scroll = scrollView(in: host) else { fail("No AppKit scroll view") }
            await wait("Initial follow did not scroll to the end") {
                state.followsLatest && atEnd(of: scroll)
            }

            let initial = position(of: scroll)
            scrollWheel(in: scroll, dy: 320)
            await wait("The AppKit wheel event did not move the native viewport") {
                position(of: scroll).offset < initial.offset - 40
            }
            print("TRACE native wheel moved the viewport: \(initial) → \(position(of: scroll))")
            await wait("Moving the native viewport away from the end did not pause following") {
                !state.followsLatest
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
            let paused = position(of: scroll)
            print("TRACE paused at \(paused)")
            state.count += 4
            await wait("Appended rows did not update the document") { position(of: scroll).end > paused.end }
            try? await Task.sleep(nanoseconds: 150_000_000)
            let afterAppend = position(of: scroll)
            print("TRACE after append at \(afterAppend), followsLatest=\(state.followsLatest)")
            guard !state.followsLatest, abs(afterAppend.offset - paused.offset) < 2 else {
                fail("Appending while reading history moved the viewport: \(paused) → \(afterAppend)")
            }

            for _ in 0..<5 where !atEnd(of: scroll) {
                scrollWheel(in: scroll, dy: -320)
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            await wait("Returning the native viewport to the end did not resume following") {
                atEnd(of: scroll) && state.followsLatest
            }
            let resumed = position(of: scroll)
            print("TRACE resumed at \(resumed), followsLatest=\(state.followsLatest)")
            state.count += 4
            await wait("Following did not keep the viewport at the new end", onTimeout: {
                let final = position(of: scroll)
                print("TRACE follow append expected end greater than \(resumed.end), final=\(final), followsLatest=\(state.followsLatest)")
            }) {
                atEnd(of: scroll) && position(of: scroll).end > resumed.end && state.followsLatest
            }
            print("PASS: The native viewport holds the reading position while history is open and follows again at the end")
            exit(0)
        }
        app.run()
    }

    private static func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    private static func atEnd(of scroll: NSScrollView) -> Bool {
        let sample = position(of: scroll)
        return sample.end > 0 && abs(sample.end - sample.offset) < 2
    }

    private static func position(of scroll: NSScrollView) -> (offset: CGFloat, end: CGFloat) {
        guard let document = scroll.documentView else { fail("No native document view") }
        let visible = scroll.documentVisibleRect
        let bounds = document.bounds
        let offset = document.isFlipped ? visible.minY - bounds.minY : bounds.maxY - visible.maxY
        return (offset, max(0, bounds.height - visible.height))
    }

    private static func scrollWheel(in scroll: NSScrollView, dy: Int32) {
        guard let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                  wheel1: dy, wheel2: 0, wheel3: 0),
              let event = NSEvent(cgEvent: wheel) else {
            fail("Could not create an AppKit wheel event")
        }
        scroll.scrollWheel(with: event)
    }

    private static func wait(
        _ message: String, onTimeout: (() -> Void)? = nil, until condition: () -> Bool
    ) async {
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        while !condition() {
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                onTimeout?()
                fail(message)
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL: \(message)")
        exit(1)
    }
}
