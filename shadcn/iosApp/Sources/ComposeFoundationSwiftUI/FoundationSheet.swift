import SwiftUI
#if os(macOS) && SHEET_CAP_MOUSE_CLOSE_AUDIT
import AppKit
#endif

public struct Sheet<SheetContent: View>: ViewModifier {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ScaledMetric(relativeTo: .body) private var titleSize: CGFloat = 16
    @ScaledMetric(relativeTo: .subheadline) private var descriptionSize: CGFloat = 14
    @Binding private var isPresented: Bool
    @State private var edgePresentation: UUID?
    #if os(macOS) && SHEET_CAP_MOUSE_CLOSE_AUDIT
    @State private var auditMouseClose = SheetMouseCloseAuditState()
    #endif
    @State private var novaHostShield = false
    @State private var novaShieldRelease: Task<Void, Never>?
    #if os(macOS)
    @State private var backdropDismissal: (presentation: UUID, attempt: UUID)?
    #endif

    private let transitionDuration: TimeInterval = 0.20
    private let closeTargetSize: CGFloat = 44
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

    /// Caps an edge presentation's height, allowing room for the 44-point Close control when the container can fit it.
    /// The body scrolls independently while the header and footer fit. Otherwise all sections can scroll.
    public func maximumPanelHeight(_ height: CGFloat) -> Self {
        var sheet = self
        sheet.panelHeightLimit = height.isFinite && height > 0 ? height : nil
        return sheet
    }

    @ViewBuilder
    public func body(content: Content) -> some View {
        let palette = theme.palette(for: colorScheme)
        if let edge {
            animateEdge(content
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
                    if presented { beginEdgePresentation() }
                }
                #if os(macOS) && SHEET_CAP_MOUSE_CLOSE_AUDIT
                .onDisappear { auditMouseClose.pending = nil }
                #endif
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
        edgePresentation = UUID()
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
            onDismiss()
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

        let cappedHeight = panelHeightLimit.map { min(size.height, max(closeTargetSize, $0)) }
        let height = cappedHeight ?? size.height
        return styledPanel(palette, fullHeight: horizontal, cappedHeight: cappedHeight)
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

    private func styledPanel(_ palette: Palette, fullHeight: Bool, cappedHeight: CGFloat?) -> some View {
        let heading = Text(title)
            .font(.system(size: titleSize, weight: .medium))
            .accessibilityAddTraits(.isHeader)
        #if os(macOS) && SHEET_CAP_MOUSE_CLOSE_AUDIT
        let closeAction = closeFromAuditButton
        #else
        let closeAction = close
        #endif
        let closeControl = Button(action: closeAction) {
            Image(systemName: "xmark")
                .font(.system(size: 12))
                .frame(width: closeTargetSize, height: closeTargetSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .foregroundColor(palette.mutedForeground)
        .accessibilityLabel(Text("Close"))
        .keyboardShortcut(.cancelAction)

        return Group {
            if #available(iOS 17, macOS 14, *) {
                FoundationPresentationFocus(heading: heading, close: closeControl, onActivate: close) { heading, close in
                    regions(heading: heading, close: close, palette: palette,
                            fullHeight: fullHeight, cappedHeight: cappedHeight)
                }
            } else {
                regions(heading: heading, close: closeControl, palette: palette,
                        fullHeight: fullHeight, cappedHeight: cappedHeight)
            }
        }
        .foregroundColor(palette.foreground)
        .accentColor(palette.primary)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { close() }
    }

    @ViewBuilder
    private func regions<Heading: View, Close: View>(
        heading: Heading, close: Close, palette: Palette, fullHeight: Bool, cappedHeight: CGFloat?
    ) -> some View {
        let header = VStack(alignment: .leading, spacing: 2) {
            heading.padding(.trailing, 28)
            if let description {
                Text(description)
                    .font(.system(size: descriptionSize))
                    .foregroundColor(palette.mutedForeground)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)

        let content = sheetContent()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        let footer = footer?
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)

        if let cappedHeight {
            // Very short panels cannot scroll an action below the pinned Close target.
            // Reserve its trailing strip in both layouts so the measurements use the same width.
            CappedSheetRegions(
                header: header,
                content: content,
                footer: footer,
                availableHeight: cappedHeight,
                closeGutter: cappedHeight < 2 * closeTargetSize ? closeTargetSize : 0,
                fillsHeight: fullHeight,
                hasFooter: footer != nil,
                minimumBodyTarget: closeTargetSize,
                fill: palette.card
            )
            .frame(minHeight: min(closeTargetSize, cappedHeight), alignment: .top)
            .overlay(close, alignment: .topTrailing)
        } else {
            VStack(spacing: 0) {
                header.overlay(close, alignment: .topTrailing).layoutPriority(1)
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
                footer.layoutPriority(1)
            }
        }
    }

    private func closeFromBackdrop() {
        guard isPresented else { return }
        #if os(macOS)
        if #available(macOS 14, *), let presentation = edgePresentation {
            guard backdropDismissal?.presentation != presentation else { return }
            let attempt = UUID()
            backdropDismissal = (presentation, attempt)
            foundationEndEditingBeforeBackdropDismissal()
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
        #endif
        foundationEndEditingBeforeBackdropDismissal()
        close()
    }

    #if os(macOS) && SHEET_CAP_MOUSE_CLOSE_AUDIT
    private func closeFromAuditButton() {
        guard CommandLine.arguments.contains("--defer-mouse-close"),
              let event = NSApp.currentEvent,
              event.type == .leftMouseDown || event.type == .leftMouseUp else {
            close()
            return
        }
        guard isPresented, let presentation = edgePresentation, let window = event.window,
              window.isKeyWindow, let host = window.contentView else {
            print("SHEET_CAP_MOUSE_CLOSE was not queued: missing live presentation or originating key window")
            return
        }
        guard auditMouseClose.pending != presentation else { return }
        auditMouseClose.pending = presentation
        let started = ProcessInfo.processInfo.systemUptime
        print("SHEET_CAP_MOUSE_CLOSE queued presentation=\(presentation) window=\(window.windowNumber) phase=\(event.type.rawValue)")
        DispatchQueue.main.async { [weak window, weak host] in
            guard auditMouseClose.pending == presentation else { return }
            auditMouseClose.pending = nil
            guard isPresented, edgePresentation == presentation, let window, let host,
                  window.isKeyWindow, window.contentView === host else {
                print("SHEET_CAP_MOUSE_CLOSE cancelled after mouse routing presentation=\(presentation)")
                return
            }
            let elapsed = (ProcessInfo.processInfo.systemUptime - started) * 1_000
            print("SHEET_CAP_MOUSE_CLOSE committed presentation=\(presentation) elapsed=\(elapsed)ms")
            close()
        }
    }
    #endif

    private func close() {
        isPresented = false
    }
}

#if os(macOS) && SHEET_CAP_MOUSE_CLOSE_AUDIT
@MainActor
private final class SheetMouseCloseAuditState {
    var pending: UUID?
}
#endif

private struct CappedSheetRegions<Header: View, Content: View, Footer: View>: View {
    let header: Header
    let content: Content
    let footer: Footer
    let availableHeight: CGFloat
    let closeGutter: CGFloat
    let fillsHeight: Bool
    let hasFooter: Bool
    let minimumBodyTarget: CGFloat
    let fill: Color
    @State private var headerHeight: CGFloat?
    @State private var contentHeight: CGFloat?
    @State private var footerHeight: CGFloat?

    var body: some View {
        let bodyRoom = availableHeight - (headerHeight ?? 0) - measuredFooterHeight
        // A short body only needs its intrinsic height. Longer bodies need room for a full action.
        let minimumBodyHeight = min(contentHeight ?? minimumBodyTarget, minimumBodyTarget)
        let pins: PinnedScrollableViews = bodyRoom >= minimumBodyHeight ? [.sectionHeaders, .sectionFooters] : []

        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: pins) {
                Section(
                    header: measured(header, height: $headerHeight).background(fill),
                    footer: measured(footer, height: $footerHeight).background(fill)
                ) {
                    measured(content, height: $contentHeight)
                }
            }
        }
        .frame(height: viewportHeight)
        .padding(.trailing, closeGutter)
        .clipped()
        .contentShape(Rectangle())
    }

    private var viewportHeight: CGFloat {
        guard !fillsHeight, let headerHeight, let contentHeight, !hasFooter || footerHeight != nil else {
            return availableHeight
        }
        return min(availableHeight, headerHeight + contentHeight + measuredFooterHeight)
    }

    private var measuredFooterHeight: CGFloat {
        hasFooter ? footerHeight ?? 0 : 0
    }

    private func measured<Section: View>(_ section: Section, height: Binding<CGFloat?>) -> some View {
        section.fixedSize(horizontal: false, vertical: true)
            .background(GeometryReader { geometry in
                Color.clear
                    .onAppear { height.wrappedValue = geometry.size.height }
                    .onChange(of: geometry.size.height) { height.wrappedValue = $0 }
            })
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
