import SwiftUI

public enum ChipVariant: Sendable {
    case `default`
    case selected
    case outline

    fileprivate func colors(in palette: Palette) -> (foreground: Color, fill: Color, border: Color) {
        switch self {
        case .default:
            (palette.secondaryForeground, palette.secondary, palette.border)
        case .selected:
            (palette.primaryForeground, palette.primary, palette.primary)
        case .outline:
            (palette.foreground, .clear, palette.border)
        }
    }
}

public struct Chip: View {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Binding private var isSelected: Bool

    private let title: String
    private let variant: ChipVariant?

    public init(_ title: String, isSelected: Binding<Bool>) {
        self.init(title, isSelected: isSelected, variant: nil)
    }

    /// Sets the appearance independently of the selected state.
    public init(_ title: String, isSelected: Binding<Bool>, variant: ChipVariant) {
        self.init(title, isSelected: isSelected, variant: .some(variant))
    }

    private init(_ title: String, isSelected: Binding<Bool>, variant: ChipVariant?) {
        self.title = title
        self._isSelected = isSelected
        self.variant = variant
    }

    public var body: some View {
        let palette = theme.palette(for: colorScheme)
        let colors = variant?.colors(in: palette) ?? (
            foreground: isSelected ? palette.primaryForeground : palette.foreground,
            fill: isSelected ? palette.primary : palette.secondary,
            border: Color.clear
        )
        let shape = Capsule()

        Button {
            isSelected.toggle()
        } label: {
            Text(title)
                .font(.subheadline)
                .foregroundColor(colors.foreground)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(shape.fill(colors.fill))
                .overlay(shape.strokeBorder(colors.border).allowsHitTesting(false))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
