import SwiftUI
#if os(iOS)
import UIKit
#endif

public struct MessageScroller<Revision: Equatable, Content: View>: View {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding private var followsLatest: Bool
    @StateObject private var viewportObserver = MessageScrollerViewportObserver<Revision>()
    @Namespace private var tail
    #if os(iOS)
    @State private var tailScrollRequest: UUID?
    @State private var nativeUserScroll = false
    @State private var hasDeferredTailScroll = false
    #endif

    private let revision: Revision
    private let onReachStart: (() -> Void)?
    private let content: Content

    private var userIsScrolling: Bool {
        #if os(iOS)
        nativeUserScroll
        #else
        false
        #endif
    }

    public init(
        revision: Revision,
        followsLatest: Binding<Bool>,
        onReachStart: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.revision = revision
        self._followsLatest = followsLatest
        self.onReachStart = onReachStart
        self.content = content()
    }

    public var body: some View {
        let palette = theme.palette(for: colorScheme)

        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                observeUserScroll(ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        Color.clear.frame(height: 1).onAppear { onReachStart?() }.accessibilityHidden(true)
                        content
                        Color.clear.frame(height: 1).id(tail).accessibilityHidden(true)
                    }
                    .background(legacyScrollProbe)
                    .background(GeometryReader { geometry in
                        Color.clear.preference(
                            key: MessageScrollerGeometryKey<Revision>.self,
                            value: [tail: .init(content: geometry.frame(in: .named(tail)), revision: revision)]
                        )
                    })
                })
                .background(GeometryReader { geometry in
                    Color.clear.preference(
                        key: MessageScrollerGeometryKey<Revision>.self,
                        value: [tail: .init(viewport: geometry.frame(in: .named(tail)))]
                    )
                })
                .coordinateSpace(name: tail)
                .onPreferenceChange(MessageScrollerGeometryKey<Revision>.self) { measurements in
                    if let geometry = measurements[tail],
                       let shouldFollow = viewportObserver.followChange(
                           from: geometry, following: followsLatest, userIsScrolling: userIsScrolling
                       ) {
                        followsLatest = shouldFollow
                    }
                }
                .onAppear {
                    if followsLatest && !userIsScrolling { proxy.scrollTo(tail, anchor: .bottom) }
                }
                .foundationOnChange(of: revision) { _ in
                    guard followsLatest else { return }
                    #if os(iOS)
                    if userIsScrolling {
                        hasDeferredTailScroll = true
                        return
                    }
                    #endif
                    proxy.scrollTo(tail, anchor: .bottom)
                }
                .foundationOnChange(of: followsLatest) { shouldFollow in
                    if shouldFollow { revealTail(using: proxy) }
                }
                #if os(iOS)
                .foundationOnChange(of: userIsScrolling) { isScrolling in
                    guard !isScrolling, hasDeferredTailScroll else { return }
                    hasDeferredTailScroll = false
                    if followsLatest { proxy.scrollTo(tail, anchor: .bottom) }
                }
                #endif
                if !followsLatest {
                    Button {
                        followsLatest = true
                    } label: {
                        Image(systemName: "arrow.down")
                            .frame(width: 44, height: 44)
                            .foregroundColor(palette.primaryForeground)
                            .background(Circle().fill(palette.primary))
                    }
                    .buttonStyle(PlainButtonStyle())
                    .accessibilityLabel(Text("Jump to latest message"))
                    .padding(8)
                }
            }
        }
    }

    @ViewBuilder
    private func observeUserScroll<ScrollContent: View>(_ scroll: ScrollContent) -> some View {
        #if os(iOS)
        if #available(iOS 18, *), !ProcessInfo.processInfo.arguments.contains("--message-scroller-interaction") {
            scroll.onScrollPhaseChange { _, phase in
                nativeUserScroll = phase == .interacting || phase == .decelerating || phase == .tracking
            }
        } else { scroll }
        #else
        scroll
        #endif
    }

    @ViewBuilder
    private var legacyScrollProbe: some View {
        #if os(iOS)
        if ProcessInfo.processInfo.arguments.contains("--message-scroller-interaction") {
            LegacyMessageScrollProbe { nativeUserScroll = $0 }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        #endif
    }

    private func revealTail(using proxy: ScrollViewProxy) {
        #if os(iOS)
        if #available(iOS 17, *), !reduceMotion {
            let request = UUID()
            tailScrollRequest = request
            withAnimation(.easeOut, completionCriteria: .removed) {
                proxy.scrollTo(tail, anchor: .bottom)
            } completion: {
                guard followsLatest, !userIsScrolling, tailScrollRequest == request else { return }
                // The lazy stack can refine its estimated height as the last rows appear.
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) { proxy.scrollTo(tail, anchor: .bottom) }
            }
            return
        }
        #endif
        withAnimation(reduceMotion ? nil : .easeOut) { proxy.scrollTo(tail, anchor: .bottom) }
    }
}

#if os(iOS)
private struct LegacyMessageScrollProbe: UIViewRepresentable {
    let onChange: (Bool) -> Void

    func makeUIView(context: Context) -> ProbeView {
        ProbeView()
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        view.onChange = onChange
    }

    static func dismantleUIView(_ view: ProbeView, coordinator: ()) {
        view.onChange = nil
        view.observe(nil)
    }

    final class ProbeView: UIView {
        var onChange: ((Bool) -> Void)?
        private weak var scrollView: UIScrollView?
        private var displayLink: CADisplayLink?
        private var isScrolling = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            updateScrollView()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            updateScrollView()
        }

        private func updateScrollView() {
            var ancestor = window == nil ? nil : superview
            while let view = ancestor, !(view is UIScrollView) {
                ancestor = view.superview
            }
            observe(ancestor as? UIScrollView)
        }

        func observe(_ next: UIScrollView?) {
            guard scrollView !== next else { return }
            scrollView?.panGestureRecognizer.removeTarget(self, action: #selector(panChanged(_:)))
            stopDisplayLink()
            scrollView = next
            next?.panGestureRecognizer.addTarget(self, action: #selector(panChanged(_:)))
            if next != nil {
                startDisplayLink()
            } else if isScrolling {
                Task { @MainActor [weak self] in
                    guard let self, self.scrollView == nil else { return }
                    self.publish(false)
                }
            }
        }

        @objc private func panChanged(_ pan: UIPanGestureRecognizer) {
            // Keep observing after the pan ends. UIKit may still be decelerating.
            if pan.state == .began || pan.state == .changed { publish(true) }
            startDisplayLink()
        }

        private func startDisplayLink() {
            guard displayLink == nil else { return }
            let link = CADisplayLink(target: self, selector: #selector(sampleScrollPhase(_:)))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }

        @objc private func sampleScrollPhase(_ link: CADisplayLink) {
            let active: Bool
            if let scrollView {
                active = scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating
                if scrollView.isDecelerating {
                    let marker = FileManager.default.temporaryDirectory.appendingPathComponent("message-scroller-decelerated")
                    if !FileManager.default.fileExists(atPath: marker.path) { try? Data().write(to: marker) }
                }
            } else {
                active = false
            }
            publish(active)
            if !active { stopDisplayLink() }
        }

        private func stopDisplayLink() {
            displayLink?.invalidate()
            displayLink = nil
        }

        private func publish(_ active: Bool) {
            guard active != isScrolling else { return }
            isScrolling = active
            onChange?(active)
        }
    }
}
#endif

private struct MessageScrollerGeometry<Revision: Equatable>: Equatable {
    var content: CGRect?
    var viewport: CGRect?
    var revision: Revision?
}

private struct MessageScrollerGeometryKey<Revision: Equatable>: PreferenceKey {
    static var defaultValue: [Namespace.ID: MessageScrollerGeometry<Revision>] { [:] }

    static func reduce(
        value: inout [Namespace.ID: MessageScrollerGeometry<Revision>],
        nextValue: () -> [Namespace.ID: MessageScrollerGeometry<Revision>]
    ) {
        value.merge(nextValue()) { current, next in
            .init(content: next.content ?? current.content,
                  viewport: next.viewport ?? current.viewport,
                  revision: next.revision ?? current.revision)
        }
    }
}

private final class MessageScrollerViewportObserver<Revision: Equatable>: ObservableObject {
    private struct Sample {
        let offset: CGFloat
        let atEnd: Bool
        let viewportSize: CGSize
        let revision: Revision
    }

    // Bounds move on every native scroll event. Only a follow-state change redraws the view.
    private var previous: Sample?

    @MainActor
    func followChange(from geometry: MessageScrollerGeometry<Revision>, following: Bool, userIsScrolling: Bool) -> Bool? {
        guard let content = geometry.content, let viewport = geometry.viewport,
              let revision = geometry.revision, viewport.height > 0 else { return nil }
        let next = Sample(
            offset: viewport.minY - content.minY,
            atEnd: content.maxY <= viewport.maxY + 1,
            viewportSize: viewport.size,
            revision: revision
        )
        defer { previous = next }
        guard let previous, previous.viewportSize == next.viewportSize,
              userIsScrolling || previous.revision == next.revision else {
            return nil
        }
        // A lazy stack can revise its estimated end while the viewport remains still.
        // Follow changes require movement in the matching direction.
        if following && !next.atEnd && next.offset < previous.offset { return false }
        if !following && next.atEnd && next.offset > previous.offset { return true }
        return nil
    }
}
