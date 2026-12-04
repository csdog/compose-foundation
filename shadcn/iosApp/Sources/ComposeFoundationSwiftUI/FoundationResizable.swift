import SwiftUI
#if os(iOS)
import UIKit
#endif

private struct ResizableDividerRegion: Equatable, Sendable {
    let horizontal: Bool
    let bounds: CGRect
    let center: CGFloat
    let halfWidth: CGFloat

    func contains(_ point: CGPoint) -> Bool {
        let position = horizontal ? point.x : point.y
        return bounds.contains(point) && abs(position - center) <= halfWidth
    }
}

private struct ResizableDividerRegionsKey: PreferenceKey {
    static let defaultValue: [ResizableDividerRegion] = []

    static func reduce(value: inout [ResizableDividerRegion], nextValue: () -> [ResizableDividerRegion]) {
        value.append(contentsOf: nextValue())
    }
}

@MainActor
private final class ResizableDragOwnership: ObservableObject {
    private var drag: (start: CGPoint, beganAt: Date, ownsDrag: Bool?)?

    func begin(at start: CGPoint, time: Date, insideOwnedRegion: Bool) {
        drag = (start, time, insideOwnedRegion ? nil : false)
    }

    func resolve(horizontal: Bool, translation: CGSize) -> Bool {
        guard let drag else { return false }
        if let ownsDrag = drag.ownsDrag { return ownsDrag }
        let x = abs(translation.width)
        let y = abs(translation.height)
        guard x != y else { return false }
        let ownsDrag = horizontal ? x > y : y > x
        self.drag?.ownsDrag = ownsDrag
        return ownsDrag
    }

    func finish(at start: CGPoint, time: Date) -> Bool {
        guard let drag, drag.start == start, time >= drag.beganAt else { return false }
        self.drag = nil
        return drag.ownsDrag == true
    }

    func cancel() { drag = nil }
}

public struct ResizablePanelGroup<First: View, Second: View>: View {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.isEnabled) private var isEnabled
    @Binding private var fraction: CGFloat
    @GestureState private var displacement: CGFloat = 0
    @GestureState private var novaDisplacement: CGFloat? = nil
    #if os(iOS)
    @State private var nativePreviewFraction: CGFloat?
    #endif
    @StateObject private var novaDragOwnership = ResizableDragOwnership()
    @State private var descendantDividers: [ResizableDividerRegion] = []

    private let axis: Axis
    private let limits: ClosedRange<CGFloat>
    private let showsHandle: Bool
    private let first: First
    private let second: Second

    public init(
        _ axis: Axis = .horizontal,
        fraction: Binding<CGFloat>,
        limits: ClosedRange<CGFloat> = 0.15...0.85,
        @ViewBuilder first: () -> First,
        @ViewBuilder second: () -> Second
    ) {
        self.init(axis, fraction: fraction, limits: limits, showsHandle: true, first: first, second: second)
    }

    public init(
        _ axis: Axis = .horizontal,
        fraction: Binding<CGFloat>,
        limits: ClosedRange<CGFloat> = 0.15...0.85,
        showsHandle: Bool,
        @ViewBuilder first: () -> First,
        @ViewBuilder second: () -> Second
    ) {
        self.axis = axis
        self._fraction = fraction
        self.limits = limits.lowerBound.isFinite && limits.upperBound.isFinite
            ? min(max(limits.lowerBound, 0), 1)...min(max(limits.upperBound, 0), 1)
            : 0.15...0.85
        self.showsHandle = showsHandle
        self.first = first()
        self.second = second()
    }

    public var body: some View {
        GeometryReader { geometry in
            let horizontal = axis == .horizontal
            let full = horizontal ? geometry.size.width : geometry.size.height
            let nova = theme.preset == .nova
            let handle = min(nova ? 1 : 16, full)
            let available = max(full - handle, 0)
            let activeDisplacement = nova ? novaDisplacement ?? 0 : displacement
            let dragOffset = isEnabled ? delta(activeDisplacement, available: available) : 0
            let dragFraction = clamped(clamped(fraction) + dragOffset)
            #if os(iOS)
            let firstFraction = nova && isEnabled ? nativePreviewFraction ?? dragFraction : dragFraction
            #else
            let firstFraction = dragFraction
            #endif
            let firstSize = available * firstFraction
            let bounds = geometry.frame(in: .global)

            let hitSize = nova ? min(44, full) : handle
            let region = dividerRegion(bounds: bounds, length: full, hitSize: hitSize,
                                       position: available * clamped(fraction) + handle / 2)
            Group {
                if nova {
                    novaSplit(size: geometry.size, region: region, firstSize: firstSize,
                              available: available, divider: handle, hitSize: hitSize)
                } else if horizontal {
                    HStack(spacing: 0) {
                        first.frame(width: firstSize).clipped()
                        separator(available: available, directDrag: true).frame(width: handle)
                        second.frame(width: available - firstSize).clipped()
                    }
                } else {
                    VStack(spacing: 0) {
                        first.frame(height: firstSize).clipped()
                        separator(available: available, directDrag: true).frame(height: handle)
                        second.frame(height: available - firstSize).clipped()
                    }
                }
            }
            // Publish outside the group's observer so only ancestor groups see this divider.
            .background(Color.clear
                .allowsHitTesting(false)
                .preference(key: ResizableDividerRegionsKey.self, value: isEnabled && available > 0 ? [region] : []))
        }
    }

    private func dividerRegion(bounds: CGRect, length: CGFloat, hitSize: CGFloat, position: CGFloat) -> ResizableDividerRegion {
        let horizontal = axis == .horizontal
        let scale = length > 0 ? (horizontal ? bounds.width : bounds.height) / length : 0
        let center: CGFloat
        if horizontal {
            center = layoutDirection == .rightToLeft ? bounds.maxX - position * scale : bounds.minX + position * scale
        } else {
            center = bounds.minY + position * scale
        }
        return ResizableDividerRegion(horizontal: horizontal, bounds: bounds, center: center, halfWidth: hitSize * scale / 2)
    }

    private func novaSplit(
        size: CGSize, region: ResizableDividerRegion, firstSize: CGFloat, available: CGFloat, divider: CGFloat, hitSize: CGFloat
    ) -> some View {
        let horizontal = axis == .horizontal
        let position = firstSize + divider / 2
        let panels = ZStack {
            if horizontal {
                HStack(spacing: 0) {
                    first.frame(width: firstSize, height: size.height).clipped()
                    Color.clear.frame(width: divider).accessibilityHidden(true)
                    second.frame(width: available - firstSize, height: size.height).clipped()
                }
                separator(available: available, directDrag: false)
                    .frame(width: hitSize, height: size.height)
                    .position(x: position, y: size.height / 2)
                    .allowsHitTesting(false)
            } else {
                VStack(spacing: 0) {
                    first.frame(width: size.width, height: firstSize).clipped()
                    Color.clear.frame(height: divider).accessibilityHidden(true)
                    second.frame(width: size.width, height: available - firstSize).clipped()
                }
                separator(available: available, directDrag: false)
                    .frame(width: size.width, height: hitSize)
                    .position(x: size.width / 2, y: position)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        return novaResizeSurface(panels, available: available, region: region)
            .onChange(of: isEnabled) { enabled in
                if !enabled { cancelNovaResize() }
            }
            .onChange(of: horizontal) { _ in cancelNovaResize() }
            .onDisappear { cancelNovaResize() }
            .onPreferenceChange(ResizableDividerRegionsKey.self) { regions in
                Task { @MainActor in descendantDividers = regions }
            }
    }

    @ViewBuilder
    private func novaResizeSurface<Content: View>(
        _ content: Content, available: CGFloat, region: ResizableDividerRegion
    ) -> some View {
        #if os(iOS)
        if #available(iOS 18, *) {
            content.gesture(ResizableNativePan(
                horizontal: region.horizontal,
                enabled: isEnabled && available > 0,
                claim: { start in
                    guard ownsResizeStart(start, region: region, available: available) else { return nil }
                    return .init(initialFraction: clamped(fraction), pointsToFraction: delta(1, available: available),
                                 limits: limits)
                },
                preview: { nativePreviewFraction = $0 },
                commit: { proposed in
                    nativePreviewFraction = nil
                    let next = clamped(proposed)
                    if isEnabled, available > 0, next != fraction { fraction = next }
                }
            ))
            .onChange(of: available > 0) { hasRoom in
                if !hasRoom { nativePreviewFraction = nil }
            }
        } else {
            legacyNovaResizeSurface(content, available: available, region: region)
        }
        #else
        legacyNovaResizeSurface(content, available: available, region: region)
        #endif
    }

    private func legacyNovaResizeSurface<Content: View>(
        _ content: Content, available: CGFloat, region: ResizableDividerRegion
    ) -> some View {
        // On earlier platforms, observe alongside the hit-tested content to preserve taps and orthogonal drags.
        content.simultaneousGesture(novaResizeGesture(available: available, region: region),
                                    including: isEnabled && available > 0 ? .all : .none)
    }

    private func cancelNovaResize() {
        novaDragOwnership.cancel()
        #if os(iOS)
        nativePreviewFraction = nil
        #endif
    }

    private func ownsResizeStart(_ start: CGPoint, region: ResizableDividerRegion, available: CGFloat) -> Bool {
        isEnabled && available > 0 && region.contains(start) && !descendantDividers.contains {
            $0.horizontal == region.horizontal && $0.contains(start)
        }
    }

    private func separator(available: CGFloat, directDrag: Bool) -> some View {
        let palette = theme.palette(for: colorScheme)
        let horizontal = axis == .horizontal
        let surface = ZStack {
            Rectangle().fill(palette.border)
                .frame(width: horizontal ? 1 : nil, height: horizontal ? nil : 1)
            if showsHandle {
                if theme.preset == .nova {
                    Capsule().fill(palette.border)
                        .frame(width: horizontal ? 4 : 24, height: horizontal ? 24 : 4)
                } else {
                    Image(systemName: "ellipsis")
                        .font(.caption2)
                        .foregroundColor(palette.mutedForeground)
                        .rotationEffect(.degrees(horizontal ? 90 : 0))
                        .padding(2)
                        .background(palette.card)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(
            resizeGesture(available: available),
            including: directDrag && isEnabled && available > 0 ? .all : .none
        )
        .accessibilityLabel(Text("Resize panels"))
        .accessibilityValue(Text(NumberFormatter.localizedString(from: NSNumber(value: Double(clamped(fraction))), number: .percent)))
        .accessibilityAdjustableAction { direction in
            guard isEnabled, available > 0 else { return }
            switch direction {
            case .increment: adjust(by: 0.05)
            case .decrement: adjust(by: -0.05)
            @unknown default: break
            }
        }
        return keyboardResize(surface, available: available)
    }

    private func novaResizeGesture(available: CGFloat, region: ResizableDividerRegion) -> some Gesture {
        let horizontal = region.horizontal
        return DragGesture(coordinateSpace: .global)
            .updating($novaDisplacement) { event, preview, _ in
                if preview == nil {
                    let start = event.startLocation
                    novaDragOwnership.begin(at: start, time: event.time,
                                             insideOwnedRegion: ownsResizeStart(start, region: region, available: available))
                }
                let ownsDrag = novaDragOwnership.resolve(horizontal: horizontal, translation: event.translation)
                preview = ownsDrag ? (horizontal ? event.translation.width : event.translation.height) : 0
            }
            .onEnded { event in
                // GestureState can reset before this callback. Only this matching end consumes the retained decision.
                let ownsDrag = novaDragOwnership.finish(at: event.startLocation, time: event.time)
                guard isEnabled, available > 0, ownsDrag else { return }
                let translation = horizontal ? event.translation.width : event.translation.height
                adjust(by: delta(translation, available: available))
            }
    }

    private func resizeGesture(available: CGFloat) -> some Gesture {
        let horizontal = axis == .horizontal
        return DragGesture(coordinateSpace: .global)
            .updating($displacement) { event, value, _ in
                value = horizontal ? event.translation.width : event.translation.height
            }
            .onEnded { event in
                guard isEnabled, available > 0 else { return }
                let translation = horizontal ? event.translation.width : event.translation.height
                fraction = clamped(clamped(fraction) + delta(translation, available: available))
            }
    }

    @ViewBuilder
    private func keyboardResize<Content: View>(_ content: Content, available: CGFloat) -> some View {
        if #available(iOS 17, macOS 14, *) {
            content
                .focusable(isEnabled && available > 0)
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end],
                            phases: [.down, .repeat]) { press in
                    guard isEnabled, available > 0,
                          press.modifiers.intersection([.control, .command, .option, .shift]).isEmpty else {
                        return .ignored
                    }
                    let forward: CGFloat = layoutDirection == .rightToLeft ? -0.1 : 0.1
                    switch press.key {
                    case .leftArrow where axis == .horizontal: adjust(by: -forward)
                    case .rightArrow where axis == .horizontal: adjust(by: forward)
                    case .upArrow where axis == .vertical: adjust(by: -0.1)
                    case .downArrow where axis == .vertical: adjust(by: 0.1)
                    case .home: fraction = limits.lowerBound
                    case .end: fraction = limits.upperBound
                    default: return .ignored
                    }
                    return .handled
                }
        } else {
            content
        }
    }

    private func adjust(by delta: CGFloat) {
        fraction = clamped(clamped(fraction) + delta)
    }

    private func delta(_ displacement: CGFloat, available: CGFloat) -> CGFloat {
        guard available > 0 else { return 0 }
        let sign: CGFloat = axis == .horizontal && layoutDirection == .rightToLeft ? -1 : 1
        return sign * displacement / available
    }

    private func clamped(_ value: CGFloat) -> CGFloat {
        min(max(value.isFinite ? value : 0.5, limits.lowerBound), limits.upperBound)
    }
}

#if os(iOS)
@available(iOS 18, *)
private struct ResizableNativePan: UIGestureRecognizerRepresentable {
    struct Metrics {
        let initialFraction: CGFloat
        let pointsToFraction: CGFloat
        let limits: ClosedRange<CGFloat>

        func fraction(after translation: CGFloat) -> CGFloat {
            min(max(initialFraction + translation * pointsToFraction, limits.lowerBound), limits.upperBound)
        }
    }

    let horizontal: Bool
    let enabled: Bool
    let claim: (CGPoint) -> Metrics?
    let preview: (CGFloat?) -> Void
    let commit: (CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(converter: converter, configuration: self)
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = true
        pan.delaysTouchesEnded = true
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        let coordinator = context.coordinator
        if !enabled || coordinator.configuration.horizontal != horizontal { coordinator.contact = nil }
        coordinator.configuration = self
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let coordinator = context.coordinator
        switch pan.state {
        case .began, .changed:
            if let contact = coordinator.contact {
                coordinator.configuration.preview(contact.fraction(at: coordinator.point(in: pan)))
            }
        case .ended:
            let contact = coordinator.contact
            coordinator.contact = nil
            if coordinator.configuration.enabled, let contact {
                coordinator.configuration.commit(contact.fraction(at: coordinator.point(in: pan)))
            } else {
                coordinator.configuration.preview(nil)
            }
        case .cancelled, .failed:
            coordinator.contact = nil
            coordinator.configuration.preview(nil)
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        struct Contact {
            let start: CGPoint
            let horizontal: Bool
            let metrics: Metrics

            func translation(to point: CGPoint) -> (along: CGFloat, across: CGFloat) {
                let x = point.x - start.x
                let y = point.y - start.y
                return horizontal ? (x, y) : (y, x)
            }

            func fraction(at point: CGPoint) -> CGFloat {
                metrics.fraction(after: translation(to: point).along)
            }
        }

        private let converter: CoordinateSpaceConverter
        private weak var firstTouch: UITouch?
        var configuration: ResizableNativePan
        var contact: Contact?

        init(converter: CoordinateSpaceConverter, configuration: ResizableNativePan) {
            self.converter = converter
            self.configuration = configuration
        }

        func point(in gestureRecognizer: UIGestureRecognizer) -> CGPoint {
            firstTouch?.location(in: nil) ?? gestureRecognizer.location(in: nil)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            // Freeze the claim at touch-down, before nested layout or the caller's fraction can move.
            if let firstTouch, firstTouch.phase != .ended, firstTouch.phase != .cancelled { return false }
            let start = touch.location(in: nil)
            let startInLayout = converter.convert(globalPoint: start, to: .global)
            guard configuration.enabled, let metrics = configuration.claim(startInLayout) else { return false }
            firstTouch = touch
            contact = Contact(start: start, horizontal: configuration.horizontal, metrics: metrics)
            return true
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let contact else { return false }
            let movement = contact.translation(to: point(in: gestureRecognizer))
            // Only the admitted axis can cancel a descendant touch; taps and perpendicular gestures keep it.
            return abs(movement.along) > abs(movement.across)
        }
    }
}
#endif
