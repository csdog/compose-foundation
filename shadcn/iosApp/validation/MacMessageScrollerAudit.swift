import AppKit
import SwiftUI

@MainActor
private final class MessageScrollerAuditState: ObservableObject {
    var viewport: CGRect?
    var latestRow: [Int: CGRect] = [:]

    var visibleTail: Bool {
        guard let viewport, let row = latestRow[count], !row.isEmpty else { return false }
        let bottomGap = viewport.maxY - row.maxY
        return viewport.intersection(row).height >= row.height - 1 && (-1...12).contains(bottomGap)
    }

    @Published var count = 50 {
        didSet { print("TRACE count: \(oldValue) -> \(count)") }
    }
    @Published var followsLatest = true {
        didSet { print("TRACE follow binding: \(oldValue) -> \(followsLatest)") }
    }
}

private struct AuditViewportKey: PreferenceKey {
    static var defaultValue: CGRect? { nil }

    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        value = nextValue() ?? value
    }
}

private struct AuditLatestRowKey: PreferenceKey {
    static var defaultValue: [Int: CGRect] { [:] }

    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue()) { _, newer in newer }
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
                    .background(Group {
                        if row + 1 == state.count {
                            GeometryReader { geometry in
                                Color.clear.preference(key: AuditLatestRowKey.self,
                                                       value: [row + 1: geometry.frame(in: .global)])
                            }
                        }
                    })
            }
        }
        .shadcnTheme(Theme(preset: .nova))
        .frame(width: 300, height: 220)
        .background(GeometryReader { geometry in
            Color.clear.preference(key: AuditViewportKey.self, value: geometry.frame(in: .global))
        })
        .onPreferenceChange(AuditLatestRowKey.self) { state.latestRow = $0 }
        .onPreferenceChange(AuditViewportKey.self) { state.viewport = $0 }
    }
}

@MainActor
private final class MessageScrollerLiveScrollTrace: NSObject {
    private weak var scroll: NSScrollView?
    private let messageCount: () -> Int
    private(set) var deliveries = 0

    init(scroll: NSScrollView, messageCount: @escaping () -> Int) {
        self.scroll = scroll
        self.messageCount = messageCount
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(didScroll(_:)), name: NSScrollView.didLiveScrollNotification, object: scroll
        )
    }

    @objc private func didScroll(_ notification: Notification) {
        guard let scroll, (notification.object as? NSScrollView) === scroll else { return }
        deliveries += 1
        print("TRACE AppKit didLiveScroll count=\(messageCount()) sender=\(ObjectIdentifier(scroll)) visible=\(scroll.documentVisibleRect)")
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

            if CommandLine.arguments.contains("--streaming-append") {
                await verifyStreaming(state, in: scroll)
                exit(0)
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
            let settled = CommandLine.arguments.contains("--settled-append")
            if settled {
                try? await Task.sleep(nanoseconds: 750_000_000)
                guard state.followsLatest, state.visibleTail else {
                    fail("Following did not hold the current last row while the layout settled")
                }
            }
            print("TRACE resumed at \(position(of: scroll)), followsLatest=\(state.followsLatest), visibleTail=\(state.visibleTail)")
            state.count += 4
            await wait("Following did not keep the viewport at the new end", onTimeout: {
                print("TRACE follow append final=\(position(of: scroll)), followsLatest=\(state.followsLatest)")
                print("TRACE latest row=\(String(describing: state.latestRow[state.count])), viewport=\(String(describing: state.viewport))")
            }) {
                state.visibleTail && state.followsLatest
            }
            print("TRACE visible new tail at \(position(of: scroll)), followsLatest=\(state.followsLatest)")
            print("PASS: The native viewport holds the reading position while history is open and follows again at the end")
            exit(0)
        }
        app.run()
    }

    private static func verifyStreaming(_ state: MessageScrollerAuditState, in scroll: NSScrollView) async {
        let trace = MessageScrollerLiveScrollTrace(scroll: scroll) { state.count }
        print("TRACE AppKit tested scroll=\(ObjectIdentifier(scroll)), viewport=\(position(of: scroll))")
        for _ in 0..<4 {
            state.count += 1
            await wait("An append without input did not follow the latest message") {
                state.followsLatest && state.visibleTail
            }
        }
        guard trace.deliveries == 0 else { fail("Programmatic tail follow emitted a live scroll notification") }
        let initial = position(of: scroll)
        let initialCount = state.count
        // Run wheel delivery in the same MainActor turn as the revision mutation.
        for _ in 0..<8 {
            state.count += 1
            let before = position(of: scroll)
            scrollWheel(in: scroll, dy: 24)
            print("TRACE AppKit wheel count=\(state.count) viewport=\(before) → \(position(of: scroll)) live=\(trace.deliveries)")
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        print("TRACE AppKit wheel deliveries=\(trace.deliveries)")
        await wait("Incoming revisions prevented the native wheel from pausing follow", onTimeout: {
            print("TRACE streaming count=\(state.count), viewport=\(position(of: scroll)), followsLatest=\(state.followsLatest)")
        }) {
            !state.followsLatest && position(of: scroll).offset < initial.offset - 40
        }
        let reading = position(of: scroll)
        print("TRACE streaming count \(initialCount) → \(state.count), viewport \(initial) → \(reading)")
        state.count += 4
        await wait("Appended rows did not update the document after the streaming wheel") {
            position(of: scroll).end > reading.end
        }
        try? await Task.sleep(nanoseconds: 150_000_000)
        let afterAppend = position(of: scroll)
        guard !state.followsLatest, abs(afterAppend.offset - reading.offset) < 2 else {
            fail("Appending after the streaming wheel moved the reading position: \(reading) → \(afterAppend)")
        }

        for _ in 0..<5 where !atEnd(of: scroll) {
            scrollWheel(in: scroll, dy: -320)
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        await wait("Returning to the end after the stream did not resume following") {
            state.followsLatest && state.visibleTail
        }
        print("PASS: The native wheel paused follow during incoming revisions and later resumed")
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
