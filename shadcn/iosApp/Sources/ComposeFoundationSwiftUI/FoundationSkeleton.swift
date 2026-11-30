import SwiftUI

public struct FoundationSkeleton: View {
    @Environment(\.foundationTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    private let radius: CGFloat?

    public init(cornerRadius: CGFloat? = nil) {
        self.radius = cornerRadius
    }

    public var body: some View {
        let nova = theme.preset == .nova
        let palette = theme.palette(for: colorScheme)
        let defaultRadius = nova ? max(0, theme.cornerRadius * 0.8) : theme.cornerRadius
        return RoundedRectangle(cornerRadius: radius ?? defaultRadius)
            .fill(nova ? palette.muted : palette.secondary)
            .accessibilityHidden(true)
    }
}
