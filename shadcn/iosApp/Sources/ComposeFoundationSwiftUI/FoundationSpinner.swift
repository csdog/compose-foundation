import SwiftUI

public struct Spinner: View {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let label: String
    private let animates: Bool

    public init(accessibilityLabel: String = "Loading") {
        self.init(accessibilityLabel: accessibilityLabel, animates: true)
    }

    public init(accessibilityLabel: String = "Loading", animates: Bool) {
        self.label = accessibilityLabel
        self.animates = animates
    }

    public var body: some View {
        let palette = theme.palette(for: colorScheme)
        let rotates = animates && !reduceMotion
        if theme.preset == .nova {
            if #available(iOS 15, macOS 12, *) {
                Group {
                    if rotates {
                        TimelineView(.animation) { context in
                            // The Nova ring completes one turn per second.
                            let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
                            Ring(color: palette.foreground).rotationEffect(.degrees(phase * 360))
                        }
                    } else {
                        Ring(color: palette.foreground)
                    }
                }
                .accessibilityRepresentation {
                    ProgressView().accessibilityLabel(Text(label))
                }
            } else {
                ProgressView()
                    .progressViewStyle(LegacyRingStyle(color: palette.foreground, rotates: rotates))
                    .accessibilityLabel(Text(label))
            }
        } else if rotates {
            ProgressView()
                .progressViewStyle(CircularProgressViewStyle(tint: palette.primary))
                .accessibilityLabel(Text(label))
        } else {
            ProgressView()
                .progressViewStyle(StaticActivityStyle(color: palette.primary))
                .accessibilityLabel(Text(label))
        }
    }

    private struct StaticActivityStyle: ProgressViewStyle {
        let color: Color

        func makeBody(configuration: Configuration) -> some View {
            // Keep native layout, including the caller's controlSize, while drawing a still glyph.
            ProgressView()
                .progressViewStyle(CircularProgressViewStyle(tint: color))
                .hidden()
                .accessibilityHidden(true)
                .overlay(
                    GeometryReader { geometry in
                        let scale = min(geometry.size.width, geometry.size.height) / 16
                        let spokes = 8
                        ZStack {
                            ForEach(0..<spokes, id: \.self) { index in
                                Capsule()
                                    .fill(color.opacity(Double(index + 1) / Double(spokes)))
                                    .frame(width: 2 * scale, height: 4 * scale)
                                    .offset(y: -5.5 * scale)
                                    .rotationEffect(.degrees(Double(index) * 360 / Double(spokes)))
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                )
        }
    }

    private struct Ring: View {
        let color: Color

        var body: some View {
            Circle()
                .inset(by: 1.33)
                .trim(from: 0, to: 0.75)
                .stroke(color, style: StrokeStyle(lineWidth: 1.33, lineCap: .round))
                .frame(width: 16, height: 16)
        }
    }

    private struct LegacyRingStyle: ProgressViewStyle {
        let color: Color
        let rotates: Bool

        func makeBody(configuration: Configuration) -> some View {
            LegacyRing(color: color, rotates: rotates)
        }
    }

    private struct LegacyRing: View {
        let color: Color
        let rotates: Bool
        @State private var rotating = false

        var body: some View {
            Ring(color: color)
                .rotationEffect(.degrees(rotating ? 360 : 0))
                .onAppear(perform: updateAnimation)
                .onChange(of: rotates) { _ in updateAnimation() }
                .onDisappear(perform: stopAnimation)
        }

        private func updateAnimation() {
            if rotates {
                withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) { rotating = true }
            } else {
                stopAnimation()
            }
        }

        private func stopAnimation() {
            withAnimation(nil) { rotating = false }
        }
    }
}
