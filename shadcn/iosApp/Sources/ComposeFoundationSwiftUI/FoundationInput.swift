import SwiftUI

public struct Input: View {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @ScaledMetric(relativeTo: .subheadline) private var scaledFieldHeight: CGFloat = 32
    @State private var isEditing = false
    @Binding private var text: String

    private let title: String
    private let invalid: Bool

    public init(_ title: String, text: Binding<String>, invalid: Bool = false) {
        self.title = title
        self._text = text
        self.invalid = invalid
    }

    public var body: some View {
        let palette = theme.palette(for: colorScheme)
        let radius = theme.preset == nil ? theme.cornerRadius : min(theme.cornerRadius, 22)
        let shape = RoundedRectangle(cornerRadius: radius)
        let border = invalid ? palette.destructive : (isEditing ? palette.ring : palette.input)
        let underlined = theme.preset == .sera
        let fieldHeight = theme.preset.map { preset in
            let height = preset.metrics.inputHeight
            return max(height, scaledFieldHeight * height / 32)
        }

        TextField(title, text: $text, onEditingChanged: { isEditing = $0 })
            .textFieldStyle(.plain)
            .font(theme.font(.body))
            .foregroundColor(palette.foreground)
            .padding(.horizontal, theme.preset?.metrics.inputPadding ?? 12)
            .padding(.vertical, fieldHeight == nil ? 6 : 0)
            .frame(minHeight: max(44, fieldHeight ?? 0))
            .contentShape(Rectangle())
            .background(shape.fill(underlined ? Color.clear : palette.card).frame(height: fieldHeight))
            .overlay(
                Group {
                    if underlined {
                        Rectangle().fill(border)
                            .frame(height: isEditing ? 2 : 1)
                            .frame(height: fieldHeight, alignment: .bottom)
                    } else {
                        shape.strokeBorder(border, lineWidth: isEditing ? 2 : 1)
                            .frame(height: fieldHeight)
                    }
                }
                .allowsHitTesting(false),
                alignment: fieldHeight == nil ? .bottom : .center
            )
            .opacity(isEnabled ? 1 : 0.5)
    }
}
