import SwiftUI
#if os(macOS)
import AppKit
#endif

public struct Sheet<SheetContent: View>: ViewModifier {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ScaledMetric(relativeTo: .body) private var titleSize: CGFloat = 16
    @ScaledMetric(relativeTo: .subheadline) private var descriptionSize: CGFloat = 14
    @Binding private var isPresented: Bool
    @State private var edgePresentation: UUID?
    @State private var legacyContentHeight: CGFloat?
    @State private var legacyChromeHeight: CGFloat = 0
    #if os(macOS)
    @State private var edgeDismissalTask: Task<Void, Never>?
    @State private var edgeDismissalNotification: DispatchWorkItem?
    @State private var panelAttachment = EdgeSheetPanelAttachment.Tracker()
    #endif

    private let transitionDuration: TimeInterval = 0.20
    private let title: String
    private let description: String?
    private let edge: Edge?
    private let onDismiss: () -> Void
    private let footer: AnyView?
    private let sheetContent: () -> SheetContent
    private var panelHeightLimit: CGFloat?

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
        self.init(isPresented: isPresented, title: title, description: nil, edge: nil,
                  onDismiss: onDismiss, footer: nil, content: content)
    }

    /// Positions the sheet on a logical edge. Apply to a container that fills the presentation area.
    public init(
        isPresented: Binding<Bool>,
        title: String,
        description: String? = nil,
        side: Edge,
        onDismiss: @escaping () -> Void = {},
        @ViewBuilder content: @escaping () -> SheetContent
    ) {
        self.init(isPresented: isPresented, title: title, description: description, edge: side,
                  onDismiss: onDismiss, footer: nil, content: content)
    }

    /// Adds a footer that stays visible when the content scrolls.
    public init<Footer: View>(
        isPresented: Binding<Bool>,
        title: String,
        description: String? = nil,
        side: Edge,
        onDismiss: @escaping () -> Void = {},
        @ViewBuilder footer: () -> Footer,
        @ViewBuilder content: @escaping () -> SheetContent
    ) {
        self.init(isPresented: isPresented, title: title, description: description, edge: side,
                  onDismiss: onDismiss, footer: AnyView(footer()), content: content)
    }

    private init(
        isPresented: Binding<Bool>, title: String, description: String?, edge: Edge?,
        onDismiss: @escaping () -> Void, footer: AnyView?, @ViewBuilder content: @escaping () -> SheetContent
    ) {
        self._isPresented = isPresented
        self.title = title
        self.description = description
        self.edge = edge
        self.onDismiss = onDismiss
        self.footer = footer
        self.sheetContent = content
    }

    /// Caps an edge presentation's height. Side panels remain anchored to the top corner.
    /// The body scrolls when content exceeds the available space.
    public func maximumPanelHeight(_ height: CGFloat) -> Self {
        var sheet = self
        sheet.panelHeightLimit = height.isFinite && height > 0 ? height : nil
        return sheet
    }

    public func body(content: Content) -> some View {
        AnyView(sheetBody(content: content))
    }

    @ViewBuilder
    private func sheetBody(content: Content) -> some View {
        let palette = theme.palette(for: colorScheme)
        if let edge {
            let blocksBackground = isPresented || edgePresentation != nil
            animateEdge(content
                .disabled(blocksBackground)
                .allowsHitTesting(!blocksBackground)
                .accessibilityHidden(blocksBackground)
                .compositingGroup()
                .blur(radius: isPresented && !reduceTransparency ? 4 : 0)
                .animation(backdropAnimation, value: isPresented)
                .overlay(edgeOverlay(edge: edge, palette: palette)))
                .onAppear {
                    if isPresented { beginEdgePresentation() }
                }
                .onChange(of: isPresented) { presented in
                    if presented {
                        beginEdgePresentation()
                    } else {
                        #if os(macOS)
                        if let presentation = edgePresentation {
                            finishEdgePresentationAfterPanelDetach(presentation)
                        }
                        #endif
                    }
                }
                .onChange(of: edgePresentation) { presentation in
                    guard presentation == nil, !isPresented else { return }
                    #if os(macOS)
                    notifyEdgeDismissalAfterEnablingBackground()
                    #else
                    onDismiss()
                    #endif
                }
        } else {
            systemSheetBody(content: content)
        }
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

    private var edgeAnimation: Animation? {
        guard !reduceMotion else { return nil }
        return theme.preset == .nova
            ? .timingCurve(0.4, 0, 0.2, 1, duration: transitionDuration)
            : .easeInOut(duration: transitionDuration)
    }

    private var backdropAnimation: Animation? {
        guard !reduceMotion else { return nil }
        return theme.preset == .nova ? .timingCurve(0.4, 0, 0.2, 1, duration: 0.15) : edgeAnimation
    }

    private var backdropTransition: AnyTransition {
        guard let backdropAnimation else { return .identity }
        return .opacity.animation(backdropAnimation)
    }

    private func beginEdgePresentation() {
        edgePresentation = UUID()
        #if os(macOS)
        edgeDismissalTask?.cancel()
        edgeDismissalTask = nil
        edgeDismissalNotification?.cancel()
        edgeDismissalNotification = nil
        #endif
    }

    @ViewBuilder
    private func animateEdge<Panel: View>(_ content: Panel) -> some View {
        let animated = content.animation(edgeAnimation, value: isPresented)
        #if os(macOS)
        animated
        #else
        if #available(iOS 17, *) {
            animated.transaction(value: isPresented) { transaction in
                guard !isPresented, let presentation = edgePresentation else { return }
                transaction.addAnimationCompletion(criteria: .removed) {
                    notifyEdgeDismissal(of: presentation)
                }
            }
        } else {
            animated
        }
        #endif
    }

    private func finishLegacyEdgePresentation() {
        #if os(iOS)
        if #available(iOS 17, *) { return }
        guard !isPresented, let presentation = edgePresentation else { return }
        let delay = reduceMotion ? 0 : transitionDuration
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            notifyEdgeDismissal(of: presentation)
        }
        #endif
    }

    #if os(macOS)
    private func notifyEdgeDismissalAfterEnablingBackground() {
        edgeDismissalNotification?.cancel()
        let notification = DispatchWorkItem { [self] in
            edgeDismissalNotification = nil
            guard !isPresented, edgePresentation == nil else { return }
            onDismiss()
        }
        edgeDismissalNotification = notification
        // Let SwiftUI apply the enabled state before the callback restores keyboard focus.
        DispatchQueue.main.async(execute: notification)
    }

    private func finishEdgePresentationAfterPanelDetach(_ presentation: UUID) {
        edgeDismissalTask?.cancel()
        let panel = panelAttachment.view
        edgeDismissalTask = Task { @MainActor in
            // The binding can close without an animation completion. AppKit owns panel removal.
            await panel?.waitUntilDetached()
            guard !Task.isCancelled, !isPresented, edgePresentation == presentation else { return }
            edgeDismissalTask = nil
            edgePresentation = nil
        }
    }
    #else
    private func notifyEdgeDismissal(of presentation: UUID) {
        DispatchQueue.main.async {
            guard !isPresented, edgePresentation == presentation else { return }
            edgePresentation = nil
        }
    }
    #endif

    private var backdrop: some View {
        Color.black.opacity(0.10)
            .onTapGesture(perform: closeFromBackdrop)
            .accessibilityHidden(true)
    }

    private func edgeOverlay(edge: Edge, palette: Palette) -> some View {
        // Keep one panel subtree when the caller changes the theme.
        GeometryReader { geometry in
            ZStack(alignment: panelAlignment(for: edge)) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {}
                    .allowsHitTesting(edgePresentation != nil && !isPresented)
                    .accessibilityHidden(true)
                if isPresented {
                    backdrop
                        .transition(backdropTransition)
                        .zIndex(1)
                }
                if isPresented {
                    panelSurface(edge: edge, size: geometry.size, palette: palette)
                        .environment(\.layoutDirection, layoutDirection)
                        .transition(edgePanelTransition(edge))
                        .environment(\.layoutDirection, theme.preset == .nova ? .leftToRight : layoutDirection)
                        .zIndex(2)
                        .onDisappear(perform: finishLegacyEdgePresentation)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func edgePanelTransition(_ edge: Edge) -> AnyTransition {
        guard !reduceMotion else { return .identity }
        guard theme.preset == .nova else { return .move(edge: edge) }
        // shadcn's 2.5rem offset uses a 16 CSS px root, mapped to logical points.
        let distance: CGFloat = 2.5 * 16
        // The animation layer uses physical coordinates; the panel keeps its own reading direction.
        let towardTrailing = layoutDirection == .rightToLeft ? -distance : distance
        let offset: CGSize
        switch edge {
        case .top: offset = CGSize(width: 0, height: -distance)
        case .bottom: offset = CGSize(width: 0, height: distance)
        case .leading: offset = CGSize(width: -towardTrailing, height: 0)
        case .trailing: offset = CGSize(width: towardTrailing, height: 0)
        }
        // The panel uses the enclosing edge transaction so its removal is tracked.
        return .offset(offset).combined(with: .opacity)
    }

    private func panelSurface(edge: Edge, size: CGSize, palette: Palette) -> some View {
        let horizontal = edge == .leading || edge == .trailing
        let edgeWidth = size.width * 0.75
        let width = horizontal ? (size.width >= 640 ? min(edgeWidth, 384) : edgeWidth) : size.width

        let height = min(size.height, panelHeightLimit ?? size.height)
        return panelDimensions(width: max(1, width), height: height, fullHeight: horizontal) {
            styledPanel(palette, fullHeight: horizontal, height: height)
        }
            #if os(macOS)
            .background(
                EdgeSheetPanelAttachment(tracker: panelAttachment)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            )
            #endif
            .background(palette.card)
            .overlay(
                Rectangle().fill(palette.border)
                    .frame(width: horizontal ? 1 : nil, height: horizontal ? nil : 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true),
                alignment: borderAlignment(for: edge)
            )
            .compositingGroup()
            .shadow(color: .black.opacity(0.12), radius: 8)
    }

    @ViewBuilder
    private func panelDimensions<Panel: View>(
        width: CGFloat, height: CGFloat, fullHeight: Bool, @ViewBuilder panel: () -> Panel
    ) -> some View {
        if fullHeight {
            panel().frame(width: width, height: height)
        } else if #available(iOS 16, macOS 13, *) {
            EdgeSheetPanelLayout(width: width, heightLimit: height) { panel() }
        } else {
            panel().frame(width: width)
        }
    }

    private func panelAlignment(for edge: Edge) -> Alignment {
        switch edge {
        case .top: return .top
        case .bottom: return .bottom
        case .leading: return .topLeading
        case .trailing: return .topTrailing
        }
    }

    private func borderAlignment(for edge: Edge) -> Alignment {
        switch edge {
        case .top: return .bottom
        case .bottom: return .top
        case .leading: return .trailing
        case .trailing: return .leading
        }
    }

    private func styledPanel(_ palette: Palette, fullHeight: Bool, height: CGFloat) -> some View {
        let heading = Text(title)
            .font(.system(size: titleSize, weight: .medium))
            .accessibilityAddTraits(.isHeader)
        let closeControl = Button(action: close) {
            Image(systemName: "xmark")
                .font(.system(size: 12))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .foregroundColor(palette.mutedForeground)
        .accessibilityLabel(Text("Close"))
        .keyboardShortcut(.cancelAction)

        return Group {
            if #available(iOS 17, macOS 14, *) {
                FoundationPresentationFocus(heading: heading, close: closeControl, onActivate: close) { heading, close in
                    regions(heading: heading, close: close, palette: palette, fullHeight: fullHeight, height: height)
                }
            } else {
                regions(heading: heading, close: closeControl, palette: palette, fullHeight: fullHeight, height: height)
            }
        }
        .foregroundColor(palette.foreground)
        .accentColor(palette.primary)
        .accessibilityElement(children: .contain)
        .environment(\.sheetCloseAction, close)
        .accessibilityAction(.escape) { close() }
    }

    private func regions<Heading: View, Close: View>(
        heading: Heading, close: Close, palette: Palette, fullHeight: Bool, height: CGFloat
    ) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                heading.padding(.trailing, 28)
                if let description {
                    Text(description)
                        .font(.system(size: descriptionSize))
                        .foregroundColor(palette.mutedForeground)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .overlay(close, alignment: .topTrailing)
            .background(legacyChromeMeasurement)
            .layoutPriority(1)

            let content = sheetContent()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            if fullHeight {
                ScrollView { content }
            } else if #available(iOS 16, macOS 13, *) {
                ViewThatFits(in: .vertical) {
                    content.fixedSize(horizontal: false, vertical: true)
                    ScrollView { content }
                }
            } else {
                ScrollView {
                    content.background(
                        GeometryReader { geometry in
                            Color.clear.preference(key: SheetContentHeight.self, value: geometry.size.height)
                        }
                    )
                }
                .frame(height: min(legacyContentHeight ?? height, max(0, height - legacyChromeHeight)))
                .onPreferenceChange(SheetContentHeight.self) { [measuredHeight = $legacyContentHeight] height in
                    if height > 0 { measuredHeight.wrappedValue = height }
                }
            }

            if let footer {
                footer
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(legacyChromeMeasurement)
                    .layoutPriority(1)
            }
        }
        .onPreferenceChange(SheetChromeHeight.self) { [measuredHeight = $legacyChromeHeight] height in
            measuredHeight.wrappedValue = height
        }
    }

    @ViewBuilder
    private var legacyChromeMeasurement: some View {
        if #available(iOS 16, macOS 13, *) {
            EmptyView()
        } else {
            GeometryReader { geometry in
                Color.clear.preference(key: SheetChromeHeight.self, value: geometry.size.height)
            }
        }
    }

    private func closeFromBackdrop() {
        guard isPresented else { return }
        #if os(macOS)
        let event = NSApp.currentEvent
        let window = event?.window ?? NSApp.keyWindow
        let editor = window?.firstResponder as? NSTextView
        let editorDelegate = editor?.delegate
        let request = {
            close()
            // A controlled binding may decline dismissal. Keep its editor active in that case.
            if !isPresented, let window, let editor, editor.isFieldEditor,
               window.firstResponder === editor, editor.delegate === editorDelegate {
                window.makeFirstResponder(window.contentView)
            }
        }
        withAnimation(edgeAnimation) { request() }
        #else
        close()
        #endif
    }

    private func close() {
        if isPresented { isPresented = false }
    }
}

#if os(macOS)
private struct EdgeSheetPanelAttachment: NSViewRepresentable {
    @MainActor
    final class Tracker {
        weak var view: AttachmentView?
    }

    final class AttachmentView: NSView {
        private var detachWaiters: [UUID: AsyncStream<Void>.Continuation] = [:]

        func waitUntilDetached() async {
            guard window != nil, !Task.isCancelled else { return }
            let id = UUID()
            let (stream, continuation) = AsyncStream<Void>.makeStream()
            detachWaiters[id] = continuation
            defer { detachWaiters.removeValue(forKey: id) }
            var iterator = stream.makeAsyncIterator()
            _ = await iterator.next()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                for waiter in detachWaiters.values { waiter.finish() }
                detachWaiters.removeAll()
            }
        }
    }

    let tracker: Tracker

    func makeNSView(context: Context) -> AttachmentView {
        let view = AttachmentView()
        tracker.view = view
        return view
    }

    func updateNSView(_ nsView: AttachmentView, context: Context) {}
}
#endif

@available(iOS 16, macOS 13, *)
private struct EdgeSheetPanelLayout: Layout {
    let width: CGFloat
    let heightLimit: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let panel = subviews.first else { return .zero }
        let fittingSize = panel.sizeThatFits(ProposedViewSize(width: width, height: heightLimit))
        return CGSize(width: width, height: min(fittingSize.height, heightLimit))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                              proposal: ProposedViewSize(width: width, height: bounds.height))
    }
}

private struct SheetChromeHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value += nextValue()
    }
}

private struct SheetContentHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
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
