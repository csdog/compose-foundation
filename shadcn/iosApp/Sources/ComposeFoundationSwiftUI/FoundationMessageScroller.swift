import SwiftUI

public struct MessageScroller<Revision: Equatable, Content: View>: View {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding private var followsLatest: Bool
    @StateObject private var viewportObserver = MessageScrollerViewportObserver<Revision>()
    @Namespace private var tail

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
                        print("TRACE preference sets followsLatest=\(shouldFollow), revision=\(revision)")
                        followsLatest = shouldFollow
                    }
                }
                .onAppear {
                    print("TRACE appear followsLatest=\(followsLatest), revision=\(revision)")
                    if followsLatest { proxy.scrollTo(tail, anchor: .bottom) }
                }
                .foundationOnChange(of: revision) { _ in
                    print("TRACE revision callback followsLatest=\(followsLatest), revision=\(revision)")
                    if followsLatest { proxy.scrollTo(tail, anchor: .bottom) }
                }
                .foundationOnChange(of: followsLatest) { shouldFollow in
                    print("TRACE follow callback followsLatest=\(shouldFollow), revision=\(revision)")
                    if shouldFollow {
                        withAnimation(reduceMotion ? nil : .easeOut) { proxy.scrollTo(tail, anchor: .bottom) }
                    }
                }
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
        print("TRACE geometry revision=\(revision), content=\(content), viewport=\(viewport), offset=\(next.offset), atEnd=\(next.atEnd), following=\(following)")
        defer { previous = next }
        guard let previous, previous.revision == next.revision, previous.viewportSize == next.viewportSize,
              previous.atEnd != next.atEnd else { return nil }
        if following && !next.atEnd && next.offset < previous.offset { return false }
        if !following && next.atEnd && next.offset > previous.offset { return true }
        return nil
    }
}
