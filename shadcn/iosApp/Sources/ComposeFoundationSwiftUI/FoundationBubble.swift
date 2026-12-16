import SwiftUI

public struct Bubble<Content: View>: View {
    public enum Variant: Sendable { case incoming, outgoing, muted }

    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    private let variant: Variant
    private let content: Content

    public init(_ variant: Variant = .incoming, @ViewBuilder content: () -> Content) {
        self.variant = variant
        self.content = content()
    }

    public var body: some View {
        let palette = theme.palette(for: colorScheme)
        let shape = RoundedRectangle(cornerRadius: theme.cornerRadius + 5)

        content
            .foregroundColor(variant == .outgoing ? palette.primaryForeground : palette.foreground)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(shape.fill(background(palette)))
    }

    private func background(_ palette: Palette) -> Color {
        switch variant {
        case .incoming: palette.secondary
        case .outgoing: palette.primary
        case .muted: palette.secondary.opacity(0.55)
        }
    }
}

/// A vertical group of related bubbles aligned within the available width.
public struct BubbleGroup<Content: View>: View {
    private let alignment: HorizontalAlignment
    private let content: Content

    public init(alignment: HorizontalAlignment = .leading, @ViewBuilder content: () -> Content) {
        self.alignment = alignment
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: alignment, spacing: 8) { content }
            .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
    }
}
