import SwiftUI

/// Presents a command palette in the modified container or its macOS sheet.
public struct CommandDialog<Value: Hashable>: ViewModifier {
    @Binding private var isPresented: Bool
    @State private var query = ""
    private let title: String
    private let sections: [Command<Value>.Section]
    private let searchPrompt: String
    private let emptyMessage: String
    private let actionAppearance: [Value: Command<Value>.ActionAppearance]
    private let focusSearchOnOpen: Bool
    private let onDismiss: () -> Void
    private let onAction: (Value) -> Void
    private var loadingMessage: String?
    private var footerContent: AnyView?

    public init(
        isPresented: Binding<Bool>,
        title: String = "Command palette",
        sections: [Command<Value>.Section],
        searchPrompt: String = "Search commands",
        emptyMessage: String = "No matching commands",
        actionAppearance: [Value: Command<Value>.ActionAppearance] = [:],
        focusSearchOnOpen: Bool = true,
        onDismiss: @escaping () -> Void = {},
        onAction: @escaping (Value) -> Void
    ) {
        self._isPresented = isPresented
        self.title = title
        self.sections = sections
        self.searchPrompt = searchPrompt
        self.emptyMessage = emptyMessage
        self.actionAppearance = actionAppearance
        self.focusSearchOnOpen = focusSearchOnOpen
        self.onDismiss = onDismiss
        self.onAction = onAction
    }

    public func loading(_ message: String?) -> Self {
        var dialog = self
        dialog.loadingMessage = message
        return dialog
    }

    public func footer<Footer: View>(@ViewBuilder _ content: () -> Footer) -> Self {
        var dialog = self
        dialog.footerContent = AnyView(content())
        return dialog
    }

    public func body(content: Content) -> some View {
        let presentation: Dialog<Command<Value>>.Presentation
        #if os(macOS)
        presentation = .sheet
        #else
        presentation = .centered
        #endif
        return content.modifier(Dialog(isPresented: $isPresented, title: title, presentation: presentation,
                                                 onDismiss: onDismiss) {
            Command(sections: sections, query: $query, searchPrompt: searchPrompt,
                              emptyMessage: emptyMessage, actionAppearance: actionAppearance) { value in
                close()
                onAction(value)
            }
            .loading(loadingMessage)
            .settingFooter(footerContent)
            .presentedInDialog(focusSearch: focusSearchOnOpen, dismiss: close)
        }.commandPresentation(focusSearchOnOpen: focusSearchOnOpen))
        .onChange(of: isPresented) { presented in
            if !presented { query = "" }
        }
    }

    private func close() {
        isPresented = false
    }
}
