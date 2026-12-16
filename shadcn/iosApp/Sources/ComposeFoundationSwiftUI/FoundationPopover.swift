import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

public enum PopoverAlignment: Sendable {
    case start, center, end
}

public struct Popover<PopoverContent: View>: ViewModifier {
    @Environment(\.self) private var environment
    @Binding private var isPresented: Bool

    private let arrowEdge: Edge
    private let alignment: PopoverAlignment
    private let width: CGFloat?
    private let alignmentOffset: CGFloat
    private let takesFocus: Bool
    private let onPanelHover: ((Bool) -> Void)?
    private let onDismiss: () -> Void
    private let popoverContent: () -> PopoverContent

    public init(
        isPresented: Binding<Bool>,
        arrowEdge: Edge = .top,
        @ViewBuilder content: @escaping () -> PopoverContent
    ) {
        self.init(isPresented: isPresented, arrowEdge: arrowEdge, onDismiss: {}, content: content)
    }

    public init(
        isPresented: Binding<Bool>,
        arrowEdge: Edge = .top,
        onDismiss: @escaping () -> Void,
        @ViewBuilder content: @escaping () -> PopoverContent
    ) {
        self.init(isPresented: isPresented, arrowEdge: arrowEdge, alignment: .center,
                  onDismiss: onDismiss, content: content)
    }

    /// Positions content at the start, center, or end of the trigger's cross axis.
    /// The width includes panel padding and is clamped to the available viewport.
    public init(
        isPresented: Binding<Bool>,
        arrowEdge: Edge = .top,
        alignment: PopoverAlignment,
        width: CGFloat? = nil,
        onDismiss: @escaping () -> Void = {},
        @ViewBuilder content: @escaping () -> PopoverContent
    ) {
        self.init(isPresented: isPresented, arrowEdge: arrowEdge, alignment: alignment, width: width,
                  alignmentOffset: 0, takesFocus: true, onPanelHover: nil, onDismiss: onDismiss, content: content)
    }

    init(
        isPresented: Binding<Bool>, arrowEdge: Edge = .top, alignment: PopoverAlignment = .center,
        width: CGFloat?, alignmentOffset: CGFloat, takesFocus: Bool, onPanelHover: ((Bool) -> Void)?,
        onDismiss: @escaping () -> Void = {}, @ViewBuilder content: @escaping () -> PopoverContent
    ) {
        self._isPresented = isPresented
        self.arrowEdge = arrowEdge
        self.alignment = alignment
        self.width = width
        self.alignmentOffset = alignmentOffset
        self.takesFocus = takesFocus
        self.onPanelHover = onPanelHover
        self.onDismiss = onDismiss
        self.popoverContent = content
    }

    public func body(content: Content) -> some View {
        #if os(macOS)
        content.backgroundPreferenceValue(PairedPopoverTriggerBounds.self) { bounds in
            GeometryReader { geometry in
                let region = bounds.count == 1 ? geometry[bounds[0]] : .null
                let anchor = CGRect(origin: .zero, size: geometry.size)
                FoundationPopoverAnchor(
                    isPresented: isPresented,
                    placement: placement,
                    takesFocus: takesFocus,
                    panel: panel,
                    requestDismissal: { isPresented = false }, onDismiss: onDismiss,
                    isPairedTrigger: !anchor.isEmpty && region == anchor,
                    isStillPresented: { isPresented }
                )
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .transformPreference(PairedPopoverTriggerBounds.self) { $0.removeAll() }
        #elseif os(iOS)
        content.background(FoundationPopoverAnchor(
            isPresented: $isPresented, placement: placement, takesFocus: takesFocus, panel: panel,
            animatesNova: takesFocus && environment.shadcnTheme.preset == .nova
                && !environment.accessibilityReduceMotion,
            onDismiss: onDismiss
        ).allowsHitTesting(false).accessibilityHidden(true))
        .background(Group {
            if isPresented && !takesFocus {
                // A passive overlay never joins the key window's responder chain.
                Button { isPresented = false } label: {
                    Color.clear
                }
                .buttonStyle(PlainButtonStyle())
                .keyboardShortcut(.cancelAction)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        })
        #else
        content.popover(isPresented: $isPresented, arrowEdge: arrowEdge) {
            panel.onDisappear { if !isPresented { onDismiss() } }
        }
        #endif
    }

    private var placement: PopoverPlacement {
        PopoverPlacement(edge: placementEdge, alignment: alignment,
                         rightToLeft: environment.layoutDirection == .rightToLeft,
                         width: width, alignmentOffset: alignmentOffset, usesSafeArea: !environment.foundationPopoverFullViewport)
    }

    private var placementEdge: Edge {
        guard environment.layoutDirection == .rightToLeft else { return arrowEdge }
        switch arrowEdge {
        case .leading: return .trailing
        case .trailing: return .leading
        default: return arrowEdge
        }
    }

    private var panel: some View {
        let theme = environment.shadcnTheme
        let palette = theme.palette(for: environment.colorScheme)
        let shape = RoundedRectangle(cornerRadius: theme.popoverCornerRadius)
        let content = popoverContent()
            .padding(theme.preset?.metrics.popoverPadding ?? 12)
            .frame(maxWidth: width == nil ? nil : .infinity, alignment: .leading)
            .foregroundColor(palette.foreground)
            .background(shape.fill(palette.card))
            .overlay(shape.strokeBorder(theme.preset == .nova ? palette.foreground.opacity(0.10) : palette.border)
                .allowsHitTesting(false))
            .accentColor(palette.primary)
            .accessibilityAction(.escape) { isPresented = false }
            .environment(\.shadcnTheme, theme)
            .environment(\.colorScheme, environment.colorScheme)
            .environment(\.layoutDirection, environment.layoutDirection)
            .environment(\.locale, environment.locale)
            .environment(\.sizeCategory, environment.sizeCategory)
        return Group {
            if let onPanelHover { content.onHover(perform: onPanelHover) }
            else { content }
        }
    }
}

/// Toggles a Popover's binding from a native button. Apply Popover directly to
/// this trigger with the same binding to anchor the panel to the button's frame.
public struct PopoverTrigger<Label: View>: View {
    #if os(macOS)
    @Environment(\.isEnabled) private var isEnabled
    #endif
    @Binding private var isPresented: Bool
    private let label: Label

    public init(isPresented: Binding<Bool>, @ViewBuilder label: () -> Label) {
        self._isPresented = isPresented
        self.label = label()
    }

    public var body: some View {
        Button(action: { isPresented.toggle() }) { label }
            .accessibilityValue(isPresented ? Text("Expanded") : Text("Collapsed"))
        #if os(macOS)
            .anchorPreference(key: PairedPopoverTriggerBounds.self, value: .bounds) { isEnabled ? [$0] : [] }
        #endif
    }
}

public extension PopoverTrigger where Label == Text {
    init(_ title: String, isPresented: Binding<Bool>) {
        self.init(isPresented: isPresented) { Text(title) }
    }
}

private struct PopoverFullViewportKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var foundationPopoverFullViewport: Bool {
        get { self[PopoverFullViewportKey.self] }
        set { self[PopoverFullViewportKey.self] = newValue }
    }
}

private struct PopoverPlacement {
    private static let gap: CGFloat = 4

    enum Side {
        case above, below, left, right
    }

    struct Resolved {
        let frame: CGRect
        let side: Side

        var openingDisplacement: CGSize {
            switch side {
            case .above: CGSize(width: 0, height: 8)
            case .below: CGSize(width: 0, height: -8)
            case .left: CGSize(width: 8, height: 0)
            case .right: CGSize(width: -8, height: 0)
            }
        }

        func contactPoint(for anchor: CGRect) -> CGPoint {
            let x = min(max(0, anchor.midX - frame.minX), frame.width)
            let y = min(max(0, anchor.midY - frame.minY), frame.height)
            let overlapsVertically = frame.minY < anchor.maxY && frame.maxY > anchor.minY
            switch side {
            case .above:
                return CGPoint(x: x, y: overlapsVertically ? anchor.midY - frame.minY : frame.height + PopoverPlacement.gap)
            case .below:
                return CGPoint(x: x, y: overlapsVertically ? anchor.midY - frame.minY : -PopoverPlacement.gap)
            case .left:
                return CGPoint(x: frame.width + PopoverPlacement.gap, y: y)
            case .right:
                return CGPoint(x: -PopoverPlacement.gap, y: y)
            }
        }
    }

    let edge: Edge
    let alignment: PopoverAlignment
    let rightToLeft: Bool
    let width: CGFloat?
    let alignmentOffset: CGFloat
    let usesSafeArea: Bool

    #if os(macOS)
    func frame(size: CGSize, anchor: CGRect, viewport: CGRect) -> CGRect {
        resolve(size: size, anchor: anchor, viewport: viewport).frame
    }
    #endif

    func resolve(size: CGSize, anchor: CGRect, viewport: CGRect) -> Resolved {
        let gap = Self.gap
        let beforeX = anchor.minX - gap - size.width
        let afterX = anchor.maxX + gap
        let beforeY = anchor.minY - gap - size.height
        let afterY = anchor.maxY + gap
        var x = anchor.midX - size.width / 2
        var y = anchor.midY - size.height / 2
        switch alignment {
        case .center:
            break
        case .start, .end:
            if edge == .top || edge == .bottom {
                let physicalLeft = (alignment == .start) != rightToLeft
                x = physicalLeft ? anchor.minX : anchor.maxX - size.width
            } else {
                y = alignment == .start ? anchor.minY : anchor.maxY - size.height
            }
        }
        let side: Side
        switch edge {
        case .top:
            side = afterY + size.height <= viewport.maxY ? .below : .above
            y = side == .below ? afterY : beforeY
        case .bottom:
            side = beforeY >= viewport.minY ? .above : .below
            y = side == .above ? beforeY : afterY
        case .leading:
            side = afterX + size.width <= viewport.maxX ? .right : .left
            x = side == .right ? afterX : beforeX
        case .trailing:
            side = beforeX >= viewport.minX ? .left : .right
            x = side == .left ? beforeX : afterX
        }
        if edge == .top || edge == .bottom {
            x += rightToLeft ? -alignmentOffset : alignmentOffset
        } else {
            y += alignmentOffset
        }
        x = min(max(x, viewport.minX), viewport.maxX - size.width)
        y = min(max(y, viewport.minY), viewport.maxY - size.height)
        return Resolved(frame: CGRect(origin: CGPoint(x: x, y: y), size: size), side: side)
    }
}

#if os(iOS)
private struct FoundationPopoverAnchor<Panel: View>: UIViewRepresentable {
    @Binding var isPresented: Bool
    let placement: PopoverPlacement
    let takesFocus: Bool
    let panel: Panel
    let animatesNova: Bool
    let onDismiss: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> Anchor {
        let view = Anchor()
        view.didChangeFrame = { [weak coordinator = context.coordinator] anchor in
            coordinator?.refresh(from: anchor)
        }
        return view
    }

    func updateUIView(_ view: Anchor, context: Context) {
        context.coordinator.configuration = self
        view.scheduleRefresh()
    }

    static func dismantleUIView(_ view: Anchor, coordinator: Coordinator) {
        view.didChangeFrame = nil
        coordinator.remove()
    }

    final class Anchor: UIView {
        var didChangeFrame: ((Anchor) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            scheduleRefresh()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            scheduleRefresh()
        }

        func scheduleRefresh() {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                didChangeFrame?(self)
            }
        }
    }

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var configuration: FoundationPopoverAnchor?
        private var host: PopoverHost?
        private var sizingHost: UIHostingController<MeasuredPanel>?
        private var overlayWindow: PopoverWindow?
        private weak var returnWindow: UIWindow?
        private weak var passiveAnchor: Anchor?
        private var outsideTap: UITapGestureRecognizer?
        private let motion = PanelMotion()
        private var generation: UInt64 = 0

        private var animation: Animation {
            .timingCurve(0.25, 0.1, 0.25, 1, duration: 0.10)
        }

        func refresh(from anchor: Anchor) {
            guard let configuration, let window = anchor.window,
                  let scene = window.windowScene else {
                remove()
                return
            }
            if overlayWindow != nil && returnWindow !== window { remove(restoreKey: false) }

            if !configuration.isPresented {
                removeOutsideTap()
                if let overlayWindow {
                    // A passive card can reset to the focus-taking configuration as it closes.
                    let animates = configuration.animatesNova && overlayWindow.passiveHitRegion == nil
                    close(from: anchor, animates: animates)
                }
                return
            }

            let placement = configuration.placement
            let viewport = placement.usesSafeArea
                ? window.bounds.inset(by: window.safeAreaInsets).insetBy(dx: 8, dy: 8)
                : window.bounds.insetBy(dx: 5, dy: 5)
            guard viewport.width > 0, viewport.height > 0 else { return }

            let width = placement.width.map { min(max(1, $0), viewport.width) }
            let panel = MeasuredPanel(content: configuration.panel, width: width)
            let measurement = sizingHost ?? UIHostingController(rootView: panel)
            sizingHost = measurement
            measurement.rootView = panel
            let proposal = CGSize(width: width ?? min(288, viewport.width), height: viewport.height)
            let measured: CGSize
            if #available(iOS 16, *) {
                measured = measurement.sizeThatFits(in: proposal)
            } else {
                measured = measurement.view.systemLayoutSizeFitting(
                    proposal, withHorizontalFittingPriority: .fittingSizeLevel,
                    verticalFittingPriority: .fittingSizeLevel
                )
            }
            let size = CGSize(
                width: width ?? min(max(1, measured.width), viewport.width),
                height: min(max(1, measured.height), viewport.height)
            )
            let anchorFrame = anchor.convert(anchor.bounds, to: window)
            let resolved = placement.resolve(size: size, anchor: anchorFrame, viewport: viewport)
            let surface = Surface(panel: configuration.panel, frame: resolved.frame,
                                  contact: resolved.contactPoint(for: anchorFrame),
                                  openingDisplacement: resolved.openingDisplacement,
                                  motion: motion) { [weak self] in self?.dismiss() }
            if let host, let overlayWindow {
                overlayWindow.frame = window.frame
                host.rootView = surface
                configureFocus(of: overlayWindow, host: host, parent: window, frame: resolved.frame,
                               takesFocus: configuration.takesFocus)
                if motion.pose == .closing || (motion.pose == .entering && !configuration.animatesNova) {
                    show(animates: configuration.animatesNova)
                }
            } else {
                generation &+= 1
                if #available(iOS 17, *), configuration.animatesNova {
                    motion.pose = .entering
                } else {
                    motion.pose = .shown
                }
                let host = PopoverHost(rootView: surface)
                host.dismiss = surface.dismiss
                host.view.backgroundColor = .clear
                host.view.isOpaque = false
                let overlay = PopoverWindow(windowScene: scene)
                if #available(iOS 17, *) {
                    overlay.isPresentationOpen = { [weak self] in
                        guard let current = self?.configuration, current.animatesNova else { return true }
                        return current.isPresented
                    }
                }
                overlay.backgroundColor = .clear
                overlay.isOpaque = false
                overlay.windowLevel = UIWindow.Level(rawValue: window.windowLevel.rawValue + 1)
                overlay.frame = window.frame
                overlay.rootViewController = host
                self.host = host
                overlayWindow = overlay
                returnWindow = window
                configureFocus(of: overlay, host: host, parent: window, frame: resolved.frame,
                               takesFocus: configuration.takesFocus)
                if motion.pose == .entering {
                    let entry = generation
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.generation == entry, let current = self.configuration,
                              current.isPresented else { return }
                        self.show(animates: current.animatesNova)
                    }
                } else {
                    announceToVoiceOver()
                }
            }
            updateOutsideTap(in: window, anchor: anchor, passive: !configuration.takesFocus)
        }

        private func updateOutsideTap(in window: UIWindow, anchor: Anchor, passive: Bool) {
            guard passive else {
                removeOutsideTap()
                return
            }
            passiveAnchor = anchor
            guard outsideTap == nil else { return }
            let tap = UITapGestureRecognizer(target: self, action: #selector(dismissFromOutsideTap))
            tap.delegate = self
            tap.cancelsTouchesInView = false
            tap.delaysTouchesBegan = false
            tap.delaysTouchesEnded = false
            window.addGestureRecognizer(tap)
            outsideTap = tap
        }

        private func removeOutsideTap() {
            if let outsideTap { outsideTap.view?.removeGestureRecognizer(outsideTap) }
            outsideTap = nil
            passiveAnchor = nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let anchor = passiveAnchor, let parent = anchor.window, gestureRecognizer.view === parent,
                  let overlayWindow, let frame = overlayWindow.passiveHitRegion else { return false }
            let panel = parent.convert(frame, from: overlayWindow)
            return !anchor.bounds.contains(touch.location(in: anchor)) && !panel.contains(touch.location(in: parent))
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive press: UIPress) -> Bool {
            false
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            gestureRecognizer === outsideTap
        }

        @objc private func dismissFromOutsideTap() {
            guard let configuration, configuration.isPresented, !configuration.takesFocus else { return }
            dismiss()
        }

        private func configureFocus(of window: PopoverWindow, host: PopoverHost, parent: UIWindow,
                                    frame: CGRect, takesFocus: Bool) {
            let modeChanged = (window.passiveHitRegion != nil) == takesFocus
            window.passiveHitRegion = takesFocus ? nil : frame
            host.view.accessibilityViewIsModal = takesFocus
            guard window.isHidden || modeChanged else { return }
            if takesFocus {
                guard !window.isKeyWindow else { return }
                window.makeKeyAndVisible()
                if !UIAccessibility.isVoiceOverRunning { host.becomeFirstResponder() }
            } else {
                window.isHidden = false
                if window.isKeyWindow { parent.makeKey() }
            }
        }

        private func show(animates: Bool) {
            generation &+= 1
            let presentation = generation
            overlayWindow?.blocksKeyPresses = false
            if #available(iOS 17, *), animates {
                withAnimation(animation, completionCriteria: .removed) {
                    motion.pose = .shown
                } completion: { [weak self] in
                    guard let self, self.generation == presentation,
                          self.configuration?.isPresented == true else { return }
                    self.announceToVoiceOver()
                }
            } else {
                withAnimation(nil) { motion.pose = .shown }
                announceToVoiceOver()
            }
        }

        private func close(from anchor: Anchor, animates: Bool) {
            if motion.pose == .closing {
                if !animates { finishClose(generation: generation, from: anchor, animated: true) }
                return
            }
            generation &+= 1
            let dismissal = generation
            if #available(iOS 17, *), animates, motion.pose != .entering {
                overlayWindow?.blocksKeyPresses = true
                withAnimation(animation, completionCriteria: .removed) {
                    motion.pose = .closing
                } completion: { [weak self, weak anchor] in
                    guard let anchor else { return }
                    self?.finishClose(generation: dismissal, from: anchor, animated: true)
                }
            } else {
                finishClose(generation: dismissal, from: anchor, animated: false)
            }
        }

        private func finishClose(generation dismissal: UInt64, from anchor: Anchor, animated: Bool) {
            guard generation == dismissal, let closing = configuration, !closing.isPresented,
                  let window = anchor.window, window === returnWindow else { return }
            remove()
            if !animated {
                DispatchQueue.main.async { closing.onDismiss() }
                return
            }
            let removed = generation
            // UIKit updates the presenting window's focus after making it key.
            DispatchQueue.main.async { [weak self, weak anchor] in
                guard let self, self.generation == removed, anchor?.window === window,
                      let configuration = self.configuration, !configuration.isPresented else { return }
                configuration.onDismiss()
            }
        }

        private func announceToVoiceOver() {
            if overlayWindow?.isKeyWindow == true, UIAccessibility.isVoiceOverRunning {
                UIAccessibility.post(notification: .screenChanged, argument: nil)
            }
        }

        private func dismiss() {
            guard let configuration, configuration.isPresented else { return }
            configuration.isPresented = false
        }

        func remove(restoreKey: Bool = true) {
            generation &+= 1
            removeOutsideTap()
            let overlay = overlayWindow
            let owner = returnWindow
            let scene = overlay?.windowScene
            let returnsKey = restoreKey && overlay?.isKeyWindow == true
            overlay?.isHidden = true
            overlay?.rootViewController = nil
            host = nil
            sizingHost = nil
            overlayWindow = nil
            returnWindow = nil
            motion.pose = .shown
            if returnsKey, let owner, let scene, owner.windowScene === scene, !owner.isHidden,
               scene.activationState == .foregroundActive {
                let currentKey = scene.windows.first(where: \.isKeyWindow)
                if currentKey == nil || currentKey === overlay { owner.makeKey() }
            }
        }
    }

    @MainActor
    private final class PopoverWindow: UIWindow {
        var blocksKeyPresses = false
        var passiveHitRegion: CGRect?
        var isPresentationOpen: (() -> Bool)?
        private var suppressedKeys: Set<UIKeyboardHIDUsage> = []

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            if let passiveHitRegion, !passiveHitRegion.contains(point) { return nil }
            return super.hitTest(point, with: event)
        }

        override func sendEvent(_ event: UIEvent) {
            if let event = event as? UIPressesEvent {
                // The binding may close the presentation before SwiftUI refreshes the overlay.
                let blocksKeys = blocksKeyPresses || isPresentationOpen?() == false
                if blocksKeys || !suppressedKeys.isEmpty {
                    let allowed = event.allPresses.filter { allows($0, blocksKeys: blocksKeys) }
                    if allowed.count != event.allPresses.count {
                        forward(allowed, in: event)
                        return
                    }
                }
            }
            super.sendEvent(event)
        }

        private func allows(_ press: UIPress, blocksKeys: Bool) -> Bool {
            guard let code = press.key?.keyCode else { return true }
            switch press.phase {
            case .began:
                if blocksKeys {
                    suppressedKeys.insert(code)
                    return false
                }
                suppressedKeys.remove(code)
                return true
            case .changed:
                return !blocksKeys && !suppressedKeys.contains(code)
            case .ended, .cancelled:
                return suppressedKeys.remove(code) == nil
            default:
                return true
            }
        }

        private func forward(_ presses: Set<UIPress>, in event: UIPressesEvent) {
            // UIKit sends the original batch as a unit. Deliver the accepted subset to
            // each press's original responder so a blocked key cannot swallow another key's release.
            let deliveries = presses.map { press in (responder: press.responder ?? self, press: press) }
            for group in Dictionary(grouping: deliveries, by: { ObjectIdentifier($0.responder) }).values {
                guard let responder = group.first?.responder else { continue }
                for (phase, presses) in Dictionary(grouping: group.map(\.press), by: \.phase) {
                    let subset = Set(presses)
                    switch phase {
                    case .began: responder.pressesBegan(subset, with: event)
                    case .changed: responder.pressesChanged(subset, with: event)
                    case .ended: responder.pressesEnded(subset, with: event)
                    case .cancelled: responder.pressesCancelled(subset, with: event)
                    default: break
                    }
                }
            }
        }
    }

    private struct MeasuredPanel: View {
        let content: Panel
        let width: CGFloat?

        var body: some View { content.frame(width: width) }
    }

    struct Surface: View {
        let panel: Panel
        let frame: CGRect
        let contact: CGPoint
        let openingDisplacement: CGSize
        @ObservedObject var motion: PanelMotion
        let dismiss: () -> Void

        var body: some View {
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle()).onTapGesture(perform: dismiss).accessibilityHidden(true)
                panel
                    .frame(width: frame.width, height: frame.height)
                    .compositingGroup()
                    .shadow(color: .black.opacity(0.12), radius: 4, y: 3)
                    .modifier(PanelTransform(
                        scale: motion.pose == .shown ? 1 : 0.95,
                        openingAmount: motion.pose == .entering ? 1 : 0,
                        contact: contact, openingDisplacement: openingDisplacement
                    ))
                    .opacity(motion.pose == .shown ? 1 : 0)
                    .allowsHitTesting(motion.pose != .closing)
                    .accessibilityHidden(motion.pose == .closing)
                    .position(x: frame.midX, y: frame.midY)
            }
            .ignoresSafeArea()
        }
    }

    @MainActor
    final class PanelMotion: ObservableObject {
        enum Pose { case entering, shown, closing }
        @Published var pose = Pose.shown
    }

    private struct PanelTransform: GeometryEffect {
        var scale: CGFloat
        var openingAmount: CGFloat
        let contact: CGPoint
        let openingDisplacement: CGSize

        var animatableData: AnimatablePair<CGFloat, CGFloat> {
            get { AnimatablePair(scale, openingAmount) }
            set { (scale, openingAmount) = (newValue.first, newValue.second) }
        }

        func effectValue(size: CGSize) -> ProjectionTransform {
            ProjectionTransform(CGAffineTransform(
                a: scale, b: 0, c: 0, d: scale,
                tx: (1 - scale) * contact.x + openingAmount * openingDisplacement.width,
                ty: (1 - scale) * contact.y + openingAmount * openingDisplacement.height
            ))
        }
    }

    final class PopoverHost: UIHostingController<Surface> {
        var dismiss: (() -> Void)?
        override var canBecomeFirstResponder: Bool { true }

        override var keyCommands: [UIKeyCommand]? {
            [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(close))]
        }

        @objc private func close() { dismiss?() }

        override func accessibilityPerformEscape() -> Bool {
            close()
            return true
        }
    }
}
#elseif os(macOS)
private struct PairedPopoverTriggerBounds: PreferenceKey {
    static var defaultValue: [Anchor<CGRect>] { [] }

    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) {
        value.append(contentsOf: nextValue())
    }
}

private struct FoundationPopoverAnchor<Panel: View>: NSViewRepresentable {
    let isPresented: Bool
    let placement: PopoverPlacement
    let takesFocus: Bool
    let panel: Panel
    let requestDismissal: () -> Void
    let onDismiss: () -> Void
    let isPairedTrigger: Bool
    let isStillPresented: () -> Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> Anchor {
        let view = Anchor()
        view.didChangeFrame = { [weak coordinator = context.coordinator] anchor in
            coordinator?.refresh(from: anchor)
        }
        return view
    }

    func updateNSView(_ view: Anchor, context: Context) {
        context.coordinator.configuration = self
        view.scheduleRefresh()
    }

    static func dismantleNSView(_ view: Anchor, coordinator: Coordinator) {
        view.didChangeFrame = nil
        coordinator.remove()
    }

    final class Anchor: NSView {
        var didChangeFrame: ((Anchor) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleRefresh()
        }

        override func layout() {
            super.layout()
            scheduleRefresh()
        }

        func scheduleRefresh() {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                didChangeFrame?(self)
            }
        }
    }

    @MainActor final class Coordinator: NSObject, NSWindowDelegate {
        private struct TriggerPress {
            let id = UUID()
            let eventNumber: Int
            let timestamp: TimeInterval
        }

        var configuration: FoundationPopoverAnchor?
        var host: NSHostingView<MeasuredPanel>?
        private var popover: PopoverPanel?
        private var mouseMonitor: Any?
        private var triggerPress: TriggerPress?
        private var triggerDeactivationObserver: NSObjectProtocol?
        private weak var triggerAnchor: Anchor?

        func refresh(from anchor: Anchor) {
            if let configuration, !configuration.isPresented {
                let wasPresented = popover != nil
                remove()
                if wasPresented { configuration.onDismiss() }
                return
            }
            guard let configuration, let parent = anchor.window,
                  let screen = parent.screen else {
                remove()
                return
            }
            if popover?.parent !== parent { remove() }
            triggerAnchor = anchor
            let viewport = screen.visibleFrame
            let bounds = CGRect(origin: .zero, size: viewport.size).insetBy(dx: 8, dy: 8)

            let placement = configuration.placement
            let width = placement.width.map { min(max(1, $0), bounds.width) }
            let panel = MeasuredPanel(content: configuration.panel, width: width)
            let isOpening = popover == nil
            if isOpening {
                let host = NSHostingView(rootView: panel)
                let popover = PopoverPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
                popover.takesFocus = configuration.takesFocus
                popover.isOpaque = false
                popover.backgroundColor = .clear
                popover.hasShadow = true
                popover.contentView = host
                popover.delegate = self
                popover.dismiss = { [weak self] in self?.dismiss() }
                self.host = host
                self.popover = popover
                parent.addChildWindow(popover, ordered: .above)

                mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown,
                                                                           .leftMouseUp, .keyDown]) {
                    [weak self, weak popover] event in
                    guard let self else { return event }
                    if event.type == .keyDown { return self.handlePassiveEscape(event) }
                    if let popover { self.handleMouse(event, popover: popover) }
                    return event
                }
            }

            guard let host, let popover else { return }
            let focusChanged = popover.takesFocus != configuration.takesFocus
            popover.takesFocus = configuration.takesFocus
            host.rootView = panel
            let measured = host.fittingSize
            let size = CGSize(
                width: min(max(1, measured.width), bounds.width),
                height: min(max(1, measured.height), bounds.height)
            )
            let trigger = parent.convertToScreen(anchor.convert(anchor.bounds, to: nil))
            let localAnchor = CGRect(x: trigger.minX - viewport.minX, y: viewport.maxY - trigger.maxY,
                                     width: trigger.width, height: trigger.height)
            let frame = placement.frame(size: size, anchor: localAnchor, viewport: bounds)
            popover.setFrame(
                CGRect(x: viewport.minX + frame.minX, y: viewport.maxY - frame.maxY,
                       width: frame.width, height: frame.height),
                display: true
            )
            // Adding a child window can make it visible before it becomes key.
            if isOpening || focusChanged {
                if configuration.takesFocus {
                    popover.makeKeyAndOrderFront(nil)
                } else {
                    popover.orderFront(nil)
                    if popover.isKeyWindow { parent.makeKey() }
                }
            }
        }

        private func handlePassiveEscape(_ event: NSEvent) -> NSEvent? {
            guard configuration?.takesFocus == false, configuration?.isStillPresented() == true,
                  event.keyCode == 53, let parent = triggerAnchor?.window, event.window === parent,
                  event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty else { return event }
            dismiss()
            return nil
        }

        func windowDidResignKey(_ notification: Notification) {
            guard configuration?.takesFocus == true else { return }
            if NSApplication.shared.isActive, let press = triggerPress,
               let currentEvent = NSApplication.shared.currentEvent,
               let parent = triggerAnchor?.window, currentEvent.window === parent,
               (isRelease(currentEvent, of: press) || (currentEvent.type == .leftMouseDown &&
                   currentEvent.eventNumber == press.eventNumber && currentEvent.timestamp == press.timestamp)) {
                observeTriggerDeactivation(of: press.id)
                observeTrackedRelease(of: press.id)
                return
            }
            dismiss()
        }

        private func handleMouse(_ event: NSEvent, popover: PopoverPanel) {
            if event.type == .leftMouseUp {
                if let press = triggerPress, isRelease(event, of: press) {
                    DispatchQueue.main.async { [weak self] in self?.finishTriggerPress(press.id) }
                }
                return
            }
            guard event.window !== popover else { return }
            if configuration?.takesFocus == false, let anchor = triggerAnchor, let parent = anchor.window,
               event.window === parent, isInsideTrigger(event, anchor: anchor) { return }
            guard event.type == .leftMouseDown, !event.modifierFlags.contains(.control),
                  configuration?.isPairedTrigger == true,
                  let anchor = triggerAnchor, let parent = anchor.window, event.window === parent,
                  isInsideTrigger(event, anchor: anchor) else {
                dismiss()
                return
            }

            clearTriggerPress()
            triggerPress = TriggerPress(eventNumber: event.eventNumber, timestamp: event.timestamp)
        }

        private func isInsideTrigger(_ event: NSEvent, anchor: Anchor) -> Bool {
            let point = anchor.convert(event.locationInWindow, from: nil)
            // On newer AppKit, an unclipped view's visibleRect can extend outside its own bounds.
            return anchor.bounds.intersection(anchor.visibleRect).contains(point)
        }

        private func isRelease(_ event: NSEvent, of press: TriggerPress) -> Bool {
            guard let parent = triggerAnchor?.window else { return false }
            return event.type == .leftMouseUp && event.window === parent && event.timestamp >= press.timestamp
        }

        private func observeTrackedRelease(of id: UUID) {
            // Native controls may retrieve mouse-up while tracking without redispatching it through the local monitor.
            RunLoop.main.perform(inModes: [.default]) { [weak self] in
                MainActor.assumeIsolated {
                    self?.finishTrackedRelease(of: id)
                }
            }
        }

        private func finishTrackedRelease(of id: UUID) {
            let event = NSApplication.shared.currentEvent
            guard let press = triggerPress, press.id == id, let event, isRelease(event, of: press) else { return }
            finishTriggerPress(id)
        }

        private func observeTriggerDeactivation(of id: UUID) {
            guard triggerDeactivationObserver == nil else { return }
            // An inactive app may never receive the pending mouse-up.
            triggerDeactivationObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didResignActiveNotification, object: NSApplication.shared, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.triggerPress?.id == id else { return }
                    self.dismiss()
                }
            }
        }

        private func clearTriggerPress() {
            triggerPress = nil
            if let triggerDeactivationObserver {
                NotificationCenter.default.removeObserver(triggerDeactivationObserver)
                self.triggerDeactivationObserver = nil
            }
        }

        private func finishTriggerPress(_ id: UUID) {
            guard triggerPress?.id == id else { return }
            clearTriggerPress()
            // A canceled press or a vetoed binding write leaves the existing panel open.
            guard configuration?.isStillPresented() == true, let popover, !popover.isKeyWindow else { return }
            if NSApplication.shared.isActive, popover.parent?.isKeyWindow == true {
                popover.makeKey()
            } else {
                dismiss()
            }
        }

        private func dismiss() {
            clearTriggerPress()
            if let configuration, configuration.isStillPresented() { configuration.requestDismissal() }
        }

        func remove() {
            clearTriggerPress()
            triggerAnchor = nil
            if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
            mouseMonitor = nil
            if let popover {
                let parent = popover.parent
                let returnsKey = popover.isKeyWindow
                popover.delegate = nil
                parent?.removeChildWindow(popover)
                popover.orderOut(nil)
                if returnsKey { parent?.makeKey() }
            }
            popover = nil
            host = nil
        }
    }

    struct MeasuredPanel: View {
        let content: Panel
        let width: CGFloat?

        var body: some View { content.frame(width: width) }
    }

    final class PopoverPanel: NSPanel {
        var dismiss: (() -> Void)?
        var takesFocus = true
        override var canBecomeKey: Bool { takesFocus }
        override func cancelOperation(_ sender: Any?) { dismiss?() }
    }
}
#endif
