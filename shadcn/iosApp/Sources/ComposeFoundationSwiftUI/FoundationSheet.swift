import SwiftUI
#if os(macOS)
import AppKit
#endif
#if os(iOS) && SHEET_NATIVE_OWNER_AUDIT
import UIKit
#endif

public struct Sheet<SheetContent: View>: ViewModifier {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.sheetTriggerFocusContext) private var enclosingTriggerFocus
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    #if os(iOS) && SHEET_NATIVE_OWNER_AUDIT
    @Environment(\.horizontalSizeClass) private var nativeAuditWidth
    @Environment(\.layoutDirection) private var nativeAuditDirection
    @State private var nativeAuditBlurred = false
    @State private var coverAuditCompletions = SheetCoverAuditCompletions()
    @State private var stableCoverAudit = SheetStableCoverAuditState()
    #endif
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

    public func body(content: Content) -> some View {
        #if os(iOS) && SHEET_NATIVE_OWNER_AUDIT
        if #available(iOS 17, *), edge == .trailing, showsCloseButton,
           nativeAuditWidth == .regular, UIDevice.current.userInterfaceIdiom == .pad {
            if theme.preset == .nova, ProcessInfo.processInfo.arguments.contains("--sheet-stable-cover") {
                return AnyView(stableCoverAuditSheet(content: content))
            }
            if ProcessInfo.processInfo.arguments.contains("--sheet-trigger-swiftui-cover") {
                return AnyView(swiftUICoverAuditSheet(content: content))
            }
            if ProcessInfo.processInfo.arguments.contains("--sheet-trigger-uikit-owner") {
                return AnyView(nativeAuditSheet(content: content))
            }
        }
        #endif
        return AnyView(sheetBody(content: content))
    }

    #if os(iOS) && SHEET_NATIVE_OWNER_AUDIT
    @available(iOS 17, *)
    private func swiftUICoverAuditSheet(content: Content) -> some View {
        let palette = theme.palette(for: colorScheme)
        let dropAcceptedWriteback = ProcessInfo.processInfo.arguments.contains("--sheet-cover-filter-accepted-writeback")
        let tracksCoverGeneration = ProcessInfo.processInfo.arguments.contains("--sheet-cover-generation-completion")
        let coverPresentation = Binding(get: { isPresented }, set: { requested, transaction in
            let current = isPresented
            let forward = !dropAcceptedWriteback || requested || current
            recordSwiftUICoverBinding("presenter requested=\(requested) current=\(current) forward=\(forward)")
            if forward { $isPresented.transaction(transaction).wrappedValue = requested }
        })
        return content
            .compositingGroup()
            .blur(radius: isPresented && !reduceTransparency ? 4 : 0)
            .background(GeometryReader { geometry in
                Color.clear.fullScreenCover(isPresented: coverPresentation, onDismiss: {
                    recordSwiftUICoverAudit("dismissed")
                    // The audit variant delivers from the departing controller's appearance epoch.
                    if !tracksCoverGeneration { onDismiss() }
                }) {
                    ZStack {
                        backdrop.zIndex(1)
                        positionedPanel(panelSurface(edge: .trailing, size: geometry.size, palette: palette),
                                        edge: .trailing)
                            .zIndex(2)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .presentationBackground(.clear)
                    .interactiveDismissDisabled()
                    .background {
                        if tracksCoverGeneration {
                            SheetCoverAuditLifecycle(onArrival: { controller, arrival in
                                switch arrival {
                                case .opened(let generation):
                                    recordSwiftUICoverBinding("controller appeared \(controller) epoch \(generation)")
                                    recordSwiftUICoverBinding("generation appeared \(generation)")
                                    coverAuditCompletions.appear(generation)
                                case .resumed(let generation):
                                    recordSwiftUICoverBinding("generation exit cancelled \(generation)")
                                    coverAuditCompletions.cancelExit(generation)
                                }
                            }, onExit: { generation in
                                if coverAuditCompletions.beginExit(generation) {
                                    recordSwiftUICoverBinding("generation exiting \(generation)")
                                }
                            }, onExitFinished: { generation in
                                guard let delivers = coverAuditCompletions.complete(
                                    generation, wantsPresentation: isPresented
                                ) else { return }
                                let outcome = delivers ? "delivered" : "suppressed"
                                recordSwiftUICoverBinding("generation completion \(generation) \(outcome)")
                                if delivers { onDismiss() }
                            })
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                        }
                    }
                    .onAppear { recordSwiftUICoverAudit("presented") }
                }
            })
    }

    private func recordSwiftUICoverAudit(_ event: String) {
        FileHandle.standardError.write(Data("SWIFTUI EDGE COVER: \(event)\n".utf8))
    }

    private func recordSwiftUICoverBinding(_ event: String) {
        FileHandle.standardError.write(Data("SHEET COVER BINDING \(ProcessInfo.processInfo.systemUptime) \(event)\n".utf8))
    }

    @available(iOS 17, *)
    private func stableCoverAuditSheet(content: Content) -> some View {
        let palette = theme.palette(for: colorScheme)
        let hostPresentation = Binding(get: { stableCoverAudit.hostPresented }, set: { requested, transaction in
            let forward = !requested && stableCoverAudit.hostPresented && isPresented
            recordSwiftUICoverBinding("stable proxy requested=\(requested) host=\(stableCoverAudit.hostPresented) caller=\(isPresented) forward=\(forward)")
            guard forward else { return }
            $isPresented.transaction(transaction).wrappedValue = false
            if !isPresented { updateStableCover(desired: false) }
        })
        return content
            .compositingGroup()
            .blur(radius: stableCoverAudit.hostPresented && !reduceTransparency ? 4 : 0)
            .background(GeometryReader { geometry in
                Color.clear.fullScreenCover(isPresented: hostPresentation, onDismiss: {
                    recordSwiftUICoverAudit("dismissed")
                    guard stableCoverAudit.nativeDismissed() else {
                        recordSwiftUICoverBinding("stable unexpected native dismissal")
                        return
                    }
                    if isPresented { updateStableCover(desired: true) }
                    else { onDismiss() }
                }) {
                    ZStack {
                        backdrop
                            .opacity(stableCoverAudit.panelVisible ? 1 : 0)
                            .animation(novaBackdropAnimation, value: stableCoverAudit.panelVisible)
                            .zIndex(1)
                        positionedPanel(panelSurface(edge: .trailing, size: geometry.size, palette: palette), edge: .trailing)
                            .modifier(SheetStableCoverAuditMotion(
                                progress: stableCoverAudit.panelVisible ? 1 : 0,
                                offset: reduceMotion ? 0 : novaPanelDistance * (nativeAuditDirection == .rightToLeft ? -1 : 1),
                                exit: stableCoverAudit.visualExit,
                                frameObserved: observeStableCoverExitFrame
                            ))
                            .zIndex(2)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .presentationBackground(.clear)
                    .interactiveDismissDisabled()
                    .background {
                        SheetCoverAuditLifecycle(onArrival: { _, _ in }, onExit: { _ in
                            recordSwiftUICoverBinding("stable native exit began")
                        }, onExitFinished: { _ in })
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                    .onAppear {
                        recordSwiftUICoverAudit("presented")
                        if auditsStableFirstMount {
                            recordSwiftUICoverBinding("stable first-mount content appeared caller=\(isPresented)")
                        }
                        if isPresented {
                            withAnimation(edgeAnimation) { stableCoverAudit.hostAppeared(wantsPresentation: true) }
                        } else {
                            withTransaction(stableCoverHostTransaction) {
                                stableCoverAudit.hostAppeared(wantsPresentation: false)
                            }
                        }
                    }
                }
            })
            .onAppear { updateStableCover(desired: isPresented) }
            .onChange(of: isPresented) { _, desired in updateStableCover(desired: desired) }
    }

    @available(iOS 17, *)
    private func updateStableCover(desired: Bool) {
        if desired {
            if stableCoverAudit.visualExit != nil {
                recordSwiftUICoverBinding("stable visual exit reversed")
                withAnimation(edgeAnimation) { stableCoverAudit.open() }
            } else {
                withTransaction(stableCoverHostTransaction) { stableCoverAudit.open() }
            }
        } else if stableCoverAudit.canStartExit {
            let token = UUID()
            recordSwiftUICoverBinding("stable visual exit began \(token)")
            withAnimation(edgeAnimation, completionCriteria: .removed, {
                stableCoverAudit.beginExit(token)
            }, completion: {
                guard stableCoverAudit.visualExit == token, !isPresented else { return }
                recordSwiftUICoverBinding("stable visual exit committed \(token)")
                withTransaction(stableCoverHostTransaction) { stableCoverAudit.commitExit(token) }
            })
        }
        if auditsStableFirstMount && stableCoverAudit.awaitingHostAppearance {
            recordSwiftUICoverBinding("stable first-mount observed desired=\(desired)")
            // Let SwiftUI finish this update before the fixture writes its caller binding.
            recordSwiftUICoverBinding("stable first-mount enqueue hop desired=\(desired)")
            DispatchQueue.main.async {
                let awaiting = stableCoverAudit.awaitingHostAppearance
                let caller = isPresented
                recordSwiftUICoverBinding("stable first-mount hop desired=\(desired) awaiting=\(awaiting) caller=\(caller)")
                guard awaiting, caller == desired else {
                    recordSwiftUICoverBinding("stable first-mount skip post desired=\(desired) awaiting=\(awaiting) caller=\(caller)")
                    return
                }
                recordSwiftUICoverBinding("stable first-mount post desired=\(desired)")
                NotificationCenter.default.post(name: .sheetStableCoverMounting, object: desired)
                recordSwiftUICoverBinding("stable first-mount post returned desired=\(desired) caller=\(isPresented)")
            }
        }
    }

    private var auditsStableFirstMount: Bool {
        ProcessInfo.processInfo.arguments.contains("--sheet-stable-cover-first-mount")
    }

    private var stableCoverHostTransaction: Transaction {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        return transaction
    }

    private func observeStableCoverExitFrame(_ token: UUID, _ progress: CGFloat) {
        guard stableCoverAudit.recordExitFrame(token) else { return }
        recordSwiftUICoverBinding("stable visual exit frame \(token) progress=\(progress)")
        NotificationCenter.default.post(name: .sheetStableCoverVisualExitFrame, object: nil)
    }

    @available(iOS 17, *)
    private func nativeAuditSheet(content: Content) -> some View {
        let palette = theme.palette(for: colorScheme)
        let nova = theme.preset == .nova
        return content
            .compositingGroup()
            .blur(radius: nativeAuditBlurred && !reduceTransparency ? 4 : 0)
            .background(GeometryReader { geometry in
                SheetNativeOwnerAudit(
                    isPresented: $isPresented,
                    animation: edgeAnimation,
                    updateBlur: { nativeAuditBlurred = $0 },
                    onDismiss: onDismiss
                ) { visible in
                    ZStack(alignment: nova ? .center : .trailing) {
                        if visible {
                            backdrop
                                .transition(nova
                                    ? (reduceMotion ? .identity : .opacity.animation(.easeInOut(duration: 0.15)))
                                    : .opacity)
                                .zIndex(1)
                            if nova {
                                positionedPanel(
                                    panelSurface(edge: .trailing, size: geometry.size, palette: palette),
                                    edge: .trailing
                                )
                                .transition(novaPanelTransition(.trailing))
                                .zIndex(2)
                            } else {
                                panelSurface(edge: .trailing, size: geometry.size, palette: palette)
                                    .transition(.move(edge: .trailing))
                                    .zIndex(2)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .environment(\.shadcnTheme, theme)
                    .environment(\.colorScheme, colorScheme)
                    .environment(\.layoutDirection, nativeAuditDirection)
                }
            })
    }
    #endif

    @ViewBuilder
    private func sheetBody(content: Content) -> some View {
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
                .environment(\.sheetCloseAction, close)
                .accessibilityAction(.escape) { close() }
            }
        }
    }

    private var edgeAnimation: Animation? {
        reduceMotion ? nil : .easeInOut(duration: transitionDuration)
    }

    private var novaBackdropAnimation: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.15) }
    // shadcn's 2.5rem offset uses a 16 CSS px root, mapped to logical points.
    private var novaPanelDistance: CGFloat { 2.5 * 16 }

    private func beginEdgePresentation() {
        let presentation = UUID()
        edgePresentation = presentation
        #if os(macOS)
        backdropDismissal = nil
        #endif
    }

    @ViewBuilder
    private func animateEdge<Panel: View>(_ content: Panel) -> some View {
        let animated = content.animation(edgeAnimation, value: isPresented)
        if #available(iOS 17, macOS 14, *) {
            animated.transaction(value: isPresented) { transaction in
                triggerFocus.observePresentation(isPresented, opening: transaction.sheetTriggerOpening)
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
            sheetFocusTrace("before caller onDismiss presentation=\(presentation)")
            #endif
            onDismiss()
            #if SHEET_TRIGGER_FOCUS_TRACE
            sheetFocusTrace("after caller onDismiss presentation=\(presentation)")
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
                        .transition(reduceMotion ? .identity : .opacity.animation(novaBackdropAnimation))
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
        let distance = novaPanelDistance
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
        .environment(\.sheetCloseAction, close)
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
        #if os(iOS) && SHEET_NATIVE_OWNER_AUDIT
        if ProcessInfo.processInfo.arguments.contains("--sheet-stable-cover"), !isPresented { return }
        if ProcessInfo.processInfo.arguments.contains("--sheet-trigger-swiftui-cover") {
            recordSwiftUICoverBinding("panel close requested=false current=\(isPresented)")
        }
        #endif
        #if os(macOS)
        pendingBackdropClose = nil
        #endif
        isPresented = false
    }
}

#if os(iOS) && SHEET_NATIVE_OWNER_AUDIT
extension Notification.Name {
    static let sheetStableCoverMounting = Self("ComposeFoundationSheetStableCoverMounting")
    static let sheetStableCoverVisualExitFrame = Self("ComposeFoundationSheetStableCoverVisualExitFrame")
}

private struct SheetStableCoverAuditState {
    private enum Phase: Equatable {
        case idle, mounting, visible, exiting(UUID), closing
    }

    private var phase = Phase.idle
    private var observedFrame: UUID?

    var hostPresented: Bool { phase != .idle && phase != .closing }
    var panelVisible: Bool { phase == .visible }
    var awaitingHostAppearance: Bool { phase == .mounting }
    // Keep the initial cover request alive until SwiftUI can dismiss an appeared host.
    var canStartExit: Bool { phase == .visible }

    var visualExit: UUID? {
        if case .exiting(let token) = phase { return token }
        return nil
    }

    mutating func open() {
        if phase == .idle { phase = .mounting }
        else if visualExit != nil { phase = .visible }
    }

    mutating func hostAppeared(wantsPresentation: Bool) {
        guard phase == .mounting else { return }
        phase = wantsPresentation ? .visible : .closing
    }

    mutating func beginExit(_ token: UUID) {
        guard canStartExit else { return }
        observedFrame = nil
        phase = .exiting(token)
    }

    mutating func recordExitFrame(_ token: UUID) -> Bool {
        guard visualExit == token, observedFrame != token else { return false }
        observedFrame = token
        return true
    }

    mutating func commitExit(_ token: UUID) {
        if visualExit == token { phase = .closing }
    }

    mutating func nativeDismissed() -> Bool {
        guard phase == .closing else { return false }
        phase = .idle
        return true
    }
}

private struct SheetStableCoverAuditMotion: AnimatableModifier {
    nonisolated var progress: CGFloat
    let offset: CGFloat
    nonisolated let exit: UUID?
    nonisolated let frameObserved: @MainActor @Sendable (UUID, CGFloat) -> Void

    nonisolated var animatableData: CGFloat {
        get { progress }
        set {
            progress = newValue
            guard let exit, 0.2 < newValue, newValue < 0.8 else { return }
            let frameObserved = frameObserved
            Task { @MainActor in frameObserved(exit, newValue) }
        }
    }

    func body(content: Content) -> some View {
        content.opacity(progress).offset(x: offset * (1 - progress))
    }
}

private struct SheetCoverAuditCompletions {
    private var active: UUID?
    private var exiting: Set<UUID> = []

    mutating func appear(_ generation: UUID) {
        active = generation
    }

    mutating func beginExit(_ generation: UUID) -> Bool {
        guard active == generation else { return false }
        return exiting.insert(generation).inserted
    }

    mutating func cancelExit(_ generation: UUID) {
        exiting.remove(generation)
    }

    mutating func complete(_ generation: UUID, wantsPresentation: Bool) -> Bool? {
        guard exiting.remove(generation) != nil else { return nil }
        guard active == generation else { return false }
        active = nil
        return !wantsPresentation
    }
}

private enum SheetCoverAuditAppearance {
    enum Arrival {
        case opened(UUID)
        case resumed(UUID)
    }

    case inactive
    case visible(UUID)
    case exiting(UUID)

    mutating func arrive() -> Arrival? {
        switch self {
        case .inactive:
            let epoch = UUID()
            self = .visible(epoch)
            return .opened(epoch)
        case .exiting(let epoch):
            self = .visible(epoch)
            return .resumed(epoch)
        case .visible:
            return nil
        }
    }

    mutating func beginExit() -> UUID? {
        guard case .visible(let epoch) = self else { return nil }
        self = .exiting(epoch)
        return epoch
    }

    mutating func finishExit() -> UUID? {
        guard case .exiting(let epoch) = self else { return nil }
        self = .inactive
        return epoch
    }
}

@available(iOS 17, *)
private struct SheetCoverAuditLifecycle: UIViewControllerRepresentable {
    let onArrival: @MainActor (UUID, SheetCoverAuditAppearance.Arrival) -> Void
    let onExit: @MainActor (UUID) -> Void
    let onExitFinished: @MainActor (UUID) -> Void

    func makeUIViewController(context: Context) -> Observer { Observer() }

    func updateUIViewController(_ controller: Observer, context: Context) {
        controller.onArrival = onArrival
        controller.onExit = onExit
        controller.onExitFinished = onExitFinished
    }

    final class Observer: UIViewController {
        private let controllerID = UUID()
        private var appearance = SheetCoverAuditAppearance.inactive
        var onArrival: (@MainActor (UUID, SheetCoverAuditAppearance.Arrival) -> Void)?
        var onExit: (@MainActor (UUID) -> Void)?
        var onExitFinished: (@MainActor (UUID) -> Void)?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            if let arrival = appearance.arrive() { onArrival?(controllerID, arrival) }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            if let epoch = appearance.beginExit() { onExit?(epoch) }
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            if let epoch = appearance.finishExit() { onExitFinished?(epoch) }
        }
    }
}

@available(iOS 17, *)
private struct SheetNativeOwnerAudit<Panel: View>: UIViewControllerRepresentable {
    let isPresented: Binding<Bool>
    let animation: Animation?
    let updateBlur: (Bool) -> Void
    let onDismiss: () -> Void
    @ViewBuilder let panel: (Bool) -> Panel

    func makeUIViewController(context: Context) -> Attachment { Attachment() }

    func updateUIViewController(_ controller: Attachment, context: Context) {
        controller.update(isPresented: isPresented, animation: animation, blur: updateBlur,
                          panel: { AnyView(panel($0)) }, onDismiss: onDismiss)
    }

    static func dismantleUIViewController(_ controller: Attachment, coordinator: ()) {
        controller.detach()
    }

    private final class PanelPhase: ObservableObject {
        @Published var visible = false
    }

    private struct PresentedPanel: View {
        @ObservedObject var phase: PanelPhase
        let panel: (Bool) -> AnyView

        var body: some View { panel(phase.visible) }
    }

    final class Attachment: UIViewController {
        private var presentation: Binding<Bool>?
        private var animation: Animation?
        private var blur: ((Bool) -> Void)?
        private var pendingPanel: ((Bool) -> AnyView)?
        private var onDismiss: (() -> Void)?
        private var host: UIHostingController<AnyView>?
        private var panelPhase: PanelPhase?
        private var visualTransition: UUID?
        private var transitioning = false
        private var detached = false
        private var lastRoute: String?

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            reconcile()
        }

        func update(isPresented: Binding<Bool>, animation: Animation?, blur: @escaping (Bool) -> Void,
                    panel: @escaping (Bool) -> AnyView, onDismiss: @escaping () -> Void) {
            presentation = isPresented
            self.animation = animation
            self.blur = blur
            pendingPanel = panel
            self.onDismiss = onDismiss
            traceRoute("representable updated attached=\(viewIfLoaded?.window != nil) parent=\(parent != nil)")
            // Present only after SwiftUI has finished this update and attached our view.
            Task { @MainActor [weak self] in self?.reconcile() }
        }

        func detach() {
            detached = true
            presentation = nil
            blur = nil
            onDismiss = nil
            reconcile()
        }

        private func reconcile() {
            guard !transitioning else {
                traceRoute("reconcile deferred while transitioning")
                return
            }
            let desired = presentation?.wrappedValue == true
            if let host, let panelPhase {
                if detached || (!desired && !panelPhase.visible && visualTransition == nil) {
                    dismiss(host)
                } else if desired != panelPhase.visible {
                    animatePanel(panelPhase, visible: desired, in: host)
                }
                return
            }
            traceRoute("reconcile desired=\(desired) detached=\(detached) panel=\(pendingPanel != nil) " +
                       "parent=\(parent != nil) attached=\(viewIfLoaded?.window != nil) " +
                       "presenterBusy=\(parent?.presentedViewController != nil)")
            guard desired, !detached, let pendingPanel, let presenter = parent,
                  viewIfLoaded?.window != nil, presenter.presentedViewController == nil else { return }
            let phase = PanelPhase()
            let controller = UIHostingController(rootView: AnyView(PresentedPanel(phase: phase, panel: pendingPanel)))
            controller.modalPresentationStyle = .overFullScreen
            controller.isModalInPresentation = true
            controller.view.backgroundColor = .clear
            controller.view.accessibilityViewIsModal = true
            host = controller
            panelPhase = phase
            transitioning = true
            traceRoute("invoking UIKit present")
            presenter.present(controller, animated: false) { [weak self, weak controller] in
                guard let self else { return }
                self.traceRoute("UIKit present completion attached=\(controller?.presentingViewController != nil)")
                guard controller?.presentingViewController != nil else { return }
                self.transitioning = false
                self.record("presented")
                Task { @MainActor [weak self] in self?.reconcile() }
            }
        }

        private func animatePanel(_ phase: PanelPhase, visible: Bool, in controller: UIHostingController<AnyView>) {
            let transition = UUID()
            visualTransition = transition
            FileHandle.standardError.write(Data("UIKIT EDGE MOTION: \(visible ? "showing" : "hiding")\n".utf8))
            withAnimation(animation, completionCriteria: .removed) {
                phase.visible = visible
                blur?(visible)
            } completion: { [weak self, weak controller] in
                guard let self, let controller, self.host === controller,
                      self.visualTransition == transition else { return }
                self.visualTransition = nil
                self.reconcile()
            }
        }

        private func dismiss(_ controller: UIHostingController<AnyView>) {
            visualTransition = nil
            transitioning = true
            controller.dismiss(animated: false) { [weak self] in
                guard let self else { return }
                self.host = nil
                self.panelPhase = nil
                self.transitioning = false
                if !self.detached {
                    self.record("dismissed")
                    self.onDismiss?()
                }
                self.reconcile()
            }
        }

        private func record(_ event: String) {
            FileHandle.standardError.write(Data("UIKIT EDGE AUDIT: \(event)\n".utf8))
        }

        private func traceRoute(_ route: String) {
            guard lastRoute != route else { return }
            lastRoute = route
            FileHandle.standardError.write(Data("UIKIT EDGE ROUTE \(ProcessInfo.processInfo.systemUptime) \(route)\n".utf8))
        }
    }
}
#endif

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
        #if os(iOS) && SHEET_TRIGGER_FOCUS_TRACE
        let bypassFocus = ProcessInfo.processInfo.arguments.contains("--sheet-trigger-edge-without-focus-restoration")
        let focusContext = bypassFocus ? nil : self.focusContext
        #endif
        if #available(iOS 17, macOS 14, *), let focusContext {
            SheetRestoringTrigger(presented: $isPresented, context: focusContext) { action in
                button(action: action)
            }
        } else {
            button {
                #if os(iOS) && SHEET_TRIGGER_FOCUS_TRACE
                if bypassFocus {
                    sheetFocusTrace("diagnostic edge trigger activated without focus restoration")
                } else {
                    sheetFocusTrace("unwrapped SheetTrigger activated wasPresented=\(isPresented)")
                }
                #endif
                isPresented.toggle()
            }
        }
    }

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

/// An icon button that dismisses the containing Sheet from its content or footer.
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

#if SHEET_TRIGGER_FOCUS_TRACE
private func sheetFocusTrace(_ event: String) {
    FileHandle.standardError.write(Data("SHEET_TRIGGER_TRACE \(ProcessInfo.processInfo.systemUptime) \(event)\n".utf8))
}
#endif

@MainActor
private final class SheetTriggerFocusTarget {
    var restore: (() -> Void)?
}

@MainActor
private final class SheetTriggerOpening {
    private weak var target: SheetTriggerFocusTarget?
    private let eligibleScopes: [ObjectIdentifier: UUID]
    private var openedScopes: Set<ObjectIdentifier> = []
    private var triggerAccepted = false

    init(target: SheetTriggerFocusTarget, eligibleScopes: [ObjectIdentifier: UUID]) {
        self.target = target
        self.eligibleScopes = eligibleScopes
    }

    func observeTrigger(_ trigger: SheetTriggerFocusTarget) {
        guard target === trigger else { return }
        triggerAccepted = true
    }

    func observeScope(_ scope: ObjectIdentifier, generation: UUID) -> Bool {
        guard eligibleScopes[scope] == generation else { return false }
        return openedScopes.insert(scope).inserted
    }

    func restoreAction(for scope: ObjectIdentifier) -> (() -> Void)? {
        #if SHEET_TRIGGER_FOCUS_TRACE
        sheetFocusTrace("resolve opening=\(ObjectIdentifier(self)) scope=\(scope) " +
                        "triggerAccepted=\(triggerAccepted) openedScopes=\(openedScopes.count) " +
                        "target=\(String(describing: target.map { ObjectIdentifier($0) }))")
        #endif
        guard triggerAccepted, openedScopes == [scope] else { return nil }
        return target?.restore
    }
}

@MainActor
private final class SheetTriggerFocusScope {
    private var observedPresented = false
    private var opening: SheetTriggerOpening?
    private(set) var hostGeneration = UUID()

    func observePresentation(_ presented: Bool, opening: SheetTriggerOpening?) {
        guard presented != observedPresented else { return }
        observedPresented = presented
        #if SHEET_TRIGGER_FOCUS_TRACE
        sheetFocusTrace("observe scope=\(ObjectIdentifier(self)) presented=\(presented) " +
                        "opening=\(String(describing: opening.map { ObjectIdentifier($0) }))")
        #endif
        guard presented else { return }

        self.opening = nil
        if let opening, opening.observeScope(ObjectIdentifier(self), generation: hostGeneration) {
            self.opening = opening
        }
    }

    func restoreTrigger() {
        let restore = opening?.restoreAction(for: ObjectIdentifier(self))
        opening = nil
        observedPresented = false
        // Request focus before the caller's onDismiss so the caller can choose a different target.
        restore?()
    }

    func reset() {
        observedPresented = false
        opening = nil
        hostGeneration = UUID()
    }
}

@available(iOS 17, macOS 14, *)
private struct SheetTriggerOpeningKey: TransactionKey {
    static let defaultValue: SheetTriggerOpening? = nil
}

@available(iOS 17, macOS 14, *)
private extension Transaction {
    var sheetTriggerOpening: SheetTriggerOpening? {
        get { self[SheetTriggerOpeningKey.self] }
        set { self[SheetTriggerOpeningKey.self] = newValue }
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

    @available(iOS 17, macOS 14, *)
    func toggle(_ binding: Binding<Bool>, from trigger: SheetTriggerFocusTarget) {
        guard !binding.wrappedValue else {
            binding.wrappedValue = false
            return
        }

        var eligible: [ObjectIdentifier: UUID] = [:]
        var ancestor: SheetTriggerFocusContext? = self
        while let context = ancestor {
            if !context.presented.wrappedValue {
                eligible[ObjectIdentifier(context.scope)] = context.scope.hostGeneration
            }
            ancestor = context.parent
        }

        let opening = SheetTriggerOpening(target: trigger, eligibleScopes: eligible)
        #if SHEET_TRIGGER_FOCUS_TRACE
        sheetFocusTrace("activate opening=\(ObjectIdentifier(opening)) target=\(ObjectIdentifier(trigger)) eligibleScopes=\(eligible.count)")
        #endif
        // The Binding read can stay stale after a setter. Attribute only a rendered update in this transaction.
        var transaction = binding.transaction
        transaction.sheetTriggerOpening = opening
        withTransaction(\.sheetTriggerOpening, opening) {
            binding.transaction(transaction).wrappedValue = true
        }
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

@available(iOS 17, macOS 14, *)
private struct SheetRestoringTrigger<Control: View>: View {
    let presented: Binding<Bool>
    let context: SheetTriggerFocusContext
    let control: (@escaping () -> Void) -> Control
    @FocusState private var focused: Bool
    @State private var target = SheetTriggerFocusTarget()

    var body: some View {
        control { context.toggle(presented, from: target) }
            .focused($focused)
            .transaction(value: presented.wrappedValue) { transaction in
                #if SHEET_TRIGGER_FOCUS_TRACE
                sheetFocusTrace("observe trigger target=\(ObjectIdentifier(target)) presented=\(presented.wrappedValue) " +
                                "opening=\(String(describing: transaction.sheetTriggerOpening.map { ObjectIdentifier($0) }))")
                #endif
                if presented.wrappedValue { transaction.sheetTriggerOpening?.observeTrigger(target) }
            }
            .onAppear {
                let focus = $focused
                #if SHEET_TRIGGER_FOCUS_TRACE
                let identifier = ObjectIdentifier(target)
                #endif
                target.restore = {
                    #if SHEET_TRIGGER_FOCUS_TRACE
                    sheetFocusTrace("focus request before target=\(identifier) FocusState=\(focus.wrappedValue)")
                    #endif
                    focus.wrappedValue = true
                    #if SHEET_TRIGGER_FOCUS_TRACE
                    sheetFocusTrace("focus request after target=\(identifier) FocusState=\(focus.wrappedValue)")
                    #endif
                }
            }
            .onDisappear { target.restore = nil }
            #if SHEET_TRIGGER_FOCUS_TRACE
            .onChange(of: focused) { _, current in
                sheetFocusTrace("FocusState committed target=\(ObjectIdentifier(target)) focused=\(current)")
            }
            #endif
    }
}
