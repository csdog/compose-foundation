import SwiftUI

public struct FoundationSheet<SheetContent: View>: ViewModifier {
    @Environment(\.foundationTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Binding private var isPresented: Bool

    private let title: String
    private let onDismiss: () -> Void
    private let sheetContent: () -> SheetContent

    public init(
        isPresented: Binding<Bool>,
        title: String,
        @ViewBuilder content: @escaping () -> SheetContent
    ) {
        self.init(isPresented: isPresented, title: title, onDismiss: {}, content: content)
    }

    public init(
        isPresented: Binding<Bool>,
        title: String,
        onDismiss: @escaping () -> Void,
        @ViewBuilder content: @escaping () -> SheetContent
    ) {
        self._isPresented = isPresented
        self.title = title
        self.onDismiss = onDismiss
        self.sheetContent = content
    }

    public func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented, onDismiss: onDismiss) {
            let palette = theme.palette(for: colorScheme)

            VStack(alignment: .leading, spacing: 12) {
                FoundationPresentationHeader(
                    title: title, description: nil, alignment: .center,
                    close: Button("Done") { isPresented = false },
                    dismiss: { isPresented = false }
                )
                sheetContent()
            }
            .padding(16)
            .foregroundColor(palette.foreground)
            .background(palette.card)
            .accentColor(palette.primary)
            .accessibilityAction(.escape) { isPresented = false }
        }
    }
}

public typealias Sheet<SheetContent: View> = FoundationSheet<SheetContent>

/// A button that toggles the same presentation binding used by a `Sheet`.
public struct SheetTrigger<Label: View>: View {
    @Binding private var isPresented: Bool
    private let label: Label
    private let usesDefaultStyle: Bool

    public init(isPresented: Binding<Bool>, @ViewBuilder label: () -> Label) {
        self.init(isPresented: isPresented, usesDefaultStyle: false, label: label())
    }

    private init(isPresented: Binding<Bool>, usesDefaultStyle: Bool, label: Label) {
        self._isPresented = isPresented
        self.usesDefaultStyle = usesDefaultStyle
        self.label = label
    }

    public var body: some View {
        let button = Button(action: { isPresented.toggle() }) { label }
            .accessibilityValue(isPresented ? Text("Expanded") : Text("Collapsed"))
        if usesDefaultStyle {
            button.buttonStyle(FoundationButtonStyle())
        } else {
            button
        }
    }
}

public extension SheetTrigger where Label == Text {
    init(_ title: String, isPresented: Binding<Bool>) {
        self.init(isPresented: isPresented, usesDefaultStyle: true, label: Text(title))
    }
}
