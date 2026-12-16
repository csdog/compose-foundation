import SwiftUI
#if os(macOS)
import AppKit
#endif

public enum DialogPresentation: Sendable {
    case sheet, centered
}

public struct Dialog<DialogContent: View>: ViewModifier {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ScaledMetric(relativeTo: .body) private var titleSize: CGFloat = 16
    @ScaledMetric(relativeTo: .subheadline) private var descriptionSize: CGFloat = 14
    @Binding private var isPresented: Bool
    @State private var presentedPanel: UUID?
    #if os(macOS)
    @State private var backdropDismissal: (panel: UUID, attempt: UUID)?
    #endif

    private let title: String
    private let description: String?
    private let presentation: DialogPresentation
    private let onDismiss: () -> Void
    private let footer: AnyView?
    private let dialogContent: () -> DialogContent
    private var showsCloseButton = true
    private var initiallyFocusClose = true

    public init(
        isPresented: Binding<Bool>,
        title: String,
        description: String? = nil,
        @ViewBuilder content: @escaping () -> DialogContent
    ) {
        self.init(isPresented: isPresented, title: title, description: description, onDismiss: {}, content: content)
    }

    public init(
        isPresented: Binding<Bool>,
        title: String,
        description: String? = nil,
        onDismiss: @escaping () -> Void,
        @ViewBuilder content: @escaping () -> DialogContent
    ) {
        self.init(isPresented: isPresented, title: title, description: description,
                  presentation: .sheet, onDismiss: onDismiss, footer: nil, content: content)
    }

    /// A centered presentation covers the modified view. Use a container that fills the presentation area.
    public init(
        isPresented: Binding<Bool>,
        title: String,
        description: String? = nil,
        presentation: DialogPresentation,
        onDismiss: @escaping () -> Void = {},
        @ViewBuilder content: @escaping () -> DialogContent
    ) {
        self.init(isPresented: isPresented, title: title, description: description,
                  presentation: presentation, onDismiss: onDismiss, footer: nil, content: content)
    }

    /// Adds a footer that stays visible while the centered dialog content scrolls.
    public init<Footer: View>(
        isPresented: Binding<Bool>,
        title: String,
        description: String? = nil,
        presentation: DialogPresentation,
        onDismiss: @escaping () -> Void = {},
        @ViewBuilder footer: () -> Footer,
        @ViewBuilder content: @escaping () -> DialogContent
    ) {
        self.init(isPresented: isPresented, title: title, description: description,
                  presentation: presentation, onDismiss: onDismiss, footer: AnyView(footer()), content: content)
    }

    private init(
        isPresented: Binding<Bool>, title: String, description: String?, presentation: DialogPresentation,
        onDismiss: @escaping () -> Void, footer: AnyView?, @ViewBuilder content: @escaping () -> DialogContent
    ) {
        self._isPresented = isPresented
        self.title = title
        self.description = description
        self.presentation = presentation
        self.onDismiss = onDismiss
        self.footer = footer
        self.dialogContent = content
    }

    /// Hides the built-in close button while preserving Escape and backdrop dismissal.
    public func showCloseButton(_ shown: Bool) -> Self {
        var dialog = self
        dialog.showsCloseButton = shown
        return dialog
    }

    func commandPresentation(focusSearchOnOpen: Bool) -> Self {
        var dialog = self
        dialog.initiallyFocusClose = !focusSearchOnOpen
        return dialog
    }

    public func body(content: Content) -> some View {
        #if os(iOS)
        // SwiftUI can fail to resolve this generic modifier's body on iOS.
        AnyView(dialogBody(content: content))
        #else
        dialogBody(content: content)
        #endif
    }

    @ViewBuilder
    private func dialogBody(content: Content) -> some View {
        let palette = theme.palette(for: colorScheme)
        if presentation == .centered {
            animateCentered(content
                .disabled(isPresented)
                .allowsHitTesting(!isPresented)
                .accessibilityHidden(isPresented)
                .compositingGroup()
                .blur(radius: isPresented && !reduceTransparency ? 4 : 0)
                .overlay(centeredOverlay(palette)))
                #if os(macOS)
                .background(Group {
                    if usesPersistentCenteredEscape {
                        CenteredDialogEscapeShortcut(isPresented: $isPresented)
                    }
                })
                #endif
        } else {
            content.sheet(isPresented: $isPresented, onDismiss: onDismiss) {
                VStack(alignment: .leading, spacing: 14) {
                    systemHeader(palette)
                    dialogContent()
                    footer
                }
                .foregroundColor(palette.foreground)
                .padding(20)
                .background(palette.card)
                .background(alternativeCloseShortcut)
                .environment(\.dialogCloseAction, close)
                .accessibilityAction(.escape) { close() }
            }
        }
    }

    @ViewBuilder
    private func systemHeader(_ palette: Palette) -> some View {
        let subtitle = description.map { Text($0).font(.subheadline).foregroundColor(palette.mutedForeground) }
        if showsCloseButton {
            FoundationPresentationHeader(title: title, description: subtitle, alignment: .top,
                                         close: closeButton, dismiss: close, initiallyFocusClose: initiallyFocusClose)
        } else {
            FoundationPresentationHeader(title: title, description: subtitle, alignment: .top,
                                         close: EmptyView(), dismiss: close, initiallyFocusClose: false)
        }
    }

    private var waitsForAnimationCompletion: Bool {
        if #available(iOS 17, macOS 14, *) { return true }
        return false
    }

    private var centeredAnimation: Animation? {
        guard !reduceMotion else { return nil }
        return usesNovaDialogMotion
            ? .timingCurve(0.25, 0.1, 0.25, 1, duration: 0.10)
            : .easeOut(duration: 0.10)
    }

    private var usesNovaDialogMotion: Bool {
        theme.preset == .nova
    }

    private var usesPersistentCenteredEscape: Bool {
        #if os(macOS)
        if #available(macOS 14, *) { return usesNovaDialogMotion && !reduceMotion }
        #endif
        return false
    }

    @ViewBuilder
    private func centeredOverlay(_ palette: Palette) -> some View {
        if usesNovaDialogMotion {
            // Keep both transitions on the rendered siblings in a persistent stack.
            GeometryReader { geometry in
                ZStack {
                    if isPresented {
                        centeredBackdrop
                            .transition(.opacity)
                            .zIndex(1)
                    }
                    if isPresented {
                        centeredPanel(palette, availableWidth: geometry.size.width)
                            .transition(.scale(scale: 0.95).combined(with: .opacity))
                            .zIndex(2)
                            .onDisappear(perform: endLegacyCenteredPresentation)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else if isPresented {
            GeometryReader { geometry in
                ZStack {
                    centeredBackdrop
                    centeredPanel(palette, availableWidth: geometry.size.width)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .transition(.opacity)
            .onDisappear(perform: endLegacyCenteredPresentation)
        }
    }

    private var centeredBackdrop: some View {
        Color.black.opacity(0.10)
            .onTapGesture(perform: closeFromBackdrop)
            .accessibilityHidden(true)
    }

    private func beginCenteredPresentation() {
        presentedPanel = UUID()
        #if os(macOS)
        backdropDismissal = nil
        #endif
    }

    private func endLegacyCenteredPresentation() {
        guard !waitsForAnimationCompletion, !isPresented else { return }
        DispatchQueue.main.async {
            if !isPresented { onDismiss() }
        }
    }

    @ViewBuilder
    private func animateCentered<Panel: View>(_ content: Panel) -> some View {
        let animated = content.animation(centeredAnimation, value: isPresented)
        if #available(iOS 17, macOS 14, *) {
            animated
                .transaction(value: isPresented) { transaction in
                    guard !isPresented, let panel = presentedPanel else { return }
                    #if os(macOS)
                    guard backdropDismissal?.panel != panel else { return }
                    #endif
                    transaction.addAnimationCompletion(criteria: .removed) {
                        notifyCenteredDismissal(of: panel)
                    }
                }
                .onAppear {
                    if isPresented { beginCenteredPresentation() }
                }
                .onChange(of: isPresented) { presented in
                    // SwiftUI can reuse the outgoing panel during reversal without calling its onAppear.
                    if presented { beginCenteredPresentation() }
                }
        } else {
            animated
        }
    }

    private func notifyCenteredDismissal(of panel: UUID) {
        DispatchQueue.main.async {
            guard presentedPanel == panel else { return }
            #if os(macOS)
            if backdropDismissal?.panel == panel { backdropDismissal = nil }
            #endif
            guard !isPresented else { return }
            presentedPanel = nil
            onDismiss()
        }
    }

    private var closeButton: some View {
        Button(action: close) {
            Image(systemName: "xmark")
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(Text("Close"))
    }

    @ViewBuilder
    private var alternativeCloseShortcut: some View {
        if !showsCloseButton {
            HiddenDialogCancelButton {
                if isPresented { close() }
            }
        }
    }

    private func centeredPanel(_ palette: Palette, availableWidth: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: theme.popoverCornerRadius + 2)
        let heading = Text(title)
            .font(.system(size: titleSize, weight: .medium))
            .accessibilityAddTraits(.isHeader)
        let styledClose = closeButton
            .font(.system(size: 12))
            .foregroundColor(palette.mutedForeground)
        let closeControl = Group {
            if usesPersistentCenteredEscape {
                styledClose
            } else {
                styledClose.keyboardShortcut(.cancelAction)
            }
        }

        return Group {
            if #available(iOS 17, macOS 14, *) {
                CenteredDialogFocus(
                    heading: heading, close: closeControl, onActivate: close,
                    initiallyFocusClose: showsCloseButton && initiallyFocusClose
                ) { heading, close in
                    regions(heading: heading, close: close, palette: palette)
                }
            } else {
                regions(heading: heading, close: closeControl, palette: palette)
            }
        }
        .foregroundColor(palette.foreground)
        .background(shape.fill(palette.card))
        .clipShape(shape)
        .overlay(shape.strokeBorder(palette.foreground.opacity(0.10)).allowsHitTesting(false))
        .background(Group {
            if !usesPersistentCenteredEscape { alternativeCloseShortcut }
        })
        .environment(\.dialogCloseAction, close)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { close() }
        .frame(width: min(384, max(1, availableWidth - 32)))
        .padding(.vertical, 16)
    }

    private func regions<Heading: View, Close: View>(heading: Heading, close: Close, palette: Palette) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                heading.padding(.trailing, showsCloseButton ? 32 : 0)
                if let description {
                    Text(description)
                        .font(.system(size: descriptionSize))
                        .foregroundColor(palette.mutedForeground)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .overlay(Group {
                if showsCloseButton { close }
            }, alignment: .topTrailing)
            .layoutPriority(1)

            let content = dialogContent()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding([.horizontal, .bottom], 16)
            if #available(iOS 16, macOS 13, *) {
                ViewThatFits(in: .vertical) {
                    content.fixedSize(horizontal: false, vertical: true)
                    ScrollView { content }
                }
            } else {
                LegacyDialogScroll(content: content)
            }

            if let footer {
                VStack(spacing: 0) {
                    Rectangle().fill(palette.border).frame(height: 1).accessibilityHidden(true)
                    footer.frame(maxWidth: .infinity, alignment: .trailing).padding(16)
                }
                .background((theme.preset == .nova ? palette.muted : palette.secondary).opacity(0.5))
                .layoutPriority(1)
            }
        }
    }

    private func closeFromBackdrop() {
        guard isPresented else { return }
        #if os(macOS)
        let clickWindow = NSApplication.shared.currentEvent.flatMap { event -> NSWindow? in
            guard event.type == .leftMouseDown || event.type == .leftMouseUp else { return nil }
            return event.window
        }
        if #available(macOS 14, *), let panel = presentedPanel {
            guard backdropDismissal?.panel != panel else { return }
            let attempt = UUID()
            backdropDismissal = (panel, attempt)
            // Attach the completion to the transition that actually removes the backdrop and panel.
            withAnimation(centeredAnimation, completionCriteria: .removed, {
                close()
                if isPresented {
                    backdropDismissal = nil
                } else {
                    endBackdropEditing(in: clickWindow)
                }
            }, completion: {
                guard backdropDismissal?.attempt == attempt else { return }
                notifyCenteredDismissal(of: panel)
            })
            return
        }
        close()
        if !isPresented { endBackdropEditing(in: clickWindow) }
        #else
        close()
        #endif
    }

    private func close() {
        isPresented = false
    }

    #if os(macOS)
    private func endBackdropEditing(in window: NSWindow?) {
        if let window, window.isKeyWindow,
           let editor = window.firstResponder as? NSTextView, editor.isFieldEditor {
            window.makeFirstResponder(window.contentView)
        }
    }
    #endif
}

private struct LegacyDialogScroll<Content: View>: View {
    let content: Content
    @State private var contentHeight: CGFloat?

    var body: some View {
        ScrollView {
            content
                .background(GeometryReader { geometry in
                    Color.clear.preference(key: LegacyDialogContentHeight.self, value: geometry.size.height)
                })
        }
        .frame(maxHeight: contentHeight)
        .onPreferenceChange(LegacyDialogContentHeight.self) { [height = $contentHeight] measured in
            height.wrappedValue = measured
        }
    }
}

private struct LegacyDialogContentHeight: PreferenceKey {
    static let defaultValue: CGFloat? = nil

    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        if let measured = nextValue() { value = measured }
    }
}

private struct HiddenDialogCancelButton: View {
    let dismiss: @MainActor () -> Void

    var body: some View {
        Button("Close", action: dismiss)
            .buttonStyle(PlainButtonStyle())
            .keyboardShortcut(.cancelAction)
            .frame(width: 0, height: 0)
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

#if os(macOS)
private struct CenteredDialogEscapeShortcut: View {
    @Binding var isPresented: Bool
    @StateObject private var owner = DialogEscapeWindow()

    var body: some View {
        // The cancel action stays registered across panel insertion and reversal.
        HiddenDialogCancelButton {
            if isPresented, owner.acceptsCancelEvent() { isPresented = false }
        }
        .disabled(!isPresented || !owner.isKey)
        .background(DialogEscapeWindowAnchor(owner: owner))
    }
}

@MainActor
private final class DialogEscapeWindow: NSObject, ObservableObject {
    @Published private(set) var isKey = false
    private weak var anchor: NSView?
    private weak var window: NSWindow?

    func attach(_ view: NSView) {
        anchor = view
        updateWindow(view.window)
    }

    func detach(_ view: NSView) {
        guard anchor === view else { return }
        anchor = nil
        updateWindow(nil)
    }

    func acceptsCancelEvent() -> Bool {
        guard let window, anchor?.window === window, NSApp.keyWindow === window else { return false }
        if let event = NSApp.currentEvent, event.type == .keyDown, let origin = event.window {
            return origin === window
        }
        return true
    }

    private func updateWindow(_ newWindow: NSWindow?) {
        guard window !== newWindow else { return }
        let notifications = NotificationCenter.default
        notifications.removeObserver(self)
        window = newWindow
        if let newWindow {
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                notifications.addObserver(self, selector: #selector(keyWindowChanged(_:)), name: name, object: newWindow)
            }
        }
        // Window attachment can change inside a SwiftUI view update.
        DispatchQueue.main.async { [weak self] in self?.refreshKeyState() }
    }

    @objc private func keyWindowChanged(_ note: Notification) {
        guard let sender = note.object as? NSWindow, sender === window else { return }
        refreshKeyState()
    }

    private func refreshKeyState() {
        let active = window?.isKeyWindow == true
        if isKey != active { isKey = active }
    }
}

private struct DialogEscapeWindowAnchor: NSViewRepresentable {
    let owner: DialogEscapeWindow

    func makeNSView(context: Context) -> Anchor {
        let view = Anchor()
        view.owner = owner
        return view
    }

    func updateNSView(_ view: Anchor, context: Context) {}

    static func dismantleNSView(_ view: Anchor, coordinator: ()) {
        view.owner?.detach(view)
        view.owner = nil
    }

    final class Anchor: NSView {
        weak var owner: DialogEscapeWindow?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            owner?.attach(self)
        }
    }
}
#endif

@available(iOS 17, macOS 14, *)
private struct CenteredDialogFocus<Heading: View, Close: View, Layout: View>: View {
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @FocusState private var closeFocused: Bool
    @AccessibilityFocusState(for: .voiceOver) private var headingFocused: Bool

    let heading: Heading
    let close: Close
    let onActivate: () -> Void
    let initiallyFocusClose: Bool
    @ViewBuilder let layout: (AnyView, AnyView) -> Layout

    private var closeFocusInteractions: FocusInteractions {
        #if os(macOS)
        [.edit, .activate]
        #else
        .activate
        #endif
    }

    var body: some View {
        let focusTarget = close.focusable(interactions: closeFocusInteractions)
            .focused($closeFocused)
            .onKeyPress(keys: [.return, .space], phases: .down) { press in
                guard press.modifiers.intersection([.command, .control, .option, .shift]).isEmpty else {
                    return .ignored
                }
                onActivate()
                return .handled
            }

        layout(AnyView(heading.accessibilityFocused($headingFocused)), AnyView(focusTarget))
            .defaultFocus($closeFocused, initiallyFocusClose && !voiceOverEnabled)
            .task {
                await Task.yield()
                guard !Task.isCancelled else { return }
                if voiceOverEnabled {
                    headingFocused = true
                } else if initiallyFocusClose {
                    closeFocused = true
                }
            }
    }
}

/// A button that toggles the binding passed to `Dialog` and exposes its expanded state.
/// Use the dialog's `onDismiss` callback if the caller needs to explicitly restore keyboard focus.
public struct DialogTrigger<Label: View>: View {
    @Binding private var isPresented: Bool
    private let label: Label

    public init(isPresented: Binding<Bool>, @ViewBuilder label: () -> Label) {
        self._isPresented = isPresented
        self.label = label()
    }

    public var body: some View {
        Button { isPresented.toggle() } label: { label }
            .accessibilityValue(isPresented ? Text("Expanded") : Text("Collapsed"))
    }
}

public extension DialogTrigger where Label == Text {
    init(_ title: String, isPresented: Binding<Bool>) {
        self.init(isPresented: isPresented) { Text(title) }
    }
}

/// Dismisses the containing dialog when activated from its content or footer.
public struct DialogClose<Label: View>: View {
    @Environment(\.dialogCloseAction) private var dismiss
    private let label: Label

    public init(@ViewBuilder label: () -> Label) {
        self.label = label()
    }

    public var body: some View {
        Button { dismiss?() } label: { label }
            .disabled(dismiss == nil)
    }
}

public extension DialogClose where Label == Text {
    init(_ title: String) {
        self.init { Text(title) }
    }
}

private struct DialogCloseActionKey: EnvironmentKey {
    static let defaultValue: (@MainActor () -> Void)? = nil
}

private extension EnvironmentValues {
    var dialogCloseAction: (@MainActor () -> Void)? {
        get { self[DialogCloseActionKey.self] }
        set { self[DialogCloseActionKey.self] = newValue }
    }
}
