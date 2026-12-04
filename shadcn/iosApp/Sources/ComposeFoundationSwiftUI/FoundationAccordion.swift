import SwiftUI

public struct Accordion<Value: Hashable, Panel: View>: View {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .subheadline) private var fontSize = 14.0
    @Binding private var expanded: Set<Value>

    private let choices: [Choice<Value>]
    private let allowsMultiple: Bool
    private let panel: (Value) -> Panel

    public init(
        _ choices: [Choice<Value>],
        expanded: Binding<Set<Value>>,
        allowsMultiple: Bool = false,
        @ViewBuilder panel: @escaping (Value) -> Panel
    ) {
        self.choices = choices
        self._expanded = expanded
        self.allowsMultiple = allowsMultiple
        self.panel = panel
    }

    public var body: some View {
        let palette = theme.palette(for: colorScheme)

        VStack(alignment: .leading, spacing: 0) {
            ForEach(choices) { choice in
                if theme.preset == .nova {
                    novaItem(choice, palette: palette)
                } else {
                    DisclosureGroup(isExpanded: expansion(for: choice.value)) {
                        panel(choice.value).padding(.vertical, 8)
                    } label: {
                        Text(choice.title).font(.subheadline.weight(.medium))
                    }
                    .padding(.vertical, 9)
                    .disabled(!choice.isEnabled)
                }

                if choice.id != choices.last?.id {
                    Rectangle().fill(palette.border).frame(height: 1).accessibilityHidden(true)
                }
            }
        }
        .foregroundColor(palette.foreground)
        .accentColor(palette.primary)
    }

    private func novaItem(_ choice: Choice<Value>, palette: Palette) -> some View {
        let expansion = expansion(for: choice.value)
        let isOpen = expansion.wrappedValue

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                if #available(iOS 16, macOS 13, *) {
                    expansion.wrappedValue.toggle()
                } else {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                        expansion.wrappedValue.toggle()
                    }
                }
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Text(choice.title)
                        .font(.system(size: fontSize, weight: .medium))
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(palette.mutedForeground)
                        .frame(width: 16, height: 16)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 1)
                .padding(.vertical, 10)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(!choice.isEnabled)
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(isOpen ? Text("Expanded") : Text("Collapsed"))

            if #available(iOS 16, macOS 13, *) {
                ZStack(alignment: .topLeading) {
                    if isOpen {
                        novaPanelContent(choice.value)
                            .transition(reduceMotion ? .identity : .modifier(
                                active: NovaAccordionReveal(progress: 0), identity: NovaAccordionReveal(progress: 1)
                            ))
                    }
                }
                .disabled(!isOpen)
                .allowsHitTesting(isOpen)
                .accessibilityHidden(!isOpen)
                .animation(reduceMotion ? nil : .timingCurve(0, 0, 0.58, 1, duration: 0.2), value: isOpen)
            } else if isOpen {
                novaPanelContent(choice.value)
                    .transition(reduceMotion ? .identity : .opacity)
            }
        }
    }

    private func novaPanelContent(_ value: Value) -> some View {
        panel(value)
            .padding(.horizontal, 1)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func expansion(for value: Value) -> Binding<Bool> {
        Binding(
            get: { expanded.contains(value) },
            set: { isExpanded in
                var next = expanded
                if isExpanded {
                    next = allowsMultiple ? next.union([value]) : [value]
                } else {
                    next.remove(value)
                }
                expanded = next
            }
        )
    }
}

@available(iOS 16, macOS 13, *)
private struct NovaAccordionReveal: Animatable {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
}

@available(iOS 16, macOS 13, *)
extension NovaAccordionReveal: ViewModifier {
    @MainActor
    func body(content: Content) -> some View {
        NovaAccordionPanelLayout(progress: progress) { content }
            .clipped()
            .contentShape(Rectangle())
    }
}

@available(iOS 16, macOS 13, *)
private struct NovaAccordionPanelLayout: Layout {
    var progress: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let panel = subviews.first else { return .zero }
        let size = panel.sizeThatFits(proposal)
        return CGSize(width: size.width, height: size.height * min(1, max(0, progress)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: CGPoint(x: bounds.midX, y: bounds.minY), anchor: .top, proposal: proposal)
    }
}
