import SwiftUI
#if os(macOS)
import AppKit
#endif

private let novaDrawerDefaultExitDuration = 0.40

public struct Drawer<Panel: View>: ViewModifier {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Binding private var isPresented: Bool
    @GestureState private var drag: CGFloat = 0
    @GestureState private var novaDragActive = false
    @State private var novaDrag: CGFloat = 0
    @State private var novaPanelHeight: CGFloat = 0
    @State private var novaExitDuration = novaDrawerDefaultExitDuration
    @State private var novaPanelMounted = false
    @State private var novaPresentation = UUID()
    #if os(macOS)
    @StateObject private var novaExitKeys = NovaDrawerExitKeys()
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
            #if os(macOS)
            .background(Group {
                if styled != nil && theme.preset == .nova, #available(macOS 14, *) {
                    NovaDrawerWindowAnchor(exitKeys: novaExitKeys, generation: novaPresentation, presentation: $isPresented)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            })
            .onChange(of: reduceMotion) { reduced in
                if reduced {
                    novaExitKeys.end()
                } else if styled != nil, theme.preset == .nova, isPresented, novaPanelMounted {
                    novaExitKeys.prepare(generation: novaPresentation, presentation: $isPresented)
                }
            }
            .onDisappear { novaExitKeys.end() }
            #endif
            .onChange(of: theme.preset) { preset in
                #if os(macOS)
                if preset != .nova { novaExitKeys.end() }
                #endif
                // Replacing the visible Nova branch leaves the presentation open in the new style.
                guard styled != nil, preset != .nova, isPresented else { return }
                novaPresentation = UUID()
                novaPanelMounted = false
                novaDrag = 0
                novaPanelHeight = 0
                novaExitDuration = novaDrawerDefaultExitDuration
            }
    }

    @ViewBuilder
    private func drawer(_ content: Content) -> some View {
        let isNova = theme.preset == .nova
        let blocksPointer = isPresented || (styled != nil && isNova && novaExitRetainsInput)
        #if os(macOS)
        let (disablesBackground, hidesBackground) = if #available(macOS 14, *) {
            // Keep the focusable background registered once its native window is shielded.
            (isPresented || (blocksPointer && !novaExitKeys.shields(novaPresentation)), blocksPointer)
        } else {
            (isPresented, isPresented)
        }
        #else
        let (disablesBackground, hidesBackground) = (isPresented, isPresented)
        #endif
        let background = content
            .disabled(disablesBackground)
            .allowsHitTesting(!blocksPointer)
            .accessibilityHidden(hidesBackground)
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

    private func backdrop(opacity: Double) -> some View {
        Color.black.opacity(opacity)
            .onTapGesture(perform: close)
            .accessibilityHidden(true)
    }

    private func novaOverlay(_ styled: Styled, palette: Palette) -> some View {
        let presentation = novaPresentation
        return GeometryReader { geometry in
            ZStack(alignment: .bottom) {
                backdrop(opacity: 0.10)
                    .opacity(isPresented ? Double(novaVisibleFraction) : 0)
                    .allowsHitTesting(isPresented)
                    .animation(novaAnimation(opening: isPresented, backdrop: true), value: isPresented)
                    .zIndex(1)
                // Keep the viewport cap outside the surface that supplies height and travel.
                ZStack(alignment: .bottom) {
                    if isPresented {
                        styledPanel(styled, palette: palette, rhea: false)
                            .foregroundColor(palette.foreground)
                            .background(GeometryReader { panel in
                                Color.clear.preference(key: NovaDrawerPanelHeight.self, value: panel.size.height)
                            })
                            .offset(y: novaDrag)
                            .transition(novaSlide)
                            .accessibilityElement(children: .contain)
                            .accessibilityAction(.escape) { close() }
                            .onAppear {
                                novaPanelMounted = true
                                #if os(macOS)
                                if isPresented, !reduceMotion {
                                    novaExitKeys.prepare(generation: novaPresentation, presentation: $isPresented)
                                }
                                #endif
                            }
                            .onDisappear {
                                guard !isPresented else { return }
                                DispatchQueue.main.async {
                                    guard !isPresented, novaPresentation == presentation else { return }
                                    // Keep the released drag until the departing panel is gone.
                                    novaDrag = 0
                                    novaPanelMounted = false
                                    if reduceMotion {
                                        #if os(macOS)
                                        novaExitKeys.end(generation: presentation)
                                        #endif
                                        onDismiss()
                                        return
                                    }
                                    // Re-enable the trigger before the caller restores focus.
                                    DispatchQueue.main.async {
                                        guard !isPresented, novaPresentation == presentation else { return }
                                        #if os(macOS)
                                        novaExitKeys.complete(generation: presentation)
                                        #endif
                                        onDismiss()
                                    }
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
                #if os(macOS)
                if novaExitRetainsInput {
                    novaExitKeys.prepare(generation: presentation, presentation: $isPresented)
                } else if !isPresented, !novaPanelMounted {
                    novaExitKeys.end(generation: novaPresentation)
                }
                #endif
                return
            }
            let reopened = UUID()
            novaPresentation = reopened
            #if os(macOS)
            if novaPanelMounted, !reduceMotion {
                novaExitKeys.prepare(generation: reopened, presentation: $isPresented)
            }
            #endif
            novaExitDuration = novaDrawerDefaultExitDuration
            if novaDrag > 0 { settleNovaDrag() }
        }
    }

    private var novaExitRetainsInput: Bool {
        !isPresented && !reduceMotion && novaPanelMounted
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
        DragGesture(coordinateSpace: .global)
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
                    close(novaDuration: novaSwipeExitDuration(remaining: remaining, velocity: value.velocity.height))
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
    private func styledPanel(_ config: Styled, palette: Palette, rhea: Bool) -> some View {
        let heading = Text(title)
            .font(.system(size: titleSize, weight: .medium))
            .accessibilityAddTraits(.isHeader)
        let closeButton = Button(action: close) {
            Text(config.closeTitle).frame(maxWidth: .infinity)
        }
        .buttonStyle(Shadcn.ButtonStyle(config.actions == nil ? .primary : .outline))
        .keyboardShortcut(.cancelAction)
        let border = rhea && colorScheme == .light ? palette.card : palette.border

        let layout = Group {
            if #available(iOS 15, macOS 12, *) {
                FoundationPresentationFocus(heading: heading, close: closeButton, onActivate: close) { heading, close in
                    regions(config, heading: heading, close: close, palette: palette, rhea: rhea)
                }
            } else {
                regions(config, heading: heading, close: closeButton, palette: palette, rhea: rhea)
            }
        }
        .environment(\.drawerCloseAction, closeFromSlot)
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

    private func close(novaDuration: Double) {
        let isStyledNova = styled != nil && theme.preset == .nova
        if isStyledNova {
            guard isPresented else { return }
            novaExitDuration = novaDuration
        }
        isPresented = false
        #if os(macOS)
        if isStyledNova, novaExitRetainsInput {
            novaExitKeys.prepare(generation: novaPresentation, presentation: $isPresented)
        }
        #endif
        if novaDuration != novaDrawerDefaultExitDuration, isPresented {
            // A caller-controlled binding can decline the close.
            novaExitDuration = novaDrawerDefaultExitDuration
        }
    }
}

#if os(macOS)
@MainActor
private final class NovaDrawerExitKeys: ObservableObject {
    @Published private var enabledGeneration: UUID?
    private var preparedGeneration: UUID?
    private var presentation: Binding<Bool>?
    private weak var anchor: NSView?
    private weak var monitoredWindow: NSWindow?
    private var monitor: Any?
    private var windowResignObserver: NSObjectProtocol?
    private var interceptedDowns: Set<UInt16> = []

    func shields(_ generation: UUID) -> Bool {
        guard enabledGeneration == generation, monitor != nil, let monitoredWindow else { return false }
        return anchor?.window === monitoredWindow
    }

    func prepare(generation: UUID, presentation: Binding<Bool>) {
        if monitor != nil, let monitoredWindow, anchor?.window === monitoredWindow {
            // Keep an intercepted key paired when this Drawer reverses or reopens in the same window.
            preparedGeneration = generation
            self.presentation = presentation
            if enabledGeneration != generation { self.enabledGeneration = generation }
            return
        }
        if preparedGeneration != generation { end() }
        preparedGeneration = generation
        self.presentation = presentation
        install(generation: generation)
    }

    func refresh(generation: UUID, presentation: Binding<Bool>) {
        if preparedGeneration == generation { self.presentation = presentation }
    }

    private func install(generation: UUID) {
        guard !shields(generation) else { return }
        guard monitor == nil, let window = anchor?.window else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self, weak window] event in
            guard let self, let window, anchor?.window === window,
                  NSApp.keyWindow === window, event.window === window,
                  event.windowNumber == window.windowNumber else { return event }
            return route(event)
        }
        guard monitor != nil else { return }
        monitoredWindow = window
        windowResignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.windowResignedKey() }
        }
        enabledGeneration = generation
    }

    func complete(generation: UUID) {
        guard preparedGeneration == generation else { return }
        preparedGeneration = nil
        presentation = nil
        enabledGeneration = nil
        // Fresh input can reach the background now. Keep only the unfinished physical key pairs.
        removeIdleMonitor()
    }

    func end(generation: UUID? = nil) {
        guard generation == nil || preparedGeneration == generation else { return }
        preparedGeneration = nil
        presentation = nil
        removeMonitor()
        enabledGeneration = nil
    }

    func attach(_ anchor: NSView) {
        self.anchor = anchor
        endIfWindowChanged()
        guard monitor == nil, anchor.window != nil, let generation = preparedGeneration else { return }
        DispatchQueue.main.async { [weak self, weak anchor] in
            guard let self, let anchor, self.anchor === anchor, preparedGeneration == generation else { return }
            install(generation: generation)
        }
    }

    func detach(_ anchor: NSView) {
        guard self.anchor === anchor else { return }
        self.anchor = nil
        preparedGeneration = nil
        presentation = nil
        endIfWindowChanged()
    }

    private func endIfWindowChanged() {
        guard monitor != nil, anchor?.window !== monitoredWindow else { return }
        removeMonitor()
        // AppKit can detach the anchor while SwiftUI is updating its view tree.
        DispatchQueue.main.async { [weak self] in
            guard let self, monitor == nil else { return }
            enabledGeneration = nil
        }
    }

    private func windowResignedKey() {
        interceptedDowns.removeAll()
        removeIdleMonitor()
    }

    private func removeIdleMonitor() {
        if preparedGeneration == nil && interceptedDowns.isEmpty { removeMonitor() }
    }

    private func removeMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let windowResignObserver { NotificationCenter.default.removeObserver(windowResignObserver) }
        monitor = nil
        windowResignObserver = nil
        monitoredWindow = nil
        interceptedDowns.removeAll()
    }

    private func route(_ event: NSEvent) -> NSEvent? {
        let exiting = preparedGeneration != nil && presentation?.wrappedValue == false
        let result = filter(event, exiting: exiting)
        removeIdleMonitor()
        return result
    }

    private func filter(_ event: NSEvent, exiting: Bool) -> NSEvent? {
        let unmodified = event.modifierFlags.intersection([.command, .control, .option, .shift, .help]).isEmpty
        if event.type == .keyUp {
            let matchingDown = interceptedDowns.remove(event.keyCode) != nil
            return unmodified && matchingDown ? nil : event
        }
        guard event.type == .keyDown else { return event }
        if event.isARepeat {
            if unmodified && interceptedDowns.contains(event.keyCode) { return nil }
        } else {
            interceptedDowns.remove(event.keyCode)
        }
        guard exiting, unmodified, Self.isDrawerKey(event) else { return event }
        if !event.isARepeat { interceptedDowns.insert(event.keyCode) }
        return nil
    }

    private static func isDrawerKey(_ event: NSEvent) -> Bool {
        if let key = event.specialKey {
            switch key {
            case .upArrow, .downArrow, .leftArrow, .rightArrow, .home, .end, .pageUp, .pageDown,
                 .tab, .backTab, .enter, .carriageReturn, .newline, .backspace, .delete, .deleteForward:
                return true
            default:
                return false
            }
        }
        // Ordinary text keys, Space, and Escape. Leave unrecognized function keys to AppKit.
        return !event.modifierFlags.contains(.function) && event.charactersIgnoringModifiers?.isEmpty == false
    }
}

private struct NovaDrawerWindowAnchor: NSViewRepresentable {
    let exitKeys: NovaDrawerExitKeys
    let generation: UUID
    let presentation: Binding<Bool>

    func makeNSView(context: Context) -> Anchor {
        let view = Anchor()
        view.exitKeys = exitKeys
        return view
    }

    func updateNSView(_ view: Anchor, context: Context) {
        exitKeys.refresh(generation: generation, presentation: presentation)
    }

    static func dismantleNSView(_ view: Anchor, coordinator: ()) {
        view.exitKeys?.detach(view)
        view.exitKeys = nil
    }

    final class Anchor: NSView {
        var exitKeys: NovaDrawerExitKeys?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            exitKeys?.attach(self)
        }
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
