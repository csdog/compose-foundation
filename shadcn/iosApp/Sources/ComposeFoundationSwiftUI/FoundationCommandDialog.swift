import SwiftUI

/// Presents a command palette in the modified container or its macOS sheet.
public struct CommandDialog<Value: Hashable>: ViewModifier {
    @Binding private var isPresented: Bool
    @State private var query = ""
    @State private var presentationID = UUID()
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
        #if os(macOS)
        let presentation = DialogPresentation.sheet
        let fixedFooter: AnyView? = nil
        let embeddedFooter = footerContent
        #else
        let presentation = DialogPresentation.centered
        let fixedFooter = footerContent.map { AnyView($0.frame(maxWidth: .infinity, alignment: .leading)) }
        let embeddedFooter: AnyView? = nil
        #endif
        return content.modifier(Dialog(isPresented: $isPresented, title: title, description: nil,
                                      presentation: presentation, onDismiss: onDismiss, footer: fixedFooter) {
            Command(sections: sections, query: $query, searchPrompt: searchPrompt,
                              emptyMessage: emptyMessage, actionAppearance: actionAppearance) { value in
                close()
                onAction(value)
            }
            .loading(loadingMessage)
            .settingFooter(embeddedFooter)
            .presentedInDialog(focusSearch: focusSearchOnOpen, dismiss: close)
            .id(presentationID)
        }.commandPresentation(focusSearchOnOpen: focusSearchOnOpen))
        .foundationOnChange(of: isPresented) { presented in
            // Keep the outgoing results intact. An interrupted exit can reuse the
            // dialog panel, so give each opening a new search field and highlight.
            if presented {
                query = ""
                presentationID = UUID()
            }
        }
    }

    private func close() {
        isPresented = false
    }
}
