import SwiftUI
#if os(iOS)
import UIKit
#endif

public extension Shadcn {
    struct Slider: View {
        @Environment(\.shadcnTheme) private var theme
        @Environment(\.colorScheme) private var colorScheme
        @Binding private var value: Double

        private let title: String
        private let bounds: ClosedRange<Double>
        private let step: Double

        public init(_ title: String, value: Binding<Double>, in bounds: ClosedRange<Double>, step: Double = 1) {
            self.title = title
            self._value = value
            self.bounds = bounds
            self.step = step.isFinite && step > 0 ? step : 1
        }

        @ViewBuilder
        public var body: some View {
            let palette = theme.palette(for: colorScheme)
            let scale = SliderScale(bounds: bounds, step: step)
            if theme.preset == .nova, scale.span.isFinite, scale.span > 0,
               #available(iOS 17, macOS 14, *) {
                NovaSlider(title: title, value: $value, scale: scale, palette: palette)
            } else {
                SwiftUI.Slider(value: $value, in: bounds, step: step) { SwiftUI.Text(title) }
                    .accentColor(palette.primary)
            }
        }
    }
}

private struct SliderScale {
    let bounds: ClosedRange<Double>
    let step: Double

    var span: Double { bounds.upperBound - bounds.lowerBound }

    func clamped(_ value: Double) -> Double {
        value.isNaN ? bounds.lowerBound : min(max(value, bounds.lowerBound), bounds.upperBound)
    }

    func fraction(at value: Double) -> Double {
        (clamped(value) - bounds.lowerBound) / span
    }

    func value(at fraction: Double) -> Double {
        if fraction <= 0 { return bounds.lowerBound }
        if fraction >= 1 { return bounds.upperBound }
        let offset = fraction * span
        let steps = offset / step
        return clamped(bounds.lowerBound + (steps.isFinite ? steps.rounded() * step : offset))
    }

    func keyboardValue(from value: Double, increasing: Bool) -> Double {
        let offset = clamped(value) - bounds.lowerBound
        let steps = offset / step
        let direction = increasing ? 1.0 : -1.0
        guard steps.isFinite else {
            return clamped(bounds.lowerBound + (offset + direction * step))
        }
        let nearestStep = steps.rounded()
        // Account for rounding noise at a grid point without skipping a genuinely off-grid value.
        let tolerance = min(Double.ulpOfOne.squareRoot(), steps.ulp * 4)
        let isOnGrid = abs(steps - nearestStep) <= tolerance
        let nextStep = isOnGrid ? nearestStep + direction : steps.rounded(increasing ? .up : .down)
        return clamped(bounds.lowerBound + nextStep * step)
    }
}

@available(iOS 17, macOS 14, *)
private struct NovaSlider: View {
    @Environment(\.layoutDirection) private var direction
    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var focused: Bool
    #if os(iOS)
    @GestureState private var dragIsHorizontal: Bool? = nil
    @State private var panActive = false
    #else
    @GestureState private var dragging = false
    #endif

    let title: String
    @Binding var value: Double
    let scale: SliderScale
    let palette: Palette

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let inset = min(6, width / 2)
            let travel = width - 2 * inset
            let rightToLeft = direction == .rightToLeft
            let filledWidth = inset + CGFloat(scale.fraction(at: value)) * travel
            let thumbX = rightToLeft ? width - filledWidth : filledWidth

            let track = ZStack {
                Capsule().fill(palette.muted)
                    .overlay(alignment: rightToLeft ? .trailing : .leading) {
                        Rectangle().fill(palette.primary).frame(width: filledWidth)
                    }
                    .clipShape(Capsule())
                    .frame(height: 4)

                Circle().fill(.white)
                    .overlay(Circle().strokeBorder(palette.ring))
                    .frame(width: 12, height: 12)
                    .background {
                        if isEnabled && (focused || isDragging) {
                            Circle().strokeBorder(palette.ring.opacity(0.5), lineWidth: 3)
                                .frame(width: 18, height: 18)
                        }
                    }
                    .position(x: thumbX, y: geometry.size.height / 2)
            }
            .environment(\.layoutDirection, .leftToRight)
            .compositingGroup()
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Rectangle())

            pointerInput(track) { location in
                guard isEnabled, travel > 0 else { return }
                if !focused { focused = true }
                let x = rightToLeft ? width - location : location
                value = scale.value(at: Double((x - inset) / travel))
            }
        }
        .frame(height: 44)
        .focusable(isEnabled)
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end], phases: [.down, .repeat]) {
            guard isEnabled else { return .ignored }
            switch $0.key {
            case .home: value = scale.bounds.lowerBound
            case .end: value = scale.bounds.upperBound
            case .leftArrow: adjust(increasing: direction == .rightToLeft)
            case .rightArrow: adjust(increasing: direction != .rightToLeft)
            case .upArrow: adjust(increasing: true)
            case .downArrow: adjust(increasing: false)
            default: return .ignored
            }
            return .handled
        }
        .accessibilityRepresentation {
            let accessibleValue = Binding(
                get: { scale.clamped(value) },
                set: { newValue in
                    guard isEnabled else { return }
                    value = newValue
                }
            )
            Slider(value: accessibleValue, in: scale.bounds, step: scale.step) { Text(title) }
                .disabled(!isEnabled)
        }
    }

    private func adjust(increasing: Bool) {
        value = scale.keyboardValue(from: value, increasing: increasing)
    }

    private var isDragging: Bool {
        #if os(iOS)
        panActive || dragIsHorizontal == true
        #else
        dragging
        #endif
    }

    @ViewBuilder
    private func pointerInput<Content: View>(_ content: Content, update: @escaping (CGFloat) -> Void) -> some View {
        let mask: GestureMask = isEnabled ? .all : .none
        #if os(iOS)
        let tap = SpatialTapGesture().onEnded { update($0.location.x) }
        if #available(iOS 18, *) {
            content
                .gesture(NovaSliderPan(
                    isEnabled: isEnabled,
                    changed: { location in
                        panActive = true
                        update(location)
                    },
                    finished: { panActive = false }
                ))
                .simultaneousGesture(tap, including: mask)
        } else {
            // SwiftUI's older gesture can observe the pan alongside a parent ScrollView.
            // Lock to the first direction once movement exceeds the tap tolerance.
            let drag = DragGesture(minimumDistance: 10)
                .updating($dragIsHorizontal) { event, horizontal, _ in
                    if horizontal == nil { horizontal = abs(event.translation.width) > abs(event.translation.height) }
                }
                .onChanged { event in
                    let horizontal = dragIsHorizontal ?? (abs(event.translation.width) > abs(event.translation.height))
                    if horizontal { update(event.location.x) }
                }
            content.simultaneousGesture(drag, including: mask).simultaneousGesture(tap, including: mask)
        }
        #else
        content.gesture(
            DragGesture(minimumDistance: 0)
                .updating($dragging) { _, state, _ in state = true }
                .onChanged { update($0.location.x) },
            including: mask
        )
        #endif
    }
}

#if os(iOS)
@available(iOS 18, *)
private struct NovaSliderPan: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    let changed: (CGFloat) -> Void
    let finished: () -> Void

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
        switch pan.state {
        case .began, .changed: changed(context.converter.localLocation.x)
        case .ended:
            changed(context.converter.localLocation.x)
            finished()
        case .cancelled, .failed: finished()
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
