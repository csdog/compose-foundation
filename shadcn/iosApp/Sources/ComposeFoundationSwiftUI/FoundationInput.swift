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
        let field = TextField(title, text: $text, onEditingChanged: { isEditing = $0 })
        let fieldHeight = theme.preset.map { preset in
            let height = preset.metrics.inputHeight
            return max(height, scaledFieldHeight * height / 32)
        }
        #if os(iOS)
        if #available(iOS 15, *) {
            InputExpandedTouch(paintedHeight: fieldHeight) { focus in
                styledField(field.focused(focus), height: fieldHeight)
            }
        } else {
            styledField(field, height: fieldHeight)
        }
        #else
        styledField(field, height: fieldHeight)
        #endif
    }

    private func styledField<Field: View>(_ field: Field, height fieldHeight: CGFloat?) -> some View {
        let palette = theme.palette(for: colorScheme)
        let radius = theme.preset == nil ? theme.cornerRadius : min(theme.cornerRadius, 22)
        let shape = RoundedRectangle(cornerRadius: radius)
        let border = invalid ? palette.destructive : (isEditing ? palette.ring : palette.input)
        let underlined = theme.preset == .sera

        return field
            .textFieldStyle(.plain)
            .font(theme.font(.body))
            .foregroundColor(palette.foreground)
            .padding(.horizontal, theme.preset?.metrics.inputPadding ?? 12)
            .padding(.vertical, fieldHeight == nil ? 6 : 0)
            .frame(minHeight: max(44, fieldHeight ?? 0))
            .contentShape(Rectangle())
            .background(shape.fill(backgroundFill(palette)).frame(height: fieldHeight))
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

    private func backgroundFill(_ palette: Palette) -> Color {
        switch theme.preset {
        case .sera:
            return .clear
        case .nova:
            if !isEnabled {
                return palette.input.opacity(colorScheme == .dark ? 0.8 : 0.5)
            }
            return colorScheme == .dark ? palette.novaDarkOutlineFill : .clear
        default:
            return palette.card
        }
    }
}

#if os(iOS)
@available(iOS 15, *)
private struct InputExpandedTouch<Field: View>: View {
    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var editorFocused: Bool
    let paintedHeight: CGFloat?
    @ViewBuilder let field: (FocusState<Bool>.Binding) -> Field

    var body: some View {
        field($editorFocused)
            .overlay {
                GeometryReader { geometry in
                    // Keep the native editor mounted when the caller changes theme.
                    let edgeHeight = paintedHeight.map { max(0, (geometry.size.height - $0) / 2) } ?? 0
                    VStack(spacing: 0) {
                        focusPadding(height: edgeHeight)
                        Spacer(minLength: 0).allowsHitTesting(false)
                        focusPadding(height: edgeHeight)
                    }
                }
                .accessibilityHidden(true)
            }
    }

    private func focusPadding(height: CGFloat) -> some View {
        Color.clear
            .frame(height: height)
            .contentShape(Rectangle())
            .onTapGesture {
                if !editorFocused { editorFocused = true }
            }
            .allowsHitTesting(isEnabled && height > 0)
    }
}
#endif
