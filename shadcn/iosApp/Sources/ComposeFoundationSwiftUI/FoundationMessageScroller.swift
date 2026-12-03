import SwiftUI

public struct MessageScroller<Revision: Equatable, Content: View>: View {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding private var followsLatest: Bool
    @StateObject private var viewportObserver = MessageScrollerViewportObserver<Revision>()
    @Namespace private var tail
    #if os(iOS)
    @State private var tailScrollRequest: UUID?
    #endif

    private let revision: Revision
    private let onReachStart: (() -> Void)?
    private let content: Content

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
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        Color.clear.frame(height: 1).onAppear { onReachStart?() }.accessibilityHidden(true)
                        content
                        Color.clear.frame(height: 1).id(tail).accessibilityHidden(true)
                    }
                    .background(GeometryReader { geometry in
                        Color.clear.preference(
                            key: MessageScrollerGeometryKey<Revision>.self,
                            value: [tail: .init(content: geometry.frame(in: .named(tail)), revision: revision)]
                        )
                    })
                }
                .background(GeometryReader { geometry in
                    Color.clear.preference(
                        key: MessageScrollerGeometryKey<Revision>.self,
                        value: [tail: .init(viewport: geometry.frame(in: .named(tail)))]
                    )
                })
                .coordinateSpace(name: tail)
                .onPreferenceChange(MessageScrollerGeometryKey<Revision>.self) { measurements in
                    if let geometry = measurements[tail],
                       let shouldFollow = viewportObserver.followChange(from: geometry, following: followsLatest) {
                        followsLatest = shouldFollow
                    }
                }
                .onAppear {
                    if followsLatest { proxy.scrollTo(tail, anchor: .bottom) }
                }
                .foundationOnChange(of: revision) { _ in
                    if followsLatest { proxy.scrollTo(tail, anchor: .bottom) }
                }
                .foundationOnChange(of: followsLatest) { shouldFollow in
                    if shouldFollow { revealTail(using: proxy) }
                }
                #if os(iOS)
                // An append can replace the first geometry sample of a touch scroll.
                // Observe the existing scroll gesture before later revisions pull it back to the tail.
                .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { drag in
                    if followsLatest && viewportObserver.canScrollTowardStart
                        && drag.translation.height > abs(drag.translation.width) {
                        followsLatest = false
                    }
                })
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

    private func revealTail(using proxy: ScrollViewProxy) {
        #if os(iOS)
        if #available(iOS 17, *), !reduceMotion {
            let request = UUID()
            tailScrollRequest = request
            withAnimation(.easeOut, completionCriteria: .removed) {
                proxy.scrollTo(tail, anchor: .bottom)
            } completion: {
                guard followsLatest, tailScrollRequest == request else { return }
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

    var canScrollTowardStart: Bool { (previous?.offset ?? 0) > 1 }

    @MainActor
    func followChange(from geometry: MessageScrollerGeometry<Revision>, following: Bool) -> Bool? {
        guard let content = geometry.content, let viewport = geometry.viewport,
              let revision = geometry.revision, viewport.height > 0 else { return nil }
        let next = Sample(
            offset: viewport.minY - content.minY,
            atEnd: content.maxY <= viewport.maxY + 1,
            viewportSize: viewport.size,
            revision: revision
        )
        defer { previous = next }
        guard let previous, previous.revision == next.revision, previous.viewportSize == next.viewportSize else {
            return nil
        }
        // A lazy stack can revise its estimated end while the viewport remains still.
        // Follow changes require movement in the matching direction.
        if following && !next.atEnd && next.offset < previous.offset { return false }
        if !following && next.atEnd && next.offset > previous.offset { return true }
        return nil
    }
}
