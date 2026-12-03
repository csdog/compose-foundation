import SwiftUI

public struct Shimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let active: Bool

    public init(active: Bool = true) {
        self.active = active
    }

    public func body(content: Content) -> some View {
        content.overlay(Group {
            if active && !reduceMotion {
                ShimmerBand().clipped()
            }
        })
    }
}

private struct ShimmerBand: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var traversing = false

    var body: some View {
        GeometryReader { geometry in
            let highlight = (colorScheme == .dark ? Color.white : Color.black).opacity(0.13)
            let bandWidth = geometry.size.width * 0.65

            LinearGradient(
                gradient: Gradient(colors: [.clear, highlight, .clear]),
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: bandWidth)
            // SwiftUI mirrors the logical offset in right-to-left layouts.
            .offset(x: traversing ? geometry.size.width : -bandWidth)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) {
                traversing = true
            }
        }
    }
}
