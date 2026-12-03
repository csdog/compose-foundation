import SwiftUI
#if os(macOS)
import AppKit
#endif

public struct Sheet<SheetContent: View>: ViewModifier {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.sheetTriggerFocusContext) private var enclosingTriggerFocus
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ScaledMetric(relativeTo: .body) private var titleSize: CGFloat = 16
    @ScaledMetric(relativeTo: .subheadline) private var descriptionSize: CGFloat = 14
    @Binding private var isPresented: Bool
    @State private var edgePresentation: UUID?
    @State private var triggerFocus = SheetTriggerFocusScope()
    @State private var novaHostShield = false
    @State private var novaShieldRelease: Task<Void, Never>?
    #if os(macOS)
    @State private var backdropDismissal: (presentation: UUID, attempt: UUID)?
    @State private var pendingBackdropClose: UUID?
    #endif

    private let transitionDuration: TimeInterval = 0.20
    private let title: String
    private let description: String?
    private let edge: Edge?
    private let onDismiss: () -> Void
    private let footer: AnyView?
    private let sheetContent: () -> SheetContent
    private var panelHeightLimit: CGFloat?
    private var showsCloseButton = true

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

    /// Caps an edge presentation's height. Its body scrolls when content exceeds the available space.
    public func maximumPanelHeight(_ height: CGFloat) -> Self {
        var sheet = self
        sheet.panelHeightLimit = height.isFinite && height > 0 ? height : nil
        return sheet
    }

    /// Controls the built-in close button on edge sheets. Escape and backdrop dismissal stay available.
    public func showCloseButton(_ shown: Bool) -> Self {
        var sheet = self
        sheet.showsCloseButton = shown
        return sheet
    }

    @ViewBuilder
    public func body(content: Content) -> some View {
        let palette = theme.palette(for: colorScheme)
        if let edge {
            animateEdge(content
                .environment(\.sheetTriggerFocusContext, SheetTriggerFocusContext(
                    presented: $isPresented, scope: triggerFocus, parent: enclosingTriggerFocus
                ))
                .disabled(isPresented)
                .allowsHitTesting(!isPresented && (theme.preset != .nova || !novaHostShield))
                .accessibilityHidden(isPresented)
                .compositingGroup()
                .blur(radius: isPresented && !reduceTransparency ? 4 : 0)
                .overlay(Group {
                    if theme.preset == .nova {
                        novaEdgeOverlay(edge: edge, palette: palette)
                    } else {
                        standardEdgeOverlay(edge: edge, palette: palette)
                    }
                }))
                .onAppear {
                    if isPresented { beginEdgePresentation() }
                }
                .onChange(of: isPresented) { presented in
                    #if os(macOS)
                    pendingBackdropClose = nil
                    #endif
                    if presented { beginEdgePresentation() }
                }
                .onDisappear {
                    triggerFocus.reset()
                    #if os(macOS)
                    pendingBackdropClose = nil
                    #endif
                }
        } else {
            content.sheet(isPresented: $isPresented, onDismiss: onDismiss) {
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
                .accessibilityAction(.escape) { close() }
            }
        }
    }

    private var edgeAnimation: Animation? {
        reduceMotion ? nil : .easeInOut(duration: transitionDuration)
    }

    private func beginEdgePresentation() {
        let presentation = UUID()
        edgePresentation = presentation
        triggerFocus.beginPresentation(presentation)
        #if os(macOS)
        backdropDismissal = nil
        #endif
    }

    @ViewBuilder
    private func animateEdge<Panel: View>(_ content: Panel) -> some View {
        let animated = content.animation(edgeAnimation, value: isPresented)
        if #available(iOS 17, macOS 14, *) {
            animated.transaction(value: isPresented) { transaction in
                guard !isPresented, let presentation = edgePresentation else { return }
                #if os(macOS)
                guard backdropDismissal?.presentation != presentation else { return }
                #endif
                transaction.addAnimationCompletion(criteria: .removed) {
                    notifyEdgeDismissal(of: presentation)
                }
            }
        } else {
            animated
        }
    }

    private func standardEdgeOverlay(edge: Edge, palette: Palette) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: panelAlignment(for: edge)) {
                if isPresented {
                    backdrop
                        .transition(.opacity)
                        .zIndex(1)
                }
                if isPresented {
                    panelSurface(edge: edge, size: geometry.size, palette: palette)
                        .transition(.move(edge: edge))
                        .zIndex(2)
                        .onDisappear(perform: finishLegacyEdgePresentation)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func finishLegacyEdgePresentation() {
        if #available(iOS 17, macOS 14, *) { return }
        guard !isPresented, let presentation = edgePresentation else { return }
        let delay = reduceMotion ? 0 : transitionDuration
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            notifyEdgeDismissal(of: presentation)
        }
    }

    private func notifyEdgeDismissal(of presentation: UUID) {
        DispatchQueue.main.async {
            guard edgePresentation == presentation else { return }
            #if os(macOS)
            if backdropDismissal?.presentation == presentation { backdropDismissal = nil }
            #endif
            guard !isPresented else { return }
            edgePresentation = nil
            triggerFocus.restoreTrigger()
            #if SHEET_TRIGGER_FOCUS_TRACE
            sheetTriggerFocusTrace("before caller onDismiss presentation=\(presentation)")
            #endif
            onDismiss()
            #if SHEET_TRIGGER_FOCUS_TRACE
            sheetTriggerFocusTrace("after caller onDismiss presentation=\(presentation)")
            #endif
        }
    }

    private var backdrop: some View {
        Color.black.opacity(0.10)
            .onTapGesture(perform: closeFromBackdrop)
            .accessibilityHidden(true)
    }

    private func novaEdgeOverlay(edge: Edge, palette: Palette) -> some View {
        // Keep the parent present so SwiftUI can run each child's transition.
        GeometryReader { geometry in
            ZStack {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {}
                    .allowsHitTesting(novaHostShield && !isPresented)
                    .accessibilityHidden(true)
                if isPresented {
                    backdrop
                        .transition(reduceMotion ? .identity : .opacity.animation(.easeInOut(duration: 0.15)))
                        .zIndex(1)
                }
                if isPresented {
                    positionedPanel(panelSurface(edge: edge, size: geometry.size, palette: palette), edge: edge)
                        .transition(novaPanelTransition(edge))
                        .zIndex(2)
                        .onDisappear(perform: finishLegacyEdgePresentation)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { novaHostShield = isPresented }
        .onChange(of: isPresented, perform: updateNovaHostShield)
        .onDisappear { novaShieldRelease?.cancel() }
    }

    private func updateNovaHostShield(_ presented: Bool) {
        novaShieldRelease?.cancel()
        if presented || reduceMotion {
            novaHostShield = presented
            return
        }
        // The scrim fades before the panel finishes. Block host taps until the panel's exit ends.
        novaShieldRelease = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: UInt64(transitionDuration * 1_000_000_000)) }
            catch { return }
            guard !Task.isCancelled, !isPresented else { return }
            novaHostShield = false
        }
    }

    private func novaPanelTransition(_ edge: Edge) -> AnyTransition {
        guard !reduceMotion else { return .identity }
        // shadcn's 2.5rem offset uses a 16 CSS px root, mapped to logical points.
        let distance: CGFloat = 2.5 * 16
        // SwiftUI mirrors horizontal transitions for the layout direction.
        let offset: CGSize
        switch edge {
        case .top: offset = CGSize(width: 0, height: -distance)
        case .bottom: offset = CGSize(width: 0, height: distance)
        case .leading: offset = CGSize(width: -distance, height: 0)
        case .trailing: offset = CGSize(width: distance, height: 0)
        }
        // The panel uses the enclosing edge transaction so its removal is tracked.
        return .offset(offset).combined(with: .opacity)
    }

    private func panelSurface(edge: Edge, size: CGSize, palette: Palette) -> some View {
        let horizontal = edge == .leading || edge == .trailing
        let edgeWidth = size.width * 0.75
        let width = horizontal ? (size.width >= 640 ? min(edgeWidth, 384) : edgeWidth) : size.width

        let height = min(size.height, panelHeightLimit ?? size.height)
        return styledPanel(palette, fullHeight: horizontal)
            .frame(width: max(1, width), height: horizontal ? height : nil)
            .frame(maxHeight: horizontal ? nil : height)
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

    private func positionedPanel<Panel: View>(_ panel: Panel, edge: Edge) -> some View {
        panel.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: panelAlignment(for: edge))
    }

    private func panelAlignment(for edge: Edge) -> Alignment {
        switch edge {
        case .top: return .top
        case .bottom: return .bottom
        case .leading: return .leading
        case .trailing: return .trailing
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

    private func styledPanel(_ palette: Palette, fullHeight: Bool) -> some View {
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
            if !showsCloseButton {
                regions(heading: dismissibleHeading(heading), close: EmptyView(),
                        palette: palette, fullHeight: fullHeight)
                    .background(
                        Button("Close") {
                            if isPresented { close() }
                        }
                            .buttonStyle(PlainButtonStyle())
                            .keyboardShortcut(.cancelAction)
                            .frame(width: 0, height: 0)
                            .opacity(0)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    )
            } else if #available(iOS 17, macOS 14, *) {
                FoundationPresentationFocus(heading: heading, close: closeControl, onActivate: close) { heading, close in
                    regions(heading: heading, close: close, palette: palette, fullHeight: fullHeight)
                }
            } else {
                regions(heading: heading, close: closeControl, palette: palette, fullHeight: fullHeight)
            }
        }
        .foregroundColor(palette.foreground)
        .accentColor(palette.primary)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { close() }
    }

    @ViewBuilder
    private func dismissibleHeading<Heading: View>(_ heading: Heading) -> some View {
        if #available(iOS 15, macOS 12, *) {
            heading.modifier(SheetHeadingFocus())
        } else {
            heading
        }
    }

    private func regions<Heading: View, Close: View>(
        heading: Heading, close: Close, palette: Palette, fullHeight: Bool
    ) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                heading.padding(.trailing, showsCloseButton ? 28 : 0)
                if let description {
                    Text(description)
                        .font(.system(size: descriptionSize))
                        .foregroundColor(palette.mutedForeground)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .overlay(close, alignment: .topTrailing)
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
                ScrollView { content }
            }

            if let footer {
                footer
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .layoutPriority(1)
            }
        }
    }

    private func closeFromBackdrop() {
        guard isPresented else { return }
        #if os(macOS)
        guard pendingBackdropClose == nil else { return }
        let request = UUID()
        pendingBackdropClose = request
        let clickWindow = NSApplication.shared.currentEvent.flatMap { event -> NSWindow? in
            guard event.type == .leftMouseDown || event.type == .leftMouseUp else { return nil }
            return event.window
        }
        // Let AppKit finish routing the click. Only the originating window may end editing.
        DispatchQueue.main.async { [weak clickWindow] in
            guard pendingBackdropClose == request else { return }
            pendingBackdropClose = nil
            guard isPresented else { return }
            finishBackdropClose(in: clickWindow)
        }
        #else
        close()
        #endif
    }

    #if os(macOS)
    private func finishBackdropClose(in window: NSWindow?) {
        if #available(macOS 14, *), let presentation = edgePresentation {
            guard backdropDismissal?.presentation != presentation else { return }
            let attempt = UUID()
            backdropDismissal = (presentation, attempt)
            foundationEndEditingBeforeBackdropDismissal(in: window)
            withAnimation(edgeAnimation, completionCriteria: .removed, {
                close()
                // Let a later accepted close register its own completion if the binding declined.
                if isPresented { backdropDismissal = nil }
            }, completion: {
                guard backdropDismissal?.attempt == attempt else { return }
                notifyEdgeDismissal(of: presentation)
            })
            return
        }
        foundationEndEditingBeforeBackdropDismissal(in: window)
        close()
    }
    #endif

    private func close() {
        #if os(macOS)
        pendingBackdropClose = nil
        #endif
        isPresented = false
    }
}

@available(iOS 15, macOS 12, *)
private struct SheetHeadingFocus: ViewModifier {
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @AccessibilityFocusState(for: .voiceOver) private var headingAccessibilityFocused: Bool
    @FocusState private var headingKeyboardFocused: Bool

    func body(content: Content) -> some View {
        keyboardTarget(content.accessibilityFocused($headingAccessibilityFocused))
            .task {
                await Task.yield()
                guard !Task.isCancelled else { return }
                if voiceOverEnabled {
                    headingAccessibilityFocused = true
                } else {
                    headingKeyboardFocused = true
                }
            }
    }

    @ViewBuilder
    private func keyboardTarget<Heading: View>(_ heading: Heading) -> some View {
        if #available(iOS 17, macOS 14, *) {
            #if os(macOS)
            heading.focusable(interactions: [.edit, .activate]).focused($headingKeyboardFocused)
            #else
            heading.focusable(interactions: .activate).focused($headingKeyboardFocused)
            #endif
        } else {
            #if os(macOS)
            heading.focusable().focused($headingKeyboardFocused)
            #else
            heading
            #endif
        }
    }
}

/// A button that toggles the same presentation binding used by a `Sheet`.
public struct SheetTrigger<Label: View>: View {
    @Environment(\.sheetTriggerFocusContext) private var focusContext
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

    @ViewBuilder
    public var body: some View {
        if #available(iOS 15, macOS 12, *), let focusContext {
            #if SHEET_TRIGGER_FOCUS_CONCRETE || SHEET_TRIGGER_FOCUS_EXPLICIT
            if #available(iOS 17, macOS 14, *) {
                SheetRestoringTrigger(presented: $isPresented, context: focusContext) { action, focus in
                    auditButton(action: action, focus: focus)
                }
            } else {
                button { isPresented.toggle() }
            }
            #else
            SheetRestoringTrigger(presented: $isPresented, context: focusContext) { action in
                button(action: action)
            }
            #endif
        } else {
            button { isPresented.toggle() }
        }
    }

    #if SHEET_TRIGGER_FOCUS_CONCRETE || SHEET_TRIGGER_FOCUS_EXPLICIT
    @available(iOS 17, macOS 14, *)
    @ViewBuilder
    private func auditButton(action: @escaping () -> Void, focus: FocusState<Bool>.Binding) -> some View {
        let button = Button(action: action) { label }
        #if SHEET_TRIGGER_FOCUS_EXPLICIT
        let target = button.focusable(interactions: .activate).focused(focus)
        #else
        let target = button.focused(focus)
        #endif
        let control = target.accessibilityValue(isPresented ? Text("Expanded") : Text("Collapsed"))
        if usesDefaultStyle {
            control.buttonStyle(Shadcn.ButtonStyle())
        } else {
            control
        }
    }
    #endif

    @ViewBuilder
    private func button(action: @escaping () -> Void) -> some View {
        let button = Button(action: action) { label }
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

#if SHEET_TRIGGER_FOCUS_TRACE
private func sheetTriggerFocusTrace(_ message: String) {
    print("SHEET_TRIGGER_TRACE \(ProcessInfo.processInfo.systemUptime) \(message)")
}
#endif

@MainActor
private final class SheetTriggerFocusTarget {
    var restore: (() -> Void)?
}

@MainActor
private final class SheetTriggerFocusScope {
    private weak var openingTrigger: SheetTriggerFocusTarget?
    private weak var presentedTrigger: SheetTriggerFocusTarget?
    private var presentation: UUID?
    private var hostGeneration = UUID()

    struct Opening {
        let presentation: UUID?
        let hostGeneration: UUID
    }

    func observeOpening() -> Opening {
        // A previously accepted but coalesced opening is no longer attributable while closed.
        #if SHEET_TRIGGER_FOCUS_TRACE
        sheetTriggerFocusTrace("observed scope=\(ObjectIdentifier(self)) presentation=\(String(describing: presentation)) " +
                               "oldPending=\(String(describing: openingTrigger.map { ObjectIdentifier($0) }))")
        #endif
        openingTrigger = nil
        return Opening(presentation: presentation, hostGeneration: hostGeneration)
    }

    func claimOpening(from trigger: SheetTriggerFocusTarget, observed: Opening) {
        #if SHEET_TRIGGER_FOCUS_TRACE
        sheetTriggerFocusTrace("claim scope=\(ObjectIdentifier(self)) target=\(ObjectIdentifier(trigger)) " +
                               "liveHost=\(hostGeneration == observed.hostGeneration) " +
                               "beganInline=\(presentation != nil && presentation != observed.presentation)")
        #endif
        guard hostGeneration == observed.hostGeneration else { return }
        if let presentation, presentation != observed.presentation {
            // A synchronous binding may let SwiftUI begin the presentation before its setter returns.
            presentedTrigger = trigger
        } else {
            openingTrigger = trigger
        }
    }

    func beginPresentation(_ presentation: UUID) {
        self.presentation = presentation
        presentedTrigger = openingTrigger
        openingTrigger = nil
        #if SHEET_TRIGGER_FOCUS_TRACE
        sheetTriggerFocusTrace("begin scope=\(ObjectIdentifier(self)) presentation=\(presentation) " +
                               "target=\(String(describing: presentedTrigger.map { ObjectIdentifier($0) }))")
        #endif
    }

    func restoreTrigger() {
        let restore = presentedTrigger?.restore
        #if SHEET_TRIGGER_FOCUS_TRACE
        sheetTriggerFocusTrace("restore scope=\(ObjectIdentifier(self)) presentation=\(String(describing: presentation)) " +
                               "target=\(String(describing: presentedTrigger.map { ObjectIdentifier($0) })) registered=\(restore != nil)")
        #endif
        presentedTrigger = nil
        presentation = nil
        // Request focus before the caller's onDismiss so the caller can choose a different target.
        restore?()
    }

    func reset() {
        #if SHEET_TRIGGER_FOCUS_TRACE
        sheetTriggerFocusTrace("host reset scope=\(ObjectIdentifier(self))")
        #endif
        openingTrigger = nil
        presentedTrigger = nil
        presentation = nil
        hostGeneration = UUID()
    }
}

@MainActor
private final class SheetTriggerFocusContext {
    let presented: Binding<Bool>
    let scope: SheetTriggerFocusScope
    let parent: SheetTriggerFocusContext?

    init(presented: Binding<Bool>, scope: SheetTriggerFocusScope, parent: SheetTriggerFocusContext?) {
        self.presented = presented
        self.scope = scope
        self.parent = parent
    }

    func toggle(_ binding: Binding<Bool>, from trigger: SheetTriggerFocusTarget) {
        guard !binding.wrappedValue else {
            binding.wrappedValue = false
            return
        }

        var observed: [(context: SheetTriggerFocusContext, opening: SheetTriggerFocusScope.Opening)] = []
        var ancestor: SheetTriggerFocusContext? = self
        while let context = ancestor {
            if !context.presented.wrappedValue {
                observed.append((context, context.scope.observeOpening()))
            }
            ancestor = context.parent
        }

        binding.wrappedValue = true
        guard binding.wrappedValue else {
            #if SHEET_TRIGGER_FOCUS_TRACE
            sheetTriggerFocusTrace("trigger binding declined target=\(ObjectIdentifier(trigger))")
            #endif
            return
        }
        // Bindings do not expose identity. Attribute only one observed enclosing presentation.
        let opened = observed.filter { $0.context.presented.wrappedValue }
        #if SHEET_TRIGGER_FOCUS_TRACE
        sheetTriggerFocusTrace("activation target=\(ObjectIdentifier(trigger)) observed=\(observed.count) " +
                               "opened=\(opened.map { ObjectIdentifier($0.context.scope) })")
        #endif
        guard opened.count == 1, let match = opened.first else { return }
        match.context.scope.claimOpening(from: trigger, observed: match.opening)
    }
}

private struct SheetTriggerFocusContextKey: EnvironmentKey {
    static let defaultValue: SheetTriggerFocusContext? = nil
}

private extension EnvironmentValues {
    var sheetTriggerFocusContext: SheetTriggerFocusContext? {
        get { self[SheetTriggerFocusContextKey.self] }
        set { self[SheetTriggerFocusContextKey.self] = newValue }
    }
}

@available(iOS 15, macOS 12, *)
private struct SheetRestoringTrigger<Control: View>: View {
    let presented: Binding<Bool>
    let context: SheetTriggerFocusContext
    #if SHEET_TRIGGER_FOCUS_CONCRETE || SHEET_TRIGGER_FOCUS_EXPLICIT
    let control: (@escaping () -> Void, FocusState<Bool>.Binding) -> Control
    #else
    let control: (@escaping () -> Void) -> Control
    #endif
    @FocusState private var focused: Bool
    @State private var target = SheetTriggerFocusTarget()

    var body: some View {
        focusControl
            .onAppear {
                let focus = $focused
                #if SHEET_TRIGGER_FOCUS_TRACE
                let identifier = ObjectIdentifier(target)
                sheetTriggerFocusTrace("target mounted target=\(identifier) FocusState=\(focus.wrappedValue)")
                #endif
                target.restore = {
                    #if SHEET_TRIGGER_FOCUS_TRACE
                    sheetTriggerFocusTrace("focus request before target=\(identifier) FocusState=\(focus.wrappedValue)")
                    #endif
                    focus.wrappedValue = true
                    #if SHEET_TRIGGER_FOCUS_TRACE
                    sheetTriggerFocusTrace("focus request after target=\(identifier) FocusState=\(focus.wrappedValue)")
                    #endif
                }
            }
            .onDisappear {
                #if SHEET_TRIGGER_FOCUS_TRACE
                sheetTriggerFocusTrace("target unmounted target=\(ObjectIdentifier(target)) FocusState=\(focused)")
                #endif
                target.restore = nil
            }
            #if SHEET_TRIGGER_FOCUS_TRACE
            .onChange(of: focused) { value in
                sheetTriggerFocusTrace("FocusState changed target=\(ObjectIdentifier(target)) value=\(value)")
            }
            #endif
    }

    private var focusControl: some View {
        #if SHEET_TRIGGER_FOCUS_CONCRETE || SHEET_TRIGGER_FOCUS_EXPLICIT
        control({ context.toggle(presented, from: target) }, $focused)
        #else
        control { context.toggle(presented, from: target) }.focused($focused)
        #endif
    }
}
