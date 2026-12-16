import Foundation
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

private let novaCarouselDecay: (slow: Double, fast: Double) = {
    // Embla's default snap integrates attraction and friction in 60 Hz steps.
    // Match the two decay rates with a continuous native spring.
    let updatesPerSecond = 60.0
    let attraction = 25.0
    let friction = 0.68
    let sum = 1 + friction - friction / attraction
    let separation = (sum * sum - 4 * friction).squareRoot()
    let slowDecay = -updatesPerSecond * log((sum + separation) / 2)
    let fastDecay = -updatesPerSecond * log((sum - separation) / 2)
    return (slowDecay, fastDecay)
}()

enum CarouselDragBounds {
    static func position(from origin: CGFloat, offset: CGFloat, lastPage: CGFloat) -> CGFloat {
        let requested = origin + min(max(-1, offset), 1)
        // A held spring can already be outside an edge. Allow it to move back freely.
        let edge = min(max(requested, min(0, origin)), max(lastPage, origin))
        let resisted = edge + (requested - edge) * 0.26
        return min(max(-0.18, resisted), lastPage + 0.18)
    }

    static func destination(from origin: CGFloat, releaseOffset: CGFloat, threshold: CGFloat,
                            selectedPage: Int, lastPage: Int) -> Int {
        guard abs(releaseOffset) > threshold else { return selectedPage }
        // A re-grab starts at the visible position, which can be between pages.
        let next = releaseOffset > 0 ? floor(origin) + 1 : ceil(origin) - 1
        return clampedPage(next, lastPage: lastPage)
    }

    static func clampedPage(_ position: CGFloat, lastPage: Int) -> Int {
        let page = floor(position)
        guard page > 0 else { return 0 }
        // For a very large page count CGFloat(lastPage) may round above Int.max.
        if page >= CGFloat(lastPage) { return lastPage }
        return Int(page)
    }
}

public enum CarouselNavigationPlacement: Sendable {
    case below, sides
}

public struct Carousel<Page: View>: View {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @Binding private var selection: Int
    @GestureState private var tracking = false
    @State private var width: CGFloat = 0
    @State private var drag: PageDrag?
    @State private var novaDisplayedPage: CGFloat?
    @State private var novaSettleTask: Task<Void, Never>?
    @State private var novaHolding = false

    private let pageCount: Int
    private let navigation: CarouselNavigationPlacement
    private let page: (Int) -> Page

    private struct PageDrag {
        let index: Int
        let horizontal: Bool
        let displayedOrigin: CGFloat
        var translation: CGFloat = 0
        var lastMovement = ProcessInfo.processInfo.systemUptime
    }

    public init(pageCount: Int, selection: Binding<Int>, @ViewBuilder page: @escaping (Int) -> Page) {
        self.init(pageCount: pageCount, selection: selection, navigation: .below, page: page)
    }

    public init(
        pageCount: Int, selection: Binding<Int>, navigation: CarouselNavigationPlacement,
        @ViewBuilder page: @escaping (Int) -> Page
    ) {
        self.pageCount = max(0, pageCount)
        self._selection = selection
        self.navigation = navigation
        self.page = page
    }

    public var body: some View {
        if pageCount > 0 {
            let palette = theme.palette(for: colorScheme)
            let index = currentPage

            if navigation == .sides {
                let spacing: CGFloat = 12
                HStack(spacing: 0) {
                    arrow("chevron.backward", label: "Previous", change: -1, enabled: index > 0)
                    // Give the adjustable status its own element in the existing gap.
                    Color.clear
                        .frame(width: spacing, height: 44)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text("Page \(index + 1) of \(pageCount)"))
                        .accessibilityAdjustableAction(adjustPage)
                    viewport(at: index)
                    Color.clear.frame(width: spacing, height: 0).accessibilityHidden(true)
                    arrow("chevron.forward", label: "Next", change: 1, enabled: index + 1 < pageCount)
                }
            } else {
                VStack(spacing: 8) {
                    viewport(at: index)
                    HStack(spacing: 8) {
                        arrow("chevron.backward", label: "Previous", change: -1, enabled: index > 0)
                        Text("\(index + 1) / \(pageCount)")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(palette.mutedForeground)
                            .accessibilityLabel(Text("Page \(index + 1) of \(pageCount)"))
                            .accessibilityAdjustableAction(adjustPage)
                        arrow("chevron.forward", label: "Next", change: 1, enabled: index + 1 < pageCount)
                    }
                }
            }
        }
    }

    private var currentPage: Int { min(max(0, selection), pageCount - 1) }
    private var direction: CGFloat { layoutDirection == .leftToRight ? 1 : -1 }
    private var usesNovaMotion: Bool { theme.preset == .nova && !reduceMotion }
    private var settleAnimation: Animation? {
        guard !reduceMotion else { return nil }
        if usesNovaMotion { return nil }
        return .easeOut(duration: theme.preset?.metrics.transition ?? 0.24)
    }

    private func viewport(at index: Int) -> some View {
        let novaPage = usesNovaMotion ? novaDisplayedPage : nil
        let shown = CarouselDragBounds.clampedPage(novaPage ?? CGFloat(index), lastPage: pageCount - 1)
        let visible = Set(max(0, index - 1)...min(pageCount - 1, index + 1))
            .union(shown...min(pageCount - 1, shown + 1)).sorted()
        let translation = drag?.index == index ? drag?.translation ?? 0 : 0
        let slides = ZStack(alignment: .top) {
            ForEach(visible, id: \.self) { item in
                page(item)
                    .frame(maxWidth: .infinity)
                    .layoutPriority(item == index ? 1 : 0)
                    // SwiftUI mirrors the offset in RTL. Convert the physical drag to its logical axis.
                    .offset(x: novaPage.map { (CGFloat(item) - $0) * width }
                        ?? (CGFloat(item - index) * width + translation * direction))
                    .opacity(item == index || width > 0 ? 1 : 0)
                    .accessibilityHidden(item != index)
                    .allowsHitTesting(item == index)
                    .transition(.identity)
            }
        }
        .background(GeometryReader { geometry in
            Color.clear
                .onAppear { width = geometry.size.width }
                .foundationOnChange(of: geometry.size.width) { width = $0 }
        })
        .clipped()
        .contentShape(Rectangle())
        return dragSurface(slides, at: index)
            .background(novaPointerObserver)
            .foundationOnChange(of: tracking) { isTracking in
                if !isTracking, drag != nil { move(by: 0) }
            }
            .foundationOnChange(of: isEnabled) { enabled in
                if !enabled, drag != nil || novaHolding { move(by: 0) }
            }
            .onAppear { novaDisplayedPage = CGFloat(index) }
            .onDisappear {
                novaSettleTask?.cancel()
                novaSettleTask = nil
                novaHolding = false
            }
            .foundationOnChange(of: index) { destination in
                if usesNovaMotion, drag == nil, !novaHolding {
                    settleNova(to: destination)
                } else if !usesNovaMotion {
                    novaDisplayedPage = CGFloat(destination)
                }
            }
            .foundationOnChange(of: usesNovaMotion) { _ in
                novaSettleTask?.cancel()
                novaSettleTask = nil
                novaHolding = false
                novaDisplayedPage = CGFloat(currentPage)
            }
            .animation(settleAnimation, value: index)
    }

    @ViewBuilder private var novaPointerObserver: some View {
        #if os(macOS) || os(iOS)
        if usesNovaMotion && isEnabled {
            NovaCarouselPointerObserver(pressed: holdNovaPosition, released: releaseNovaPosition)
        }
        #else
        EmptyView()
        #endif
    }

    @ViewBuilder
    private func dragSurface<Slides: View>(_ slides: Slides, at index: Int) -> some View {
        let mask: GestureMask = isEnabled ? .all : .subviews
        #if os(iOS)
        if #available(iOS 18, *) {
            slides.gesture(FoundationCarouselPan(
                isEnabled: isEnabled,
                changed: { updateDrag(at: index, translation: $0) },
                ended: { finishDrag(at: index, projected: $0) },
                cancelled: {
                    if novaHolding {
                        // The pointer observer releases the hold when its own touch ends.
                        drag = nil
                    } else {
                        move(by: 0)
                    }
                }
            ))
        } else {
            slides.simultaneousGesture(pageDrag(at: index), including: mask)
        }
        #else
        slides.simultaneousGesture(pageDrag(at: index), including: mask)
        #endif
    }

    private func pageDrag(at index: Int) -> some Gesture {
        // Use viewport coordinates so moving a slide cannot change the drag's origin.
        DragGesture(minimumDistance: 12)
            .updating($tracking) { _, tracking, _ in tracking = true }
            .onChanged { value in
                updateDrag(at: index, translation: value.translation)
            }
            .onEnded { value in
                finishDrag(at: index, projected: value.predictedEndTranslation.width)
            }
    }

    private func updateDrag(at index: Int, translation: CGSize) {
        guard isEnabled, translation != .zero || drag != nil else { return }
        if drag == nil {
            let horizontal = abs(translation.width) > abs(translation.height)
            if horizontal && usesNovaMotion {
                novaSettleTask?.cancel()
                novaSettleTask = nil
            }
            drag = PageDrag(index: index, horizontal: horizontal, displayedOrigin: novaDisplayedPage ?? CGFloat(index))
        }
        guard let drag, drag.horizontal, drag.index == index, width > 0 else { return }
        let displacement = translation.width
        let bounded: CGFloat
        if usesNovaMotion {
            let page = CarouselDragBounds.position(
                from: drag.displayedOrigin, offset: -displacement * direction / width,
                lastPage: CGFloat(pageCount - 1)
            )
            novaDisplayedPage = page
            bounded = (drag.displayedOrigin - page) * direction * width
        } else {
            let delta = displacement * direction < 0 ? 1 : -1
            let hasNeighbor = (0..<pageCount).contains(index + delta)
            let limit = width * (hasNeighbor ? 1 : 0.18)
            let offset = hasNeighbor ? displacement : displacement * 0.26
            bounded = min(max(-limit, offset), limit)
        }
        if drag.translation != bounded {
            self.drag?.translation = bounded
            self.drag?.lastMovement = ProcessInfo.processInfo.systemUptime
        }
    }

    private func finishDrag(at index: Int, projected: CGFloat) {
        let horizontal = drag?.horizontal == true && drag?.index == index
        let release: CGFloat
        if usesNovaMotion, let drag, ProcessInfo.processInfo.systemUptime - drag.lastMovement > 0.17 {
            // Embla drops release velocity once the pointer has been at rest for 170 ms.
            release = drag.translation
        } else {
            release = projected
        }
        let logical = release * direction
        let threshold = max(30, width * 0.25)
        if usesNovaMotion, horizontal, let drag, width > 0 {
            moveNova(to: CarouselDragBounds.destination(
                from: drag.displayedOrigin, releaseOffset: -logical / width, threshold: threshold / width,
                selectedPage: currentPage, lastPage: pageCount - 1
            ))
        } else {
            let delta = horizontal && abs(logical) > threshold ? (logical < 0 ? 1 : -1) : 0
            move(by: delta)
        }
    }

    private func move(by delta: Int) {
        guard isEnabled || delta == 0 else { return }
        if usesNovaMotion {
            moveNova(to: min(max(0, currentPage + delta), pageCount - 1))
            return
        }
        withAnimation(settleAnimation) {
            drag = nil
            if delta != 0 { selection = min(max(0, currentPage + delta), pageCount - 1) }
        }
    }

    private func moveNova(to destination: Int) {
        drag = nil
        novaHolding = false
        if isEnabled && destination != currentPage { selection = destination }
        // A controlled binding can reject or normalize the proposed page.
        settleNova(to: currentPage)
    }

    private func holdNovaPosition() {
        guard isEnabled, novaSettleTask != nil, drag == nil else { return }
        novaHolding = true
        novaSettleTask?.cancel()
        novaSettleTask = nil
    }

    private func releaseNovaPosition() {
        guard novaHolding else { return }
        novaHolding = false
        if drag == nil { settleNova(to: currentPage) }
    }

    private func settleNova(to index: Int) {
        novaSettleTask?.cancel()
        let destination = CGFloat(index)
        let start = novaDisplayedPage ?? destination
        guard start != destination else {
            novaSettleTask = nil
            return
        }
        novaSettleTask = Task { @MainActor in
            let startedAt = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                let elapsed = ProcessInfo.processInfo.systemUptime - startedAt
                let slow = novaCarouselDecay.slow
                let fast = novaCarouselDecay.fast
                let remaining = (fast * exp(-slow * elapsed) - slow * exp(-fast * elapsed)) / (fast - slow)
                let position = destination + (start - destination) * CGFloat(remaining)
                if abs(position - destination) * max(1, width) < 0.25 {
                    novaDisplayedPage = destination
                    novaSettleTask = nil
                    return
                }
                novaDisplayedPage = position
                do { try await Task.sleep(nanoseconds: 16_666_667) } catch { return }
            }
        }
    }

    private func arrow(_ icon: String, label: String, change: Int, enabled: Bool) -> some View {
        let nova = theme.preset == .nova
        let palette = theme.palette(for: colorScheme)
        let fill = colorScheme == .dark ? palette.novaDarkOutlineFill : Color.clear
        return Button {
            move(by: change)
        } label: {
            if nova {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(palette.foreground)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(fill))
                    .overlay(Circle().strokeBorder(palette.input).allowsHitTesting(false))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            } else {
                Image(systemName: icon).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
        }
        .buttonStyle(PlainButtonStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : (nova ? 0.5 : 0.4))
        .accessibilityLabel(Text(label))
    }

    private func adjustPage(_ direction: AccessibilityAdjustmentDirection) {
        switch direction {
        case .increment: move(by: 1)
        case .decrement: move(by: -1)
        @unknown default: break
        }
    }
}

#if os(macOS)
private struct NovaCarouselPointerObserver: NSViewRepresentable {
    let pressed: () -> Void
    let released: () -> Void

    func makeNSView(context: Context) -> ObserverView { ObserverView() }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.pressed = pressed
        view.released = released
    }

    final class ObserverView: NSView {
        var pressed: (() -> Void)?
        var released: (() -> Void)?
        private var monitor: Any?
        private var observingPress = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            observingPress = false
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
                guard let self else { return event }
                if event.type == .leftMouseDown, event.window == window,
                   bounds.contains(convert(event.locationInWindow, from: nil)) {
                    observingPress = true
                    pressed?()
                } else if event.type == .leftMouseUp, observingPress {
                    observingPress = false
                    DispatchQueue.main.async { [weak self] in self?.released?() }
                }
                return event
            }
        }
    }
}
#endif

#if os(iOS)
private struct NovaCarouselPointerObserver: UIViewRepresentable {
    let pressed: () -> Void
    let released: () -> Void

    func makeUIView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: ObserverView, context: Context) {
        view.observer.pressed = pressed
        view.observer.released = released
    }

    final class ObserverView: UIView {
        fileprivate lazy var observer: TouchObserver = {
            let observer = TouchObserver(target: nil, action: nil)
            observer.viewport = self
            observer.cancelsTouchesInView = false
            observer.delaysTouchesBegan = false
            observer.delaysTouchesEnded = false
            return observer
        }()

        override func willMove(toWindow newWindow: UIWindow?) {
            window?.removeGestureRecognizer(observer)
            super.willMove(toWindow: newWindow)
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            window?.addGestureRecognizer(observer)
        }
    }

    fileprivate final class TouchObserver: UIGestureRecognizer {
        weak var viewport: UIView?
        var pressed: (() -> Void)?
        var released: (() -> Void)?
        private var activeTouch: UITouch?

        override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            // Other fingers in this window do not own the current hold.
            guard activeTouch == nil else { return }
            guard touches.count == 1, let touch = touches.first, let viewport,
                  viewport.bounds.contains(touch.location(in: viewport)) else {
                finish()
                return
            }
            activeTouch = touch
            pressed?()
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            if let activeTouch, touches.contains(activeTouch) { finish() }
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            if let activeTouch, touches.contains(activeTouch) { finish() }
        }

        override func reset() {
            releaseIfNeeded()
            super.reset()
        }

        private func finish() {
            releaseIfNeeded()
            // This observer never recognizes, so taps and both scroll axes remain with their owners.
            state = .failed
        }

        private func releaseIfNeeded() {
            guard activeTouch != nil else { return }
            activeTouch = nil
            DispatchQueue.main.async { [weak self] in self?.released?() }
        }
    }
}

@available(iOS 18, *)
private struct FoundationCarouselPan: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    let changed: (CGSize) -> Void
    let ended: (CGFloat) -> Void
    let cancelled: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        pan.isEnabled = isEnabled
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        pan.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let translation = pan.translation(in: pan.view)
        switch pan.state {
        case .began, .changed: changed(CGSize(width: translation.x, height: translation.y))
        case .ended: ended(translation.x + pan.velocity(in: pan.view).x * 0.16)
        case .cancelled, .failed: cancelled()
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }
    }
}
#endif
