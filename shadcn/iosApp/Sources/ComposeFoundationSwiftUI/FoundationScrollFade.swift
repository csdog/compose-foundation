import SwiftUI

public struct ScrollFade: ViewModifier {
    private struct ScrollPosition {
        let axis: Axis
        let offset: CGFloat
        let maximumOffset: CGFloat
        let revealDistance: CGFloat
    }

    private let edges: Edge.Set
    private let distance: CGFloat?
    private let scrollPosition: ScrollPosition?

    public init(edges: Edge.Set = [.top, .bottom], distance: CGFloat = 16) {
        self.edges = edges
        self.distance = distance.isFinite ? max(0, distance) : 0
        self.scrollPosition = nil
    }

    /// Fades only where content remains hidden. Pass offsets measured from the logical start edge.
    public init(
        axis: Axis, offset: CGFloat, maximumOffset: CGFloat, edges: Edge.Set? = nil,
        distance: CGFloat? = nil, revealDistance: CGFloat = 96
    ) {
        let limit = maximumOffset.isFinite ? max(0, maximumOffset) : 0
        self.edges = edges ?? (axis == .vertical ? [.top, .bottom] : [.leading, .trailing])
        self.distance = distance.map { $0.isFinite ? max(0, $0) : 0 }
        self.scrollPosition = ScrollPosition(
            axis: axis, offset: offset.isFinite ? min(max(0, offset), limit) : 0,
            maximumOffset: limit, revealDistance: revealDistance.isFinite ? max(0, revealDistance) : 0
        )
    }

    public func body(content: Content) -> some View {
        content.mask(
            GeometryReader { geometry in
                gradient(length: geometry.size.height, start: .top, end: .bottom)
                    .mask(gradient(length: geometry.size.width, start: .leading, end: .trailing))
            }
        )
    }

    private func gradient(length: CGFloat, start: Edge, end: Edge) -> LinearGradient {
        let vertical = start == .top
        let stops: [Gradient.Stop]
        if let position = scrollPosition {
            stops = position.axis == (vertical ? .vertical : .horizontal)
                ? scrollStops(length: length, start: start, end: end, position: position)
                : [.init(color: .white, location: 0), .init(color: .white, location: 1)]
        } else {
            stops = staticStops(length: length, start: start, end: end)
        }

        return LinearGradient(
            gradient: Gradient(stops: stops),
            startPoint: vertical ? .top : .leading,
            endPoint: vertical ? .bottom : .trailing
        )
    }

    private func staticStops(length: CGFloat, start: Edge, end: Edge) -> [Gradient.Stop] {
        let fraction = length > 0 ? min((distance ?? 0) / length, 0.5) : 0
        let fadesStart = fraction > 0 && edges.contains(Edge.Set(start))
        let fadesEnd = fraction > 0 && edges.contains(Edge.Set(end))

        return [
            .init(color: fadesStart ? .clear : .white, location: 0),
            .init(color: .white, location: fadesStart ? fraction : 0),
            .init(color: .white, location: fadesEnd ? 1 - fraction : 1),
            .init(color: fadesEnd ? .clear : .white, location: 1)
        ]
    }

    private func scrollStops(
        length: CGFloat, start: Edge, end: Edge, position: ScrollPosition
    ) -> [Gradient.Stop] {
        guard length.isFinite, length > 0 else {
            return [.init(color: .white, location: 0), .init(color: .white, location: 1)]
        }
        let depth = distance ?? min(length * 0.12, 40)
        let leading = edges.contains(Edge.Set(start))
            ? depth * reveal(at: position.offset, over: position.revealDistance) : 0
        let trailing = edges.contains(Edge.Set(end))
            ? depth * reveal(at: position.maximumOffset - position.offset, over: position.revealDistance) : 0

        // Match CSS gradient stop ordering where both opaque stops would overlap.
        let lastOpaque = max(leading, length - trailing)
        var stops = [Gradient.Stop(color: leading > 0 ? .clear : .white, location: 0)]
        if leading > 0, leading < length {
            stops.append(.init(color: .white, location: leading / length))
        }
        if lastOpaque > leading, lastOpaque < length {
            stops.append(.init(color: .white, location: lastOpaque / length))
        }
        let endOpacity = leading > length ? length / leading : (lastOpaque >= length ? 1 : 0)
        stops.append(.init(color: .white.opacity(Double(endOpacity)), location: 1))
        return stops
    }

    private func reveal(at hiddenDistance: CGFloat, over revealDistance: CGFloat) -> CGFloat {
        guard hiddenDistance > 0 else { return 0 }
        guard hiddenDistance < revealDistance else { return 1 }
        let progress = hiddenDistance / revealDistance

        // Invert the x component of CSS ease-in-out (0.42, 0, 0.58, 1).
        var lower: CGFloat = 0
        var upper: CGFloat = 1
        for _ in 0..<18 {
            let t = (lower + upper) / 2
            let complement = 1 - t
            let x = 3 * complement * complement * t * 0.42 + 3 * complement * t * t * 0.58 + t * t * t
            if x < progress {
                lower = t
            } else {
                upper = t
            }
        }
        let t = (lower + upper) / 2
        return t * t * (3 - 2 * t)
    }
}
