import SwiftUI

public struct Textarea: View {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.font) private var font
    @ScaledMetric(relativeTo: .body) private var novaFontSize: CGFloat = 16
    @Binding private var text: String

    private let title: String
    private let placeholder: String
    private let invalid: Bool

    public init(_ title: String, text: Binding<String>, invalid: Bool = false) {
        self.init(title, text: text, placeholder: "", invalid: invalid)
    }

    public init(_ title: String, text: Binding<String>, placeholder: String, invalid: Bool = false) {
        self.title = title
        self._text = text
        self.placeholder = placeholder
        self.invalid = invalid
    }

    public var body: some View {
        let palette = theme.palette(for: colorScheme)
        let shape = RoundedRectangle(cornerRadius: theme.cornerRadius)
        let nova = theme.preset == .nova
        let fill = nova ? (colorScheme == .dark ? palette.novaDarkOutlineFill : .clear) : palette.card
        let editorFont = nova ? (font ?? .system(size: novaFontSize)) : theme.font(.body)
        let usesNativePlaceholder = if #available(iOS 16, macOS 13, *) {
            nova
        } else {
            false
        }

        editor(hideBackground: nova)
            .background(Group {
                if #available(iOS 16, macOS 13, *), usesNativePlaceholder, text.isEmpty, !placeholder.isEmpty {
                    // Typeset the placeholder in the same native layout, behind the editable caret.
                    placeholderEditor
                        .foregroundColor(palette.mutedForeground)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            })
            .font(editorFont)
            .foregroundColor(palette.foreground)
            .frame(minHeight: nova ? 64 : 80)
            .padding(nova ? .horizontal : .all, 5)
            .background(shape.fill(fill))
            .overlay(
                Group {
                    if !usesNativePlaceholder && text.isEmpty && !placeholder.isEmpty {
                        Text(placeholder)
                            .font(editorFont)
                            .foregroundColor(palette.mutedForeground)
                            .padding(.leading, 11)
                            .padding(.top, nova ? 10 : 13)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                },
                alignment: .topLeading
            )
            .overlay(shape.strokeBorder(invalid ? palette.destructive : palette.input).allowsHitTesting(false))
            .clipShape(shape)
            .accessibilityLabel(Text(title))
    }

    @available(iOS 16, macOS 13, *)
    @ViewBuilder
    private var placeholderEditor: some View {
        let editor = TextEditor(text: .constant(placeholder)).scrollContentBackground(.hidden)
        #if os(macOS)
        editor.focusable(false)
        #else
        if #available(iOS 17, *) {
            editor.focusable(false)
        } else {
            editor
        }
        #endif
    }

    @ViewBuilder
    private func editor(hideBackground: Bool) -> some View {
        if #available(iOS 16, macOS 13, *) {
            TextEditor(text: $text)
                .scrollContentBackground(hideBackground ? .hidden : .automatic)
        } else {
            TextEditor(text: $text)
        }
    }
}
