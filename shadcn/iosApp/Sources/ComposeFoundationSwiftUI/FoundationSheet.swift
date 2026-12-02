import SwiftUI

public struct Sheet<SheetContent: View>: ViewModifier {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ScaledMetric(relativeTo: .body) private var titleSize: CGFloat = 16
    @ScaledMetric(relativeTo: .subheadline) private var descriptionSize: CGFloat = 14
    @Binding private var isPresented: Bool
    @State private var edgePresentation: UUID?
    @State private var novaHostShield = false
    @State private var novaShieldRelease: Task<Void, Never>?
    #if os(macOS)
    @State private var pendingDismissal: Task<Void, Never>?
    @State private var backdropDismissalID: UUID?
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

    /// Caps an edge presentation's height. Its body scrolls when content exceeds the available space.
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
                #if os(macOS)
                .onChange(of: isPresented) { presented in
                    if presented {
                        pendingDismissal?.cancel()
                        backdropDismissalID = nil
                    }
                }
                .onDisappear { pendingDismissal?.cancel() }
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

    @ViewBuilder
    private func animateEdge<Panel: View>(_ content: Panel) -> some View {
        let animated = content.animation(reduceMotion ? nil : .easeInOut(duration: transitionDuration),
                                         value: isPresented)
        if theme.preset == .nova {
            animated
        } else {
            completeStandardEdgeAnimation(animated)
                .onAppear {
                    if isPresented { edgePresentation = UUID() }
                }
                .onChange(of: isPresented) { presented in
                    if presented { edgePresentation = UUID() }
                }
        }
    }

    @ViewBuilder
    private func completeStandardEdgeAnimation<Panel: View>(_ panel: Panel) -> some View {
        if #available(iOS 17, macOS 14, *) {
            panel.transaction(value: isPresented) { transaction in
                guard !isPresented, let presentation = edgePresentation else { return }
                transaction.addAnimationCompletion(criteria: .removed) {
                    notifyEdgeDismissal(of: presentation)
                }
            }
        } else {
            panel
        }
    }

    private func standardEdgeOverlay(edge: Edge, palette: Palette) -> some View {
        GeometryReader { geometry in
            ZStack {
                if isPresented {
                    backdrop
                        .transition(.opacity)
                        .zIndex(1)
                    positionedPanel(panelSurface(edge: edge, size: geometry.size, palette: palette), edge: edge)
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
            guard !isPresented, edgePresentation == presentation else { return }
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
                        .onDisappear(perform: notifyAfterDismissal)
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
        return .offset(offset).combined(with: .opacity).animation(.easeInOut(duration: transitionDuration))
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
            if #available(iOS 17, macOS 14, *) {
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

    private func regions<Heading: View, Close: View>(
        heading: Heading, close: Close, palette: Palette, fullHeight: Bool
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
        foundationEndEditingBeforeBackdropDismissal()
        #if os(macOS)
        if theme.preset == .nova, #available(macOS 14, *) {
            // Wait for the panel and its native field to leave the hierarchy before the caller sets focus.
            let id = UUID()
            backdropDismissalID = id
            withAnimation(
                reduceMotion ? nil : .easeInOut(duration: transitionDuration), completionCriteria: .removed,
                { close() },
                completion: {
                    DispatchQueue.main.async {
                        guard !isPresented, backdropDismissalID == id else { return }
                        onDismiss()
                    }
                }
            )
            return
        }
        #endif
        close()
    }

    private func notifyAfterDismissal() {
        guard !isPresented else { return }
        #if os(macOS)
        guard backdropDismissalID == nil else { return }
        // A departing AppKit field editor can clear focus while the edge transition is still running.
        pendingDismissal?.cancel()
        let delay = reduceMotion ? 0 : UInt64(transitionDuration * 1_000_000_000)
        pendingDismissal = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: delay) } catch { return }
            guard !Task.isCancelled, !isPresented else { return }
            onDismiss()
        }
        #else
        DispatchQueue.main.async {
            if !isPresented { onDismiss() }
        }
        #endif
    }

    private func close() {
        isPresented = false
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
