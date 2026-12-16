import SwiftUI

public enum ItemVariant: Sendable {
    case standard, outline, muted
}

public enum ItemSize: Sendable {
    case regular, small, extraSmall
}

public struct Item<Media: View, Actions: View>: View {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .subheadline) private var textSize: CGFloat = 14

    private let title: String
    private let description: String?
    private let variant: ItemVariant?
    private let size: ItemSize
    private let media: Media
    private let actions: Actions

    public init(
        _ title: String,
        description: String? = nil,
        @ViewBuilder media: () -> Media,
        @ViewBuilder actions: () -> Actions
    ) {
        self.title = title
        self.description = description
        self.variant = nil
        self.size = .regular
        self.media = media()
        self.actions = actions()
    }

    public init(
        _ title: String,
        description: String? = nil,
        variant: ItemVariant,
        size: ItemSize = .regular,
        @ViewBuilder media: () -> Media,
        @ViewBuilder actions: () -> Actions
    ) {
        self.title = title
        self.description = description
        self.variant = variant
        self.size = size
        self.media = media()
        self.actions = actions()
    }

    public var body: some View {
        let palette = theme.palette(for: colorScheme)
        let shape = RoundedRectangle(cornerRadius: theme.cornerRadius)

        let isStyled = theme.preset == .nova || variant != nil
        let compact = size == .extraSmall
        let gap: CGFloat = compact ? 8 : 10
        let fill: Color = switch variant {
        case nil: palette.card
        case .muted: palette.secondary.opacity(0.5)
        default: .clear
        }
        let border = variant == nil || variant == .outline ? palette.border : .clear

        HStack(alignment: isStyled && description != nil ? .top : .center, spacing: gap) {
            media
            HStack(spacing: gap) {
                if isStyled {
                    textContent(
                        palette: palette, titleFont: .system(size: textSize, weight: .medium),
                        descriptionFont: .system(size: textSize * (compact ? 12.0 / 14.0 : 1)), spacing: compact ? 0 : 4,
                        titleLineHeight: textSize * 20 / 14, descriptionLineHeight: textSize * (compact ? 16 : 20) / 14
                    )
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    textContent(
                        palette: palette, titleFont: .subheadline.weight(.medium), descriptionFont: .caption, spacing: 3
                    )
                    Spacer(minLength: 0)
                }
                Group { actions }.layoutPriority(isStyled ? 1 : 0)
            }
            .alignmentGuide(.top) { $0[.top] + 2 }
        }
        .padding(.horizontal, isStyled ? (compact ? 11 : 13) : 10)
        .padding(.vertical, isStyled ? (compact ? 9 : 11) : 10)
        .background(shape.fill(fill))
        .overlay(shape.strokeBorder(border).allowsHitTesting(false))
        .contentShape(Rectangle())
    }

    private func textContent(
        palette: Palette, titleFont: Font, descriptionFont: Font, spacing: CGFloat,
        titleLineHeight: CGFloat? = nil, descriptionLineHeight: CGFloat? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: spacing) {
            Text(title).font(titleFont).foregroundColor(palette.foreground)
                .frame(minHeight: titleLineHeight)
            if let description {
                Text(description).font(descriptionFont).foregroundColor(palette.mutedForeground)
                    .frame(minHeight: descriptionLineHeight)
            }
        }
    }
}
