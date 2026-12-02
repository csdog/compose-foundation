import SwiftUI

public extension Shadcn {
    struct Marker: View {
        public enum Variant: Sendable { case plain, separator, border }

        private let title: String
        private let variant: Variant

        public init(_ title: String, variant: Variant = .plain) {
            self.title = title
            self.variant = variant
        }

        public var body: some View {
            Self.content(variant: variant) { MarkerLabel(title) }
        }

        /// Arranges custom content and optional decorative icons without erasing the child view types.
        public static func content<Content: View>(
            variant: Variant = .plain, @ViewBuilder _ content: () -> Content
        ) -> some View {
            MarkerLayout(variant: variant, content: content())
        }
    }
}

/// A decorative leading icon in a marker.
public struct MarkerIcon<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        content
            .font(.system(size: 16))
            .frame(width: 16, height: 16)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The readable content of a marker.
public struct MarkerContent<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View { content }
}

public extension MarkerContent where Content == SwiftUI.Text {
    init(_ title: String) {
        self.init { SwiftUI.Text(title) }
    }
}

public typealias MarkerLabel<Content: View> = MarkerContent<Content>

private struct MarkerLayout<Content: View>: View {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .subheadline) private var rheaLabelSize: CGFloat = 14

    let variant: Shadcn.Marker.Variant
    let content: Content

    var body: some View {
        let palette = theme.palette(for: colorScheme)
        // Rhea uses text-sm with a 20-point line box and adds a 4-point inset to its 8-point rule gap.
        let rheaSeparator = theme.preset == .rhea && variant == .separator
        let label = HStack(spacing: 8) { content }
            .font(rheaSeparator ? .system(size: rheaLabelSize) : .caption.weight(.medium))
            .foregroundColor(palette.mutedForeground)

        switch variant {
        case .plain:
            label.frame(maxWidth: .infinity)
        case .separator:
            HStack(spacing: rheaSeparator ? 12 : 8) {
                rule(palette)
                label.multilineTextAlignment(.center).layoutPriority(rheaSeparator ? 1 : 0)
                rule(palette)
            }
            .frame(minHeight: rheaSeparator ? rheaLabelSize * 20 / 14 : nil)
        case .border:
            label.padding(.horizontal, 9).padding(.vertical, 4)
                .overlay(Capsule().strokeBorder(palette.border).allowsHitTesting(false))
                .frame(maxWidth: .infinity)
        }
    }

    private func rule(_ palette: Palette) -> some View {
        Rectangle().fill(palette.border).frame(height: 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
