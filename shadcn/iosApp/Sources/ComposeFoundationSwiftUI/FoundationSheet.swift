import SwiftUI

public struct Sheet<SheetContent: View>: ViewModifier {
    @Environment(\.shadcnTheme) private var theme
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
        AnyView(systemSheetBody(content: content))
    }

    private func systemSheetBody(content: Content) -> some View {
        content.sheet(isPresented: nativePresentation, onDismiss: onDismiss) {
            let palette = theme.palette(for: colorScheme)

            VStack(alignment: .leading, spacing: 12) {
                FoundationPresentationHeader(
                    title: title, description: nil, alignment: .center,
                    close: Button("Done", action: close), dismiss: close
                )
                sheetContent()
            }
            .padding(16)
            .foregroundColor(palette.foreground)
            .background(palette.card)
            .accentColor(palette.primary)
                .environment(\.sheetCloseAction, close)
                .accessibilityAction(.escape) { close() }
        }
    }

    private var nativePresentation: Binding<Bool> {
        let presentation = $isPresented
        return Binding(
            get: { presentation.wrappedValue },
            set: { requested, transaction in
                // SwiftUI can write false again after the owner has already dismissed the sheet.
                guard presentation.wrappedValue != requested else { return }
                presentation.transaction(transaction).wrappedValue = requested
            }
        )
        .transaction(presentation.transaction)
    }

    private func close() {
        if isPresented { isPresented = false }
    }
}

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
            button.buttonStyle(Shadcn.ButtonStyle())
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

/// An icon button that closes the containing Sheet.
public struct SheetClose<Icon: View>: View {
    @Environment(\.sheetCloseAction) private var dismiss
    private let closeLabel: String
    private let icon: Icon

    public init(accessibilityLabel: String = "Close", @ViewBuilder icon: () -> Icon) {
        self.closeLabel = accessibilityLabel
        self.icon = icon()
    }

    public var body: some View {
        Shadcn.Button(variant: .ghost, size: .iconSmall, action: { dismiss?() }) {
            icon
        }
        .disabled(dismiss == nil)
        .accessibilityLabel(Text(closeLabel))
    }
}

public extension SheetClose where Icon == Image {
    init(accessibilityLabel: String = "Close") {
        self.init(accessibilityLabel: accessibilityLabel) { Image(systemName: "xmark") }
    }
}

private struct SheetCloseActionKey: EnvironmentKey {
    static let defaultValue: (@MainActor () -> Void)? = nil
}

private extension EnvironmentValues {
    var sheetCloseAction: (@MainActor () -> Void)? {
        get { self[SheetCloseActionKey.self] }
        set { self[SheetCloseActionKey.self] = newValue }
    }
}
