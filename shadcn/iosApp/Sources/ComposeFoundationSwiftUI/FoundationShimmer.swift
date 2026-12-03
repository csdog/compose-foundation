import SwiftUI

public struct Shimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let active: Bool

    public init(active: Bool = true) {
        self.active = active
    }

    public func body(content: Content) -> some View {
        // Limit the band to this view's drawn pixels, including when the content is text.
        content.overlay(Group {
            if active && !reduceMotion {
                ShimmerBand()
                    .clipped()
                    .blendMode(.sourceAtop)
            }
        })
        .compositingGroup()
    }
}

private struct ShimmerBand: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var traversing = false

    var body: some View {
        GeometryReader { geometry in
            let highlight = (colorScheme == .dark ? Color.white : Color.black).opacity(0.13)

            LinearGradient(
                gradient: Gradient(colors: [.clear, highlight, .clear]),
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: geometry.size.width * 0.65)
            .offset(x: offset(for: geometry.size.width))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(.linear(duration: 2).repeatForever(autoreverses: false)) {
                traversing = true
            }
        }
        .onDisappear {
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) { traversing = false }
        }
    }

    private func offset(for width: CGFloat) -> CGFloat {
        if layoutDirection == .rightToLeft {
            return traversing ? -width * 0.65 : width
        }
        return traversing ? width : -width * 0.65
    }
}
