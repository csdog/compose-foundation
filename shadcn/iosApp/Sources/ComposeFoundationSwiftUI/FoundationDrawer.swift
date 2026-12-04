import SwiftUI

private let novaDrawerDefaultExitDuration = 0.40

public struct Drawer<Panel: View>: ViewModifier {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.isEnabled) private var inheritedIsEnabled
    @Binding private var isPresented: Bool
    @GestureState private var drag: CGFloat = 0
    @GestureState private var novaDragActive = false
    @State private var novaDrag: CGFloat = 0
    @State private var novaPanelHeight: CGFloat = 0
    @State private var novaExitDuration = novaDrawerDefaultExitDuration
    @State private var novaPanelMounted = false
    @State private var novaPresentation = UUID()
    @State private var pendingNovaDismissal: UUID?
    #if os(macOS) && DRAWER_CLOSE_REQUEST_AUDIT
    @State private var closeRequestGate = NovaDrawerCloseRequestGate()
    #endif
    @ScaledMetric(relativeTo: .body) private var titleSize: CGFloat = 16
    @ScaledMetric(relativeTo: .subheadline) private var descriptionSize: CGFloat = 14

    private struct Styled {
        let description: String?
        let closeTitle: String
        let actions: AnyView?
    }

    private let title: String
    private let styled: Styled?
    private let onDismiss: () -> Void
    private let panel: () -> Panel

    public init(isPresented: Binding<Bool>, title: String, @ViewBuilder panel: @escaping () -> Panel) {
        self.init(isPresented: isPresented, title: title, onDismiss: {}, panel: panel)
    }

    public init(
        isPresented: Binding<Bool>, title: String, onDismiss: @escaping () -> Void,
        @ViewBuilder panel: @escaping () -> Panel
    ) {
        self.init(isPresented: isPresented, title: title, styled: nil, onDismiss: onDismiss, panel: panel)
    }

    /// Places the description in the header and the close button in the footer.
    /// Apply to a container that fills the intended presentation area.
    public init(
        isPresented: Binding<Bool>, title: String, description: String?, closeTitle: String = "Close",
        onDismiss: @escaping () -> Void = {}, @ViewBuilder panel: @escaping () -> Panel
    ) {
        self.init(isPresented: isPresented, title: title,
                  styled: Styled(description: description, closeTitle: closeTitle, actions: nil),
                  onDismiss: onDismiss, panel: panel)
    }

    /// Adds caller-supplied controls ahead of the close button in the footer.
    public init<Actions: View>(
        isPresented: Binding<Bool>, title: String, description: String?, closeTitle: String = "Close",
        onDismiss: @escaping () -> Void = {}, @ViewBuilder actions: () -> Actions,
        @ViewBuilder panel: @escaping () -> Panel
    ) {
        self.init(isPresented: isPresented, title: title,
                  styled: Styled(description: description, closeTitle: closeTitle, actions: AnyView(actions())),
                  onDismiss: onDismiss, panel: panel)
    }

    private init(
        isPresented: Binding<Bool>, title: String, styled: Styled?, onDismiss: @escaping () -> Void,
        @ViewBuilder panel: @escaping () -> Panel
    ) {
        self._isPresented = isPresented
        self.title = title
        self.styled = styled
        self.onDismiss = onDismiss
        self.panel = panel
    }

    public func body(content: Content) -> some View {
        AnyView(drawerBody(content: content))
    }

    private func drawerBody(content: Content) -> some View {
        drawer(content)
            .onChange(of: theme.preset) { preset in
                // Replacing the visible Nova branch leaves the presentation open in the new style.
                guard styled != nil, preset != .nova, isPresented else { return }
                observeCloseRequests(presented: false, generation: novaPresentation)
                pendingNovaDismissal = nil
                novaPresentation = UUID()
                novaPanelMounted = false
                novaDrag = 0
                novaPanelHeight = 0
                novaExitDuration = novaDrawerDefaultExitDuration
            }
            .onDisappear {
                observeCloseRequests(presented: false, generation: novaPresentation)
                pendingNovaDismissal = nil
                novaPresentation = UUID()
                novaPanelMounted = false
            }
    }

    @ViewBuilder
    private func drawer(_ content: Content) -> some View {
        let isNova = theme.preset == .nova
        let blocksBackground = isPresented || (styled != nil && isNova && novaExitRetainsInput)
        let background = content
            .modifier(NovaDrawerDismissalObserver(
                dismissal: blocksBackground ? nil : pendingNovaDismissal,
                inheritedIsEnabled: inheritedIsEnabled,
                deliver: deliverNovaDismissal
            ))
            .disabled(blocksBackground)
            .allowsHitTesting(!blocksBackground)
            .accessibilityHidden(blocksBackground)
        let palette = theme.palette(for: colorScheme)

        if let styled {
            let rhea = theme.preset == .rhea
            let inset: CGFloat = rhea ? 8 : 0
            let blur: CGFloat = isNova ? 4 * novaVisibleFraction : (rhea ? 8 : 4)
            let animation: Animation? = isNova ? novaAnimation(opening: isPresented)
                : (reduceMotion ? nil : .easeInOut(duration: 0.2))
            // Keep caller content in the same view tree when the themed panel changes.
            background
                .compositingGroup()
                .blur(radius: isPresented && !reduceTransparency ? blur : 0)
                .overlay(Group {
                    if isNova {
                        novaOverlay(styled, palette: palette)
                    } else {
                        GeometryReader { geometry in
                            ZStack(alignment: .bottom) {
                                if isPresented {
                                    backdrop(opacity: rhea ? 0.30 : 0.10)
                                        .transition(.opacity)
                                    presented(styledPanel(styled, palette: palette, rhea: rhea), palette: palette)
                                        .frame(maxHeight: max(1, geometry.size.height - 96), alignment: .bottom)
                                        .padding(inset)
                                        .zIndex(1)
                                }
                            }
                        }
                    }
                })
                .animation(animation, value: isPresented)
                .overlay(Group {
                    if isNova { novaExitShield }
                })
        } else {
            ZStack(alignment: .bottom) {
                background
                if isPresented {
                    backdrop(opacity: 0.42).edgesIgnoringSafeArea(.all)
                    presented(VStack(alignment: .leading, spacing: 12) {
                        handle(width: 32, height: 4, color: palette.mutedForeground, inset: 0)
                        FoundationPresentationHeader(
                            title: title, description: nil, alignment: .center,
                            close: Button("Close", action: close), dismiss: close
                        )
                        panel().environment(\.drawerCloseAction, closeFromSlot)
                    }
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: theme.cornerRadius + 6).fill(palette.card)),
                              palette: palette)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isPresented)
        }
    }

    private func backdrop(opacity: Double, dismiss: (@MainActor () -> Void)? = nil) -> some View {
        Color.black.opacity(opacity)
            .onTapGesture(perform: dismiss ?? close)
            .accessibilityHidden(true)
    }

    private func novaOverlay(_ styled: Styled, palette: Palette) -> some View {
        let presentation = novaPresentation
        let dismiss = novaCloseAction(generation: presentation)
        return GeometryReader { geometry in
            ZStack(alignment: .bottom) {
                backdrop(opacity: 0.10, dismiss: dismiss)
                    .opacity(isPresented ? Double(novaVisibleFraction) : 0)
                    .allowsHitTesting(isPresented)
                    .animation(novaAnimation(opening: isPresented, backdrop: true), value: isPresented)
                    .zIndex(1)
                // Keep the viewport cap outside the surface that supplies height and travel.
                ZStack(alignment: .bottom) {
                    if isPresented {
                        styledPanel(styled, palette: palette, rhea: false, novaDismiss: dismiss)
                            .foregroundColor(palette.foreground)
                            .background(GeometryReader { panel in
                                Color.clear.preference(key: NovaDrawerPanelHeight.self, value: panel.size.height)
                            })
                            .offset(y: novaDrag)
                            .transition(novaSlide)
                            .accessibilityElement(children: .contain)
                            .accessibilityAction(.escape) { dismiss() }
                            .onAppear { novaPanelMounted = true }
                            .onDisappear {
                                guard !isPresented else { return }
                                DispatchQueue.main.async {
                                    guard !isPresented, novaPresentation == presentation else { return }
                                    // Keep the released drag until the departing panel is gone.
                                    novaDrag = 0
                                    novaPanelMounted = false
                                    if reduceMotion {
                                        onDismiss()
                                        return
                                    }
                                    pendingNovaDismissal = presentation
                                }
                            }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .frame(height: max(1, geometry.size.height - 96), alignment: .bottom)
                .zIndex(2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
        .onPreferenceChange(NovaDrawerPanelHeight.self) { [measuredHeight = $novaPanelHeight] height in
            if height > 0 { measuredHeight.wrappedValue = height }
        }
        .onChange(of: novaDragActive) { active in
            guard !active else { return }
            // A cancellation has no onEnded. Let a normal release choose dismissal first.
            DispatchQueue.main.async {
                if !novaDragActive && isPresented && novaDrag > 0 { settleNovaDrag() }
            }
        }
        .onChange(of: isPresented) { presented in
            guard presented else {
                observeCloseRequests(presented: false, generation: presentation)
                return
            }
            pendingNovaDismissal = nil
            let reopened = UUID()
            novaPresentation = reopened
            observeCloseRequests(presented: true, generation: reopened)
            novaExitDuration = novaDrawerDefaultExitDuration
            if novaDrag > 0 { settleNovaDrag() }
        }
        #if os(macOS) && DRAWER_CLOSE_REQUEST_AUDIT
        .onAppear { observeCloseRequests(presented: isPresented, generation: presentation) }
        #endif
    }

    private var novaExitRetainsInput: Bool {
        !isPresented && !reduceMotion && novaPanelMounted
    }

    private func deliverNovaDismissal(_ dismissal: UUID) {
        guard pendingNovaDismissal == dismissal, novaPresentation == dismissal, !isPresented else { return }
        pendingNovaDismissal = nil
        novaPresentation = UUID()
        onDismiss()
    }

    private var novaExitShield: some View {
        // Keep an independent hit target until the departing panel is removed.
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture {}
            .allowsHitTesting(novaExitRetainsInput)
            .accessibilityHidden(true)
            .transaction { transaction in
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
    }

    private var novaVisibleFraction: CGFloat {
        guard novaPanelHeight > 0 else { return 1 }
        return max(0, 1 - novaDrag / novaPanelHeight)
    }

    private func novaAnimation(opening: Bool, backdrop: Bool = false) -> Animation? {
        guard !reduceMotion else { return nil }
        // Base UI applies swipe strength to the panel while the backdrop keeps its default exit duration.
        let exitDuration = backdrop ? novaDrawerDefaultExitDuration : novaExitDuration
        let duration = opening ? 0.45 : exitDuration
        // Base UI uses separate curves for travel and backdrop opacity.
        return backdrop ? .timingCurve(0.32, 0.72, 0, 1, duration: duration)
                        : .timingCurve(0.22, 1, 0.36, 1, duration: duration)
    }

    private var novaSlide: AnyTransition {
        .modifier(active: NovaDrawerSlide(progress: 1, releasedOffset: novaDrag),
                  identity: NovaDrawerSlide(progress: 0, releasedOffset: novaDrag))
    }

    private func settleNovaDrag() {
        withAnimation(novaAnimation(opening: true)) { novaDrag = 0 }
    }

    private var novaDragGesture: some Gesture {
        let presentation = novaPresentation
        return DragGesture(coordinateSpace: .global)
            .updating($novaDragActive) { _, active, _ in active = true }
            .onChanged { value in
                guard isPresented else { return }
                novaDrag = max(0, value.translation.height)
            }
            .onEnded { value in
                guard isPresented else { return }
                // Project momentum with the native gesture on the older supported OS versions.
                let projectedTravel = max(value.translation.height, value.predictedEndTranslation.height)
                if novaPanelHeight > 0, value.translation.height > 0, projectedTravel > novaPanelHeight / 2 {
                    let remaining = novaPanelHeight - novaDrag
                    let duration = novaSwipeExitDuration(remaining: remaining, velocity: value.velocity.height)
                    novaCloseAction(generation: presentation, duration: duration)()
                } else {
                    settleNovaDrag()
                }
            }
    }

    // Base UI uses CSS px per millisecond and scales Nova's 400 ms exit.
    private func novaSwipeExitDuration(remaining: CGFloat, velocity: CGFloat) -> Double {
        let velocityPerMillisecond = velocity / 1_000
        guard remaining.isFinite, remaining > 0, velocityPerMillisecond.isFinite,
              velocityPerMillisecond > 0.2 else { return novaDrawerDefaultExitDuration }
        let milliseconds = min(360, max(80, remaining / min(4, velocityPerMillisecond)))
        let progress = Double((milliseconds - 80) / (360 - 80))
        return novaDrawerDefaultExitDuration * (0.1 + progress * 0.9)
    }

    @ViewBuilder
    private func handle(width: CGFloat, height: CGFloat, color: Color, inset: CGFloat,
                        requiresDownwardTravel: Bool = false) -> some View {
        let target = Capsule()
            .fill(color)
            .frame(width: width, height: height)
            .padding(.top, inset)
            .frame(maxWidth: .infinity, minHeight: 24, alignment: inset > 0 ? .top : .center)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
        if styled != nil && theme.preset == .nova {
            target.gesture(novaDragGesture)
        } else {
            target.gesture(
                DragGesture(coordinateSpace: .global)
                    .updating($drag) { value, offset, _ in offset = max(0, value.translation.height) }
                    .onEnded { value in
                        guard !requiresDownwardTravel || value.translation.height > 0 else { return }
                        if value.predictedEndTranslation.height > 90 { close() }
                    }
            )
        }
    }

    private func presented<Body: View>(_ body: Body, palette: Palette) -> some View {
        body
            .foregroundColor(palette.foreground)
            .offset(y: drag)
            .transition(.move(edge: .bottom))
            .accessibilityElement(children: .contain)
            .accessibilityAction(.escape) { close() }
            .onDisappear {
                guard !isPresented else { return }
                DispatchQueue.main.async {
                    if !isPresented { onDismiss() }
                }
            }
    }

    @ViewBuilder
    private func styledPanel(
        _ config: Styled, palette: Palette, rhea: Bool, novaDismiss: (@MainActor () -> Void)? = nil
    ) -> some View {
        let heading = Text(title)
            .font(.system(size: titleSize, weight: .medium))
            .accessibilityAddTraits(.isHeader)
        let dismiss = novaDismiss ?? close
        let closeButton = Button(action: dismiss) {
            Text(config.closeTitle).frame(maxWidth: .infinity)
        }
        .buttonStyle(Shadcn.ButtonStyle(config.actions == nil ? .primary : .outline))
        .keyboardShortcut(.cancelAction)
        let border = rhea && colorScheme == .light ? palette.card : palette.border

        let layout = Group {
            if #available(iOS 15, macOS 12, *) {
                FoundationPresentationFocus(heading: heading, close: closeButton, onActivate: dismiss) { heading, close in
                    regions(config, heading: heading, close: close, palette: palette, rhea: rhea)
                }
            } else {
                regions(config, heading: heading, close: closeButton, palette: palette, rhea: rhea)
            }
        }
        .environment(\.drawerCloseAction, novaDismiss ?? closeFromSlot)
        if !rhea, #available(iOS 17, macOS 14, *) {
            let shape = UnevenRoundedRectangle(topLeadingRadius: theme.cornerRadius + 2,
                                               topTrailingRadius: theme.cornerRadius + 2)
            surface(layout, shape: shape, palette: palette, border: border)
        } else {
            surface(layout, shape: RoundedRectangle(cornerRadius: rhea ? theme.cardCornerRadius : theme.cornerRadius + 2),
                    palette: palette, border: border)
                .shadow(color: .black.opacity(rhea ? 0.14 : 0), radius: 12, y: 4)
        }
    }

    private func surface<Layout: View, Outline: InsettableShape>(
        _ layout: Layout, shape: Outline, palette: Palette, border: Color
    ) -> some View {
        layout.background(shape.fill(palette.card))
            .clipShape(shape)
            .overlay(shape.strokeBorder(border).allowsHitTesting(false))
    }

    private func regions<Heading: View, Close: View>(
        _ config: Styled, heading: Heading, close: Close, palette: Palette, rhea: Bool
    ) -> some View {
        VStack(spacing: 0) {
            handle(width: rhea ? 100 : 96, height: rhea ? 6 : 4, color: palette.muted,
                   inset: 6, requiresDownwardTravel: true)
            VStack(spacing: 2) {
                heading
                if let description = config.description {
                    Text(description)
                        .font(.system(size: descriptionSize))
                        .foregroundColor(palette.mutedForeground)
                }
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .layoutPriority(1)

            let content = panel()
                .frame(maxWidth: .infinity)
                .padding(16)
            if #available(iOS 16, macOS 13, *) {
                ViewThatFits(in: .vertical) {
                    content.fixedSize(horizontal: false, vertical: true)
                    ScrollView { content }
                }
            } else {
                ScrollView { content }
            }

            VStack(spacing: 8) {
                if let actions = config.actions {
                    actions
                }
                close
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
            .layoutPriority(1)
        }
    }

    private func close() {
        close(novaDuration: novaDrawerDefaultExitDuration)
    }

    private func closeFromSlot() {
        guard isPresented else { return }
        close()
    }

    private func observeCloseRequests(presented: Bool, generation: UUID) {
        #if os(macOS) && DRAWER_CLOSE_REQUEST_AUDIT
        guard CommandLine.arguments.contains("--drawer-close-interlock") else { return }
        let ownerSource = $isPresented
        closeRequestGate.observe(generation: generation, presented: presented) { ownerSource.wrappedValue }
        #endif
    }

    private func novaCloseAction(
        generation: UUID, duration: Double = novaDrawerDefaultExitDuration
    ) -> @MainActor () -> Void {
        #if os(macOS) && DRAWER_CLOSE_REQUEST_AUDIT
        if CommandLine.arguments.contains("--drawer-close-interlock") {
            let gate = closeRequestGate
            return {
                let outcome = gate.request(generation: generation) {
                    novaExitDuration = duration
                    isPresented = false
                }
                if outcome == .vetoed { novaExitDuration = novaDrawerDefaultExitDuration }
                print("DRAWER_CLOSE_GATE generation=\(generation) outcome=\(outcome.rawValue)")
            }
        }
        #endif
        return { close(novaDuration: duration) }
    }

    private func close(novaDuration: Double) {
        if styled != nil, theme.preset == .nova {
            guard isPresented else { return }
            novaExitDuration = novaDuration
        }
        isPresented = false
        if novaDuration != novaDrawerDefaultExitDuration, isPresented {
            // A caller-controlled binding can decline the close.
            novaExitDuration = novaDrawerDefaultExitDuration
        }
    }
}

#if os(macOS) && DRAWER_CLOSE_REQUEST_AUDIT
// Shared by the persistent owner and handlers captured by a departing Nova panel.
private final class NovaDrawerCloseRequestGate {
    enum Outcome: String { case blocked, vetoed, accepted, invalidated }
    private enum Phase { case open, requesting, closed }

    private var generation: UUID?
    private var phase = Phase.closed
    private var readPresented: (() -> Bool)?

    func observe(generation: UUID, presented: Bool, readPresented: @escaping () -> Bool) {
        if presented {
            guard self.generation != generation else { return }
            self.generation = generation
            self.readPresented = readPresented
            phase = .open
        } else if self.generation == generation {
            phase = .closed
        }
    }

    func request(generation: UUID, write: () -> Void) -> Outcome {
        guard self.generation == generation, phase == .open, let readPresented else { return .blocked }
        guard readPresented() else {
            phase = .closed
            return .blocked
        }
        phase = .requesting
        write()
        guard self.generation == generation else { return .invalidated }
        if phase == .closed { return .accepted }
        if readPresented() {
            phase = .open
            return .vetoed
        }
        phase = .closed
        return .accepted
    }
}
#endif

/// A native button that toggles the binding passed to a `Drawer`.
/// A caller can restore trigger focus in the drawer's `onDismiss` callback.
public struct DrawerTrigger<Label: View>: View {
    @Binding private var isPresented: Bool
    private let label: Label
    private let style: Shadcn.ButtonStyle?

    public init(isPresented: Binding<Bool>, @ViewBuilder label: () -> Label) {
        self.init(isPresented: isPresented, style: nil, label: label())
    }

    private init(isPresented: Binding<Bool>, style: Shadcn.ButtonStyle?, label: Label) {
        _isPresented = isPresented
        self.style = style
        self.label = label
    }

    public var body: some View {
        let button = Button(action: { isPresented.toggle() }) { label }
            .accessibilityValue(isPresented ? Text("Expanded") : Text("Collapsed"))
        if let style {
            button.buttonStyle(style)
        } else {
            button
        }
    }
}

public extension DrawerTrigger where Label == Text {
    init(_ title: String, isPresented: Binding<Bool>, variant: Shadcn.ButtonStyle.Variant = .outline,
         size: Shadcn.ButtonStyle.Size? = nil) {
        let style = size.map { Shadcn.ButtonStyle(variant, size: $0) } ?? Shadcn.ButtonStyle(variant)
        self.init(isPresented: isPresented, style: style, label: Text(title))
    }
}

/// A close button for the nearest drawer's content or custom footer actions.
/// The caller's presentation binding can decline the dismissal.
public struct DrawerClose<Label: View>: View {
    @Environment(\.drawerCloseAction) private var dismiss
    private let label: Label
    private let style: Shadcn.ButtonStyle?

    public init(@ViewBuilder label: () -> Label) {
        self.init(style: nil, label: label())
    }

    private init(style: Shadcn.ButtonStyle?, label: Label) {
        self.style = style
        self.label = label
    }

    public var body: some View {
        let button = Button(action: { dismiss?() }) { label }
            .disabled(dismiss == nil)
        if let style {
            button.buttonStyle(style)
        } else {
            button
        }
    }
}

public extension DrawerClose where Label == Text {
    init(_ title: String, variant: Shadcn.ButtonStyle.Variant = .outline,
         size: Shadcn.ButtonStyle.Size? = nil) {
        let style = size.map { Shadcn.ButtonStyle(variant, size: $0) } ?? Shadcn.ButtonStyle(variant)
        self.init(style: style, label: Text(title))
    }
}

private struct DrawerCloseActionKey: EnvironmentKey {
    static let defaultValue: (@MainActor () -> Void)? = nil
}

private extension EnvironmentValues {
    var drawerCloseAction: (@MainActor () -> Void)? {
        get { self[DrawerCloseActionKey.self] }
        set { self[DrawerCloseActionKey.self] = newValue }
    }
}

private struct NovaDrawerPanelHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct NovaDrawerDismissalObserver: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    let dismissal: UUID?
    let inheritedIsEnabled: Bool
    let deliver: @MainActor (UUID) -> Void

    func body(content: Content) -> some View {
        content.onChange(of: isEnabled == inheritedIsEnabled ? dismissal : nil) { ready in
            guard let ready else { return }
            // Wait for the background update before the caller requests focus.
            DispatchQueue.main.async { deliver(ready) }
        }
    }
}

private struct NovaDrawerSlide: GeometryEffect {
    var progress: CGFloat
    let releasedOffset: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        // The panel already carries the finger's offset when a swipe dismisses it.
        let remaining = max(0, size.height - releasedOffset)
        return ProjectionTransform(CGAffineTransform(translationX: 0, y: progress * remaining))
    }
}
