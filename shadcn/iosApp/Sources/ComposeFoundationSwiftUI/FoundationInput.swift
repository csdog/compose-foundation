import SwiftUI

public struct Input: View {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.foundationInputGroupDimsDisabledControls) private var groupDimsDisabledControls
    @Environment(\.font) private var font
    @Environment(\.layoutDirection) private var layoutDirection
    @ScaledMetric(relativeTo: .subheadline) private var scaledFieldHeight: CGFloat = 32
    @ScaledMetric(relativeTo: .body) private var novaFontSize: CGFloat = 16
    @State private var isEditing = false
    @Binding private var text: String

    private let title: String
    private let placeholder: String
    private let secure: Bool
    private let invalid: Bool

    public init(_ title: String, text: Binding<String>, invalid: Bool = false) {
        self.init(title, text: text, placeholder: title, invalid: invalid)
    }

    public init(
        _ title: String, text: Binding<String>, placeholder: String, secure: Bool = false, invalid: Bool = false
    ) {
        self.title = title
        self._text = text
        self.placeholder = placeholder
        self.secure = secure
        self.invalid = invalid
    }

    public var body: some View {
        let palette = theme.palette(for: colorScheme)
        let radius = theme.preset == nil ? theme.cornerRadius : min(theme.cornerRadius, 22)
        let shape = RoundedRectangle(cornerRadius: radius)
        let border = invalid ? palette.destructive : (isEditing ? palette.ring : palette.input)
        let underlined = theme.preset == .sera
        let nova = theme.preset == .nova
        let fieldHeight = theme.preset.map { preset in
            let height = preset.metrics.inputHeight
            return max(height, scaledFieldHeight * height / 32)
        }
        let fill = nova ? (colorScheme == .dark ? palette.novaDarkOutlineFill : .clear) : palette.card

        alignedEditor(nova ? "" : placeholder, nova: nova)
            .textFieldStyle(.plain)
            .background(Group {
                if nova && text.isEmpty {
                    Text(placeholder)
                        .lineLimit(1)
                        .foregroundColor(palette.mutedForeground)
                        .accessibilityHidden(true)
                }
            }, alignment: .leading)
            .font(nova ? (font ?? .system(size: novaFontSize)) : theme.font(.body))
            .foregroundColor(palette.foreground)
            .accessibilityLabel(Text(title))
            .padding(.horizontal, (theme.preset?.metrics.inputPadding ?? 12) + (nova ? 1 : 0))
            .padding(.vertical, fieldHeight == nil ? 6 : 0)
            .frame(minHeight: max(44, fieldHeight ?? 0))
            .background(shape.fill(underlined ? Color.clear : fill).frame(height: fieldHeight))
            .overlay(
                Group {
                    if underlined {
                        Rectangle().fill(border)
                            .frame(height: isEditing ? 2 : 1)
                            .frame(height: fieldHeight, alignment: .bottom)
                            .frame(maxHeight: .infinity)
                    } else {
                        shape.strokeBorder(border, lineWidth: isEditing ? 2 : 1)
                            .frame(height: fieldHeight)
                            .frame(maxHeight: .infinity)
                    }
                }
                .allowsHitTesting(false),
                alignment: .bottom
            )
            .opacity(isEnabled || groupDimsDisabledControls ? 1 : 0.5)
    }

    @ViewBuilder
    private func alignedEditor(_ prompt: String, nova: Bool) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, macOS 26, *), nova && layoutDirection == .rightToLeft {
            editor(prompt).multilineTextAlignment(strategy: .layoutBased)
        } else {
            editor(prompt)
        }
        #else
        editor(prompt)
        #endif
    }

    @ViewBuilder
    private func editor(_ prompt: String) -> some View {
        if secure {
            if #available(iOS 15, macOS 12, *) {
                FocusedSecureInput(prompt: prompt, text: $text, isEditing: $isEditing)
            } else {
                SecureField(prompt, text: $text)
            }
        } else {
            TextField(prompt, text: $text, onEditingChanged: { isEditing = $0 })
        }
    }
}

@available(iOS 15, macOS 12, *)
private struct FocusedSecureInput: View {
    let prompt: String
    @Binding var text: String
    @Binding var isEditing: Bool
    @FocusState private var focused: Bool

    var body: some View {
        SecureField(prompt, text: $text)
            .focused($focused)
            .onChange(of: focused) { isEditing = $0 }
    }
}
