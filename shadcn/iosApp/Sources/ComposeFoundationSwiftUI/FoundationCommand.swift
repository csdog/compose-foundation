import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

public struct Command<Value: Hashable>: View {
    public struct Section: Identifiable {
        public let id: String
        public let title: String?
        public let actions: [Choice<Value>]

        public init(id: String, title: String? = nil, actions: [Choice<Value>]) {
            self.id = id
            self.title = title
            self.actions = actions
        }
    }

    public struct ActionAppearance {
        public let systemImage: String?
        public let shortcutLabel: String?
        public let shortcut: KeyboardShortcut?

        public init(systemImage: String? = nil, shortcutLabel: String? = nil) {
            self.systemImage = systemImage
            self.shortcutLabel = shortcutLabel
            self.shortcut = nil
        }

        public init(systemImage: String? = nil, shortcutLabel: String? = nil, shortcut: KeyboardShortcut) {
            self.systemImage = systemImage
            self.shortcutLabel = shortcutLabel
            self.shortcut = shortcut
        }
    }

    private struct RowID: Hashable {
        let section: String
        let value: Value
    }

    private struct Highlight {
        let query: String
        let row: RowID
    }

    private enum ResultsAnchor { case top }

    private struct ResultsLayout: Equatable {
        let query: String
        let rows: [RowID]
    }

    private struct ResultsViewport: Equatable {
        let layout: ResultsLayout
        let highlighted: RowID?
    }

    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .subheadline) private var novaFontSize: CGFloat = 14
    @ScaledMetric(relativeTo: .subheadline) private var novaRowHeight: CGFloat = 32
    @ScaledMetric(relativeTo: .caption) private var novaHeadingHeight: CGFloat = 28
    @State private var localQuery = ""
    @State private var activeHighlight: Highlight?

    private let sections: [Section]
    private let boundQuery: Binding<String>?
    private let searchPrompt: String
    private let emptyMessage: String
    private let actionAppearance: [Value: ActionAppearance]
    private let onAction: (Value) -> Void
    private var focusSearchOnOpen = false
    private var dismiss: (() -> Void)?
    private var loadingMessage: String?
    private var footerContent: AnyView?

    public init(sections: [Section], onAction: @escaping (Value) -> Void) {
        self.init(sections: sections, query: nil, onAction: onAction)
    }

    public init(
        sections: [Section],
        query: Binding<String>?,
        searchPrompt: String = "Search commands",
        emptyMessage: String = "No matching commands",
        actionAppearance: [Value: ActionAppearance] = [:],
        onAction: @escaping (Value) -> Void
    ) {
        self.sections = sections
        self.boundQuery = query
        self.searchPrompt = searchPrompt
        self.emptyMessage = emptyMessage
        self.actionAppearance = actionAppearance
        self.onAction = onAction
    }

    func presentedInDialog(focusSearch: Bool, dismiss: @escaping () -> Void) -> Self {
        var command = self
        command.focusSearchOnOpen = focusSearch
        command.dismiss = dismiss
        return command
    }

    /// Shows loading alongside existing matches and suppresses the empty state until loading ends.
    public func loading(_ message: String?) -> Self {
        var command = self
        command.loadingMessage = message
        return command
    }

    /// Adds a footer below the results, outside the result list's scrolling region.
    public func footer<Footer: View>(@ViewBuilder _ content: () -> Footer) -> Self {
        settingFooter(AnyView(content()))
    }

    func settingFooter(_ content: AnyView?) -> Self {
        var command = self
        command.footerContent = content
        return command
    }

    public var body: some View {
        let palette = theme.palette(for: colorScheme)
        let query = search.wrappedValue
        let matches = filteredSections(matching: query)
        let enabled = enabledRows(in: matches)
        let highlighted = highlightedRow(in: enabled, query: query)
        let shape = RoundedRectangle(cornerRadius: nova ? theme.cardCornerRadius : theme.cornerRadius)

        VStack(alignment: .leading, spacing: nova ? 0 : 8) {
            searchField(palette)
            if let loadingMessage {
                loadingStatus(loadingMessage, palette: palette)
            }
            if matches.isEmpty {
                if loadingMessage == nil {
                    Text(emptyMessage)
                        .font(nova ? .system(size: novaFontSize) : .subheadline)
                        .foregroundColor(palette.mutedForeground)
                        .frame(maxWidth: nova ? .infinity : nil)
                        .padding(.vertical, nova ? 24 : 0)
                }
            } else {
                results(matches, query: query, highlighted: highlighted, palette: palette)
            }
            if let footerContent {
                VStack(spacing: 0) {
                    Rectangle().fill(palette.border).frame(height: 1).accessibilityHidden(true)
                    footerContent.frame(maxWidth: .infinity, alignment: .leading).padding(8)
                }
                .background(nova ? palette.muted.opacity(0.5) : palette.secondary)
            }
        }
        .padding(nova ? 5 : 10)
        .foregroundColor(palette.foreground)
        .background(shape.fill(dismiss == nil ? palette.card : .clear))
        .overlay(shape.strokeBorder(dismiss == nil ? palette.border : .clear).allowsHitTesting(false))
        .foundationOnChange(of: query) { query in
            if let activeHighlight, activeHighlight.query != query { self.activeHighlight = nil }
        }
    }

    private var nova: Bool { theme.preset == .nova }
    private var search: Binding<String> { boundQuery ?? $localQuery }

    private func loadingStatus(_ message: String, palette: Palette) -> some View {
        HStack(spacing: 8) {
            Group {
                if reduceMotion {
                    Image(systemName: "hourglass")
                } else {
                    ProgressView().scaleEffect(0.75).accentColor(palette.mutedForeground)
                }
            }
            .frame(width: 20, height: 20)
            .accessibilityHidden(true)
            Text(message)
        }
        .font(nova ? .system(size: novaFontSize) : .subheadline)
        .foregroundColor(palette.mutedForeground)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
    }

    private var rowHeight: CGFloat {
        #if os(iOS)
        return max(44, novaRowHeight)
        #else
        return max(32, novaRowHeight)
        #endif
    }

    private func searchField(_ palette: Palette) -> some View {
        let shape = RoundedRectangle(cornerRadius: nova ? theme.popoverCornerRadius : theme.cornerRadius)
        let fill = colorScheme == .dark ? palette.novaDarkOutlineFill : palette.secondary.opacity(0.8)
        return HStack(spacing: nova ? 7 : 8) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(nova ? palette.mutedForeground.opacity(0.65) : palette.foreground)
                .accessibilityHidden(true)
            keyboardSearch(palette)
                .textFieldStyle(PlainTextFieldStyle())
        }
        .font(nova ? .system(size: novaFontSize) : nil)
        .padding(.horizontal, 8)
        .padding(.vertical, nova ? 0 : 8)
        .frame(minHeight: nova ? max(32, novaRowHeight) : nil)
        .background(shape.fill(nova ? fill : palette.secondary))
        .overlay(shape.strokeBorder(nova ? palette.input.opacity(0.3) : .clear).allowsHitTesting(false))
        .padding(.horizontal, nova ? 4 : 0)
        .padding(.top, nova ? 4 : 0)
    }

    @ViewBuilder
    private func keyboardSearch(_ palette: Palette) -> some View {
        #if os(iOS)
        if #available(iOS 17, *) {
            nativeSearch(palette)
        } else if dismiss != nil {
            nativeSearch(palette)
        } else {
            TextField(searchPrompt, text: search, onCommit: submitHighlighted)
        }
        #else
        if #available(macOS 14, *) {
            CommandSearch(prompt: searchPrompt, query: search, focusSearchOnOpen: focusSearchOnOpen,
                          move: moveHighlight, submit: submitHighlighted(matching:), dismiss: dismiss)
        } else if dismiss != nil {
            LegacyCommandSearch(prompt: searchPrompt, query: search, fontSize: nova ? novaFontSize : nil,
                                foreground: palette.foreground, focusSearchOnOpen: focusSearchOnOpen,
                                move: moveHighlight, submit: submitHighlighted(matching:), dismiss: dismiss)
        } else {
            TextField(searchPrompt, text: search, onCommit: submitHighlighted)
        }
        #endif
    }

    #if os(iOS)
    private func nativeSearch(_ palette: Palette) -> some View {
        CommandSearch(prompt: searchPrompt, query: search, fontSize: nova ? novaFontSize : nil,
                      foreground: palette.foreground, focusSearchOnOpen: focusSearchOnOpen,
                      move: moveHighlight, submit: submitHighlighted, dismiss: dismiss)
            .frame(maxWidth: .infinity)
    }
    #endif

    private func highlightedRow(in enabled: [RowID], query: String) -> RowID? {
        if let activeHighlight, activeHighlight.query == query, enabled.contains(activeHighlight.row) {
            return activeHighlight.row
        }
        return query.isEmpty ? nil : enabled.first
    }

    private func moveHighlight(_ offset: Int) -> Bool {
        let query = search.wrappedValue
        let enabled = enabledRows(in: filteredSections(matching: query))
        guard isEnabled, !enabled.isEmpty else { return false }
        let row: RowID
        if let highlighted = highlightedRow(in: enabled, query: query), let index = enabled.firstIndex(of: highlighted) {
            row = enabled[(index + offset + enabled.count) % enabled.count]
        } else {
            row = enabled[offset > 0 ? 0 : enabled.count - 1]
        }
        activeHighlight = Highlight(query: query, row: row)
        return true
    }

    private func submitHighlighted() {
        submitHighlighted(matching: search.wrappedValue)
    }

    private func submitHighlighted(matching query: String) {
        let enabled = enabledRows(in: filteredSections(matching: query))
        guard isEnabled, let target = highlightedRow(in: enabled, query: query) ?? enabled.first else { return }
        onAction(target.value)
    }

    private func results(_ matches: [Section], query: String, highlighted: RowID?, palette: Palette) -> some View {
        let layout = ResultsLayout(query: query, rows: matches.flatMap { section in
            section.actions.map { RowID(section: section.id, value: $0.value) }
        })
        let viewport = ResultsViewport(layout: layout, highlighted: highlighted)
        return ScrollViewReader { scroll in
            ScrollView(showsIndicators: !nova) {
                VStack(alignment: .leading, spacing: 0) {
                    // Keep the start addressable when the lazy sections have scrolled away.
                    Color.clear.frame(height: 0).accessibilityHidden(true).id(ResultsAnchor.top)
                    if actionAppearance.values.contains(where: { $0.shortcut != nil }) {
                        // Keep native key equivalents registered for matching rows outside the viewport.
                        VStack(alignment: .leading, spacing: nova ? 0 : 3) {
                            resultRows(matches, highlighted: highlighted, palette: palette)
                        }
                    } else {
                        LazyVStack(alignment: .leading, spacing: nova ? 0 : 3) {
                            resultRows(matches, highlighted: highlighted, palette: palette)
                        }
                    }
                }
            }
            .frame(height: nova ? min(288, resultsHeight(matches)) : nil)
            .frame(maxHeight: nova ? nil : 280)
            .foundationOnChange(of: viewport) { previous, current in
                let layoutChanged = previous.layout != current.layout
                if let target = current.highlighted, !layoutChanged || target != current.layout.rows.first {
                    scroll.scrollTo(target, anchor: layoutChanged ? .top : nil)
                } else {
                    scroll.scrollTo(ResultsAnchor.top, anchor: .top)
                }
            }
        }
    }

    @ViewBuilder
    private func resultRows(_ matches: [Section], highlighted: RowID?, palette: Palette) -> some View {
        // Emit rows directly into the lazy stack so ScrollViewReader can find offscreen targets.
        ForEach(matches) { section in
            if nova && section.id != matches.first?.id {
                Rectangle().fill(palette.border).frame(height: 1).accessibilityHidden(true)
            }
            if let title = section.title {
                Text(title)
                    .font(.caption.weight(nova ? .medium : .regular))
                    .foregroundColor(palette.mutedForeground)
                    .padding(.horizontal, nova ? 8 : 0)
                    .frame(minHeight: nova ? novaHeadingHeight : nil)
                    .padding(.horizontal, nova ? 4 : 0)
                    .padding(.top, nova ? 4 : 0)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(section.actions) { choice in
                let id = RowID(section: section.id, value: choice.value)
                row(choice, highlighted: highlighted == id, palette: palette)
                    .padding(.horizontal, nova ? 4 : 0)
                    .padding(.top, nova && section.title == nil && choice.id == section.actions.first?.id ? 4 : 0)
                    .padding(.bottom, nova && choice.id == section.actions.last?.id ? 4 : 0)
                    .id(id)
            }
        }
    }

    private func row(_ choice: Choice<Value>, highlighted: Bool, palette: Palette) -> some View {
        let appearance = actionAppearance[choice.value]
        let button = SwiftUI.Button {
            onAction(choice.value)
        } label: {
            HStack(spacing: 8) {
                if let image = appearance?.systemImage {
                    Image(systemName: image).font(.system(size: 14))
                        .frame(width: 16)
                        .accessibilityHidden(true)
                }
                Text(choice.title).lineLimit(nova ? 1 : nil)
                Spacer(minLength: 0)
                if let shortcut = appearance?.shortcutLabel {
                    Text(shortcut).font(.caption)
                        .foregroundColor(highlighted ? palette.foreground : palette.mutedForeground)
                        .accessibilityHidden(true)
                }
            }
            .font(nova ? .system(size: novaFontSize) : nil)
            .padding(.horizontal, nova ? 8 : 0)
            .frame(minHeight: nova ? rowHeight : 44)
            .background(
                RoundedRectangle(cornerRadius: max(0, theme.cornerRadius - 4))
                    .fill(highlighted ? palette.secondary : .clear)
                    .frame(height: nova ? max(32, novaRowHeight) : nil)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .disabled(!choice.isEnabled)
        .opacity(nova && !choice.isEnabled ? 0.5 : 1)
        .accessibilityAddTraits(highlighted ? .isSelected : [])
        return withShortcut(isEnabled && choice.isEnabled ? appearance?.shortcut : nil, on: button)
    }

    @ViewBuilder
    private func withShortcut<Row: View>(_ shortcut: KeyboardShortcut?, on row: Row) -> some View {
        if let shortcut {
            if #available(iOS 15.4, macOS 12.3, *) {
                row.keyboardShortcut(shortcut)
            } else {
                row.keyboardShortcut(shortcut.key, modifiers: shortcut.modifiers)
            }
        } else {
            row
        }
    }

    private func resultsHeight(_ matches: [Section]) -> CGFloat {
        matches.reduce(CGFloat(max(0, matches.count - 1))) { height, section in
            height + rowHeight * CGFloat(section.actions.count) + (section.title == nil ? 0 : novaHeadingHeight) + 8
        }
    }

    private func filteredSections(matching query: String) -> [Section] {
        sections.compactMap { section in
            let actions = section.actions.filter { query.isEmpty || $0.title.localizedStandardContains(query) }
            guard !actions.isEmpty else { return nil }
            return Section(id: section.id, title: section.title, actions: actions)
        }
    }

    private func enabledRows(in sections: [Section]) -> [RowID] {
        sections.flatMap { section in
            section.actions.filter(\.isEnabled).map { RowID(section: section.id, value: $0.value) }
        }
    }
}

private struct CommandSearchQuery {
    private var lastObservedQuery: String?

    mutating func needsUpdate(to query: String, editorText: String, hasMarkedText: Bool) -> Bool {
        // Unrelated view updates can arrive before the binding reflects the current editor text.
        guard !hasMarkedText, lastObservedQuery != query else { return false }
        lastObservedQuery = query
        return editorText != query
    }
}

#if os(iOS)
private struct CommandSearch: UIViewRepresentable {
    final class Coordinator {
        var query = CommandSearchQuery()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @Environment(\.isEnabled) private var isEnabled
    let prompt: String
    @Binding var query: String
    let fontSize: CGFloat?
    let foreground: Color
    let focusSearchOnOpen: Bool
    let move: (Int) -> Bool
    let submit: () -> Void
    let dismiss: (() -> Void)?

    func makeUIView(context: Context) -> FoundationSearchTextField {
        let field = FoundationSearchTextField()
        field.activatesOnAttach = focusSearchOnOpen
        if #unavailable(iOS 16) {
            field.expandsHorizontally = true
        }
        field.borderStyle = .none
        field.autocapitalizationType = .none
        field.returnKeyType = .search
        field.delegate = field
        field.addTarget(field, action: #selector(FoundationSearchTextField.updateQuery), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: FoundationSearchTextField, context: Context) {
        if context.coordinator.query.needsUpdate(to: query, editorText: field.text ?? "",
                                                 hasMarkedText: field.markedTextRange != nil) {
            field.text = query
        }
        field.font = fontSize.map { UIFont.systemFont(ofSize: $0) } ?? .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = fontSize == nil
        field.textColor = UIColor(foreground)
        field.placeholder = prompt
        field.accessibilityLabel = prompt
        field.isEnabled = isEnabled
        field.writeQuery = { query = $0 }
        field.move = move
        field.submit = submit
        field.dismiss = dismiss
    }

    @available(iOS 16, *)
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: FoundationSearchTextField, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        return CGSize(width: width, height: uiView.intrinsicContentSize.height)
    }
}
#else
private struct LegacyCommandSearch: NSViewRepresentable {
    @Environment(\.isEnabled) private var isEnabled
    let prompt: String
    @Binding var query: String
    let fontSize: CGFloat?
    let foreground: Color
    let focusSearchOnOpen: Bool
    let move: (Int) -> Bool
    let submit: (String) -> Void
    let dismiss: (() -> Void)?

    func makeNSView(context: Context) -> SearchField {
        let field = SearchField()
        field.activatesOnAttach = focusSearchOnOpen && !NSWorkspace.shared.isVoiceOverEnabled
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.isEditable = true
        field.isSelectable = true
        field.delegate = field
        return field
    }

    func updateNSView(_ field: SearchField, context: Context) {
        let editor = field.currentEditor() as? NSTextView
        if field.queryState.needsUpdate(to: query, editorText: editor?.string ?? field.stringValue,
                                        hasMarkedText: editor?.hasMarkedText() == true) {
            field.stringValue = query
            if let editor, editor.string != query { editor.string = query }
        }
        field.font = .systemFont(ofSize: fontSize ?? NSFont.systemFontSize)
        field.textColor = NSColor(foreground)
        field.placeholderString = prompt
        field.setAccessibilityLabel(prompt)
        field.isEnabled = isEnabled
        field.writeQuery = { query = $0 }
        field.move = move
        field.submit = submit
        field.dismiss = dismiss
    }

    final class SearchField: NSTextField, NSTextFieldDelegate {
        var queryState = CommandSearchQuery()
        var activatesOnAttach = false
        var writeQuery: ((String) -> Void)?
        var move: ((Int) -> Bool)?
        var submit: ((String) -> Void)?
        var dismiss: (() -> Void)?

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if let window, window !== newWindow {
                NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: window)
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard activatesOnAttach, let window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(windowBecameKey(_:)),
                                                   name: NSWindow.didBecomeKeyNotification, object: window)
            requestInitialFocus(in: window)
        }

        @objc private func windowBecameKey(_ notification: Notification) {
            guard let window = notification.object as? NSWindow else { return }
            requestInitialFocus(in: window)
        }

        private func requestInitialFocus(in attachedWindow: NSWindow) {
            DispatchQueue.main.async { [weak self, weak attachedWindow] in
                guard let self, let attachedWindow, window === attachedWindow, attachedWindow.isKeyWindow,
                      activatesOnAttach else { return }
                // Consume autofocus on the first activation, even if the window declines the request.
                activatesOnAttach = false
                NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification,
                                                          object: attachedWindow)
                guard isEnabled, !NSWorkspace.shared.isVoiceOverEnabled else { return }
                attachedWindow.makeFirstResponder(self)
            }
        }

        func controlTextDidChange(_ notification: Notification) {
            writeQuery?((currentEditor() as? NSTextView)?.string ?? stringValue)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            let event = NSApp.currentEvent
            if let event, event.type == .keyDown,
               !event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
                return false
            }
            switch selector {
            case #selector(NSResponder.moveUp(_:)):
                return move?(-1) ?? false
            case #selector(NSResponder.moveDown(_:)):
                return move?(1) ?? false
            case #selector(NSResponder.insertNewline(_:)):
                guard let submit else { return false }
                if let event, event.type == .keyDown, event.isARepeat { return true }
                submit(textView.string)
            case #selector(NSResponder.cancelOperation(_:)):
                guard let dismiss else { return false }
                dismiss()
            default:
                return false
            }
            return true
        }
    }
}

@available(macOS 14, *)
private struct CommandSearch: View {
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @FocusState private var focused: Bool
    let prompt: String
    @Binding var query: String
    let focusSearchOnOpen: Bool
    let move: (Int) -> Bool
    let submit: (String) -> Void
    let dismiss: (() -> Void)?

    private var fieldEditor: NSTextView? {
        guard let editor = NSApplication.shared.keyWindow?.firstResponder as? NSTextView,
              editor.isFieldEditor else { return nil }
        return editor
    }

    private var hasMarkedText: Bool { fieldEditor?.hasMarkedText() == true }

    private func submitCurrentText() {
        // Return can arrive before the field's latest text reaches the SwiftUI binding.
        submit(fieldEditor?.string ?? query)
    }

    var body: some View {
        TextField(prompt, text: $query)
            .focused($focused)
            .onSubmit {
                if !hasMarkedText { submitCurrentText() }
            }
            .onKeyPress(keys: [.upArrow, .downArrow, .return, .escape], phases: [.down, .repeat]) { press in
                guard !hasMarkedText,
                      press.modifiers.intersection([.control, .command, .option, .shift]).isEmpty else { return .ignored }
                if press.key == .escape {
                    guard let dismiss else { return .ignored }
                    if press.phase == .down { dismiss() }
                    return .handled
                }
                if press.key == .return {
                    if press.phase == .down { submitCurrentText() }
                    return .handled
                }
                return move(press.key == .downArrow ? 1 : -1) ? .handled : .ignored
            }
            .task {
                guard focusSearchOnOpen, !voiceOverEnabled else { return }
                await Task.yield()
                if !Task.isCancelled { focused = true }
            }
    }
}
#endif
