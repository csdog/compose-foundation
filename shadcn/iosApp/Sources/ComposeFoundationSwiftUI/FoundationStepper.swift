import SwiftUI

public enum StepperOrientation: Sendable {
    case horizontal
    case vertical
}

public extension Shadcn {
    struct Stepper<Value: Hashable>: View {
        @Environment(\.shadcnTheme) private var theme
        @Environment(\.colorScheme) private var colorScheme

        private let steps: [Choice<Value>]
        private let current: Value
        private let orientation: StepperOrientation?
        private let onSelect: ((Value) -> Void)?

        public init(_ steps: [Choice<Value>], current: Value, onSelect: ((Value) -> Void)? = nil) {
            self.steps = steps
            self.current = current
            self.orientation = nil
            self.onSelect = onSelect
        }

        /// Displays connected steps in the supplied direction.
        public init(
            _ steps: [Choice<Value>], current: Value, orientation: StepperOrientation, onSelect: ((Value) -> Void)? = nil
        ) {
            self.steps = steps
            self.current = current
            self.orientation = orientation
            self.onSelect = onSelect
        }

        public var body: some View {
            let palette = theme.palette(for: colorScheme)
            let position = steps.firstIndex { $0.value == current }

            Group {
                if orientation == .horizontal {
                    horizontalSteps(position: position, palette: palette)
                } else {
                    VStack(alignment: .leading, spacing: orientation == nil ? 5 : 0) {
                        stepItems(position: position, palette: palette)
                    }
                }
            }
            .accessibilityElement(children: .contain)
        }

        @ViewBuilder
        private func horizontalSteps(position: Int?, palette: Palette) -> some View {
            let row = HStack(alignment: .top, spacing: 0) {
                stepItems(position: position, palette: palette)
            }
            let scrollable = ScrollView(.horizontal) { row }
            if #available(iOS 16, macOS 13, *) {
                ViewThatFits(in: .horizontal) {
                    row
                    scrollable
                }
            } else {
                scrollable
            }
        }

        private enum State {
            case completed, current, upcoming

            var accessibilityValue: LocalizedStringKey {
                switch self {
                case .completed: "Completed"
                case .current: "Current"
                case .upcoming: "Upcoming"
                }
            }
        }

        private func stepItems(position: Int?, palette: Palette) -> some View {
            ForEach(steps.indices, id: \.self) { index in
                let choice = steps[index]
                let state: State = choice.value == current
                    ? .current
                    : (position.map { index < $0 } == true ? .completed : .upcoming)
                let stateLabel = SwiftUI.Text(state.accessibilityValue)
                let value = choice.isEnabled || onSelect != nil
                    ? stateLabel
                    : stateLabel + SwiftUI.Text(", Unavailable")
                let label = stepLabel(choice, number: index + 1, state: state, palette: palette)

                Group {
                    if let onSelect {
                        SwiftUI.Button { onSelect(choice.value) } label: { label.contentShape(Rectangle()) }
                            .buttonStyle(PlainButtonStyle())
                            .disabled(!choice.isEnabled)
                    } else {
                        label
                            .opacity(orientation != nil && !choice.isEnabled ? 0.5 : 1)
                            .accessibilityElement(children: .ignore)
                    }
                }
                .accessibilityLabel(SwiftUI.Text(choice.title))
                .accessibilityValue(value)
                .accessibilityAddTraits(state == .current ? .isSelected : [])
                .background(
                    connectorRail(index: index, position: position, palette: palette),
                    alignment: orientation == .vertical ? .leading : .top
                )
            }
        }

        @ViewBuilder
        private func stepLabel(
            _ choice: Choice<Value>, number: Int, state: State, palette: Palette
        ) -> some View {
            if let orientation {
                let indicator = connectedIndicator(number: number, state: state, palette: palette)
                let title = SwiftUI.Text(choice.title)
                    .font(.subheadline.weight(state == .current ? .semibold : .regular))
                    .foregroundColor(state == .upcoming ? palette.mutedForeground : palette.foreground)
                    .fixedSize(horizontal: false, vertical: true)

                switch orientation {
                case .horizontal:
                    VStack(spacing: 4) {
                        indicator
                        title.multilineTextAlignment(.center)
                    }
                    .frame(minWidth: onSelect == nil ? indicatorFootprint : 44, maxWidth: .infinity,
                           minHeight: 44, alignment: .top)
                case .vertical:
                    HStack(spacing: 8) {
                        indicator
                        title
                    }
                    .frame(minHeight: indicatorFootprint + 16)
                }
            } else {
                legacyStep(choice, number: number, state: state, palette: palette)
            }
        }

        private let ringWidth: CGFloat = 3
        private let indicatorSize: CGFloat = 32
        private var indicatorFootprint: CGFloat { indicatorSize + ringWidth * 2 }

        @ViewBuilder
        private func connectorRail(index: Int, position: Int?, palette: Palette) -> some View {
            if let orientation {
                let before = index == 0 ? Color.clear : connectorColor(after: index - 1, position: position, palette: palette)
                let after = index == steps.count - 1
                    ? Color.clear
                    : connectorColor(after: index, position: position, palette: palette)

                Group {
                    if orientation == .horizontal {
                        HStack(spacing: 0) {
                            Rectangle().fill(before).frame(height: 2)
                            Color.clear.frame(width: indicatorFootprint)
                            Rectangle().fill(after).frame(height: 2)
                        }
                        .frame(height: indicatorFootprint)
                    } else {
                        VStack(spacing: 0) {
                            Rectangle().fill(before).frame(width: 2)
                            Color.clear.frame(height: indicatorFootprint)
                            Rectangle().fill(after).frame(width: 2)
                        }
                        .frame(width: indicatorFootprint)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }

        private func connectorColor(after index: Int, position: Int?, palette: Palette) -> Color {
            position.map { index < $0 } == true ? palette.primary : palette.border
        }

        private func connectedIndicator(number: Int, state: State, palette: Palette) -> some View {
            let reached = state != .upcoming
            return SwiftUI.Text(String(number))
                .font(.caption.weight(.semibold))
                .foregroundColor(reached ? palette.primaryForeground : palette.mutedForeground)
                .frame(width: indicatorSize, height: indicatorSize)
                .background(Circle().fill(reached ? palette.primary : palette.secondary))
                .frame(width: indicatorFootprint, height: indicatorFootprint)
                .overlay(Circle().strokeBorder(
                    state == .current ? palette.ring.opacity(0.5) : Color.clear, lineWidth: ringWidth
                ))
                .accessibilityHidden(true)
        }

        private func legacyStep(_ choice: Choice<Value>, number: Int, state: State, palette: Palette) -> some View {
            let selected = choice.value == current

            return HStack(spacing: 8) {
                Group {
                    if state == .completed { Image(systemName: "checkmark") } else { SwiftUI.Text(String(number)) }
                }
                .font(.caption.weight(.semibold))
                .frame(width: 24, height: 24)
                .foregroundColor(selected ? palette.primaryForeground : palette.foreground)
                .background(Circle().fill(selected ? palette.primary : palette.secondary))
                .accessibilityHidden(true)
                SwiftUI.Text(choice.title).font(.subheadline.weight(selected ? .semibold : .regular))
            }
            .foregroundColor(palette.foreground)
            .frame(minHeight: onSelect == nil ? 26 : 44)
        }
    }
}
