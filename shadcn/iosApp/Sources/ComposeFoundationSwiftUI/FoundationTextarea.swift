import SwiftUI

public struct Textarea: View {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.font) private var font
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.layoutDirection) private var layoutDirection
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
        let nova = theme.preset == .nova
        if #available(iOS 15, macOS 12, *) {
            FocusedTextareaEditor { binding, focused in
                styledEditor(alignedEditor(text: $text, nova: nova).focused(binding), nova: nova, isFocused: focused)
            }
        } else {
            styledEditor(alignedEditor(text: $text, nova: nova), nova: nova, isFocused: false)
        }
    }

    private func styledEditor<Editor: View>(_ editor: Editor, nova: Bool, isFocused: Bool) -> some View {
        let palette = theme.palette(for: colorScheme)
        let shape = RoundedRectangle(cornerRadius: theme.cornerRadius)
        let fill = nova ? novaFill(palette) : palette.card
        let border = nova ? novaBorder(palette, isFocused: isFocused) : (invalid ? palette.destructive : palette.input)
        let ring = nova ? novaRing(palette, isFocused: isFocused) : Color.clear
        let editorFont = nova ? (font ?? .system(size: novaFontSize)) : theme.font(.body)

        let usesNativePlaceholder = if #available(iOS 16, macOS 13, *) {
            nova
        } else {
            false
        }

        return editor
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
            .overlay(shape.strokeBorder(border).allowsHitTesting(false))
            .clipShape(shape)
            .overlay(RoundedRectangle(cornerRadius: theme.cornerRadius + 3)
                .strokeBorder(ring, lineWidth: 3)
                .padding(-3)
                .allowsHitTesting(false))
            .opacity(nova && !isEnabled ? 0.5 : 1)
            .accessibilityLabel(Text(title))
    }

    private func novaFill(_ palette: Palette) -> Color {
        if !isEnabled { return palette.input.opacity(colorScheme == .dark ? 0.8 : 0.5) }
        return colorScheme == .dark ? palette.novaDarkOutlineFill : .clear
    }

    private func novaBorder(_ palette: Palette, isFocused: Bool) -> Color {
        if invalid { return palette.destructive.opacity(colorScheme == .dark ? 0.5 : 1) }
        return isEnabled && isFocused ? palette.ring : palette.input
    }

    private func novaRing(_ palette: Palette, isFocused: Bool) -> Color {
        if invalid { return palette.destructive.opacity(colorScheme == .dark ? 0.4 : 0.2) }
        return isEnabled && isFocused ? palette.ring.opacity(0.5) : .clear
    }

    @available(iOS 16, macOS 13, *)
    @ViewBuilder
    private var placeholderEditor: some View {
        let editor = alignedEditor(text: .constant(placeholder), nova: true)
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
    private func alignedEditor(text: Binding<String>, nova: Bool) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, macOS 26, *) {
            editor(text: text, hideBackground: nova)
                .multilineTextAlignment(strategy: nova && layoutDirection == .rightToLeft ? .layoutBased : .default)
        } else {
            editor(text: text, hideBackground: nova)
        }
        #else
        editor(text: text, hideBackground: nova)
        #endif
    }

    @ViewBuilder
    private func editor(text: Binding<String>, hideBackground: Bool) -> some View {
        if #available(iOS 16, macOS 13, *) {
            TextEditor(text: text).scrollContentBackground(hideBackground ? .hidden : .automatic)
        } else {
            TextEditor(text: text)
        }
    }
}

@available(iOS 15, macOS 12, *)
private struct FocusedTextareaEditor<Content: View>: View {
    @FocusState private var focused: Bool
    let content: (FocusState<Bool>.Binding, Bool) -> Content

    var body: some View {
        content($focused, focused)
    }
}
