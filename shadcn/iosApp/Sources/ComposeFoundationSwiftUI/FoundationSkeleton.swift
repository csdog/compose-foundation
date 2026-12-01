import SwiftUI

public struct FoundationSkeleton: View {
    @Environment(\.foundationTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let radius: CGFloat?
    private let animates: Bool

    public init(cornerRadius: CGFloat? = nil) {
        self.init(cornerRadius: cornerRadius, animates: true)
    }

    public init(cornerRadius: CGFloat? = nil, animates: Bool) {
        self.radius = cornerRadius
        self.animates = animates
    }

    public var body: some View {
        let nova = theme.preset == .nova
        let palette = theme.palette(for: colorScheme)
        let defaultRadius = nova ? max(0, theme.cornerRadius * 0.8) : theme.cornerRadius
        let shape = RoundedRectangle(cornerRadius: radius ?? defaultRadius)
            .fill(nova ? palette.muted : palette.secondary)
        Group {
            if nova && animates && !reduceMotion {
                shape.modifier(Pulse())
            } else {
                shape
            }
        }
        .accessibilityHidden(true)
    }

    private struct Pulse: ViewModifier {
        @State private var dimmed = false

        func body(content: Content) -> some View {
            content
                .opacity(dimmed ? 0.5 : 1)
                .onAppear {
                    // Nova's two-second pulse uses the same easing for both halves.
                    withAnimation(.timingCurve(0.4, 0, 0.6, 1, duration: 1).repeatForever(autoreverses: true)) {
                        dimmed = true
                    }
                }
                .onDisappear {
                    var transaction = Transaction(animation: nil)
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { dimmed = false }
                }
        }
    }
}
