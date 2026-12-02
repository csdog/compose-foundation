import SwiftUI

public extension Shadcn {
    struct Progress: View {
        @Environment(\.shadcnTheme) private var theme
        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private let fraction: Double
        private let label: String

        public init(value: Double, total: Double = 1, accessibilityLabel: String = "Progress") {
            self.fraction = value.isFinite && total.isFinite && total > 0
                ? min(max(value / total, 0), 1) : 0
            self.label = accessibilityLabel
        }

        public var body: some View {
            let palette = theme.palette(for: colorScheme)

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.secondary)
                    Capsule().fill(palette.primary)
                        .frame(width: geometry.size.width * fraction)
                }
            }
            .frame(height: 6)
            .animation(reduceMotion ? nil : .easeInOut(duration: theme.preset?.metrics.transition ?? 0.15), value: fraction)
            .accessibilityLabel(SwiftUI.Text(label))
            .accessibilityValue(SwiftUI.Text(NumberFormatter.localizedString(from: NSNumber(value: fraction), number: .percent)))
        }
    }
}
