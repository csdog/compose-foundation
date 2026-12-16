import SwiftUI

public struct HoverCard<Card: View>: ViewModifier {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @State private var isPresented = false
    @StateObject private var interaction: FoundationHoverCardInteraction

    private let presentation: Binding<Bool>?
    private let width: CGFloat?
    private let card: () -> Card

    public init(@ViewBuilder card: @escaping () -> Card) {
        self.init(presentation: nil, width: nil, interaction: FoundationHoverCardInteraction(), card: card)
    }

    /// Uses caller-controlled presentation. Width includes the card's padding.
    public init(isPresented: Binding<Bool>, width: CGFloat? = nil, @ViewBuilder card: @escaping () -> Card) {
        self.init(presentation: isPresented, width: width, interaction: FoundationHoverCardInteraction(), card: card)
    }

    init(presentation: Binding<Bool>?, width: CGFloat? = nil, interaction: FoundationHoverCardInteraction,
         @ViewBuilder card: @escaping () -> Card) {
        self.presentation = presentation
        self.width = width
        self._interaction = StateObject(wrappedValue: interaction)
        self.card = card
    }

    public func body(content: Content) -> some View {
        let presented = presentation ?? $isPresented
        let delay: UInt64 = theme.preset == .nova ? 100_000_000 : 180_000_000
        return content
            .onHover { interaction.pointerChanged($0, isTrigger: true, presented: presented, closeDelay: delay) }
            .simultaneousGesture(LongPressGesture().onEnded { _ in interaction.openFromTouch(presented) })
            .onChange(of: presented.wrappedValue) { visible in
                if visible == presented.wrappedValue { interaction.presentationChanged(visible) }
            }
            .onDisappear { interaction.disappear() }
            .background(presentationAnchor(presented: presented, closeDelay: delay))
    }

    @ViewBuilder
    private func presentationAnchor(presented: Binding<Bool>, closeDelay: UInt64) -> some View {
        if theme.preset == .nova {
            Color.clear.modifier(Popover(
                isPresented: presented, width: width ?? 256, alignmentOffset: 4, takesFocus: !interaction.openedByHover,
                onPanelHover: { interaction.pointerChanged($0, isTrigger: false, presented: presented, closeDelay: closeDelay) },
                content: card
            ))
        } else {
            Color.clear.popover(isPresented: presented) {
                let palette = theme.palette(for: colorScheme)
                card().padding(12).foregroundColor(palette.foreground)
                    .frame(width: width)
                    .background(palette.card)
                    .onHover { interaction.pointerChanged($0, isTrigger: false, presented: presented, closeDelay: closeDelay) }
            }
        }
    }
}

final class FoundationHoverCardInteraction: ObservableObject {
    @Published private(set) var openedByHover = false
    private var transition: (opens: Bool, task: Task<Void, Never>)?
    private var pointerInsideTrigger = false
    private var pointerInsidePanel = false

    @MainActor
    func pointerChanged(_ inside: Bool, isTrigger: Bool, presented: Binding<Bool>, closeDelay: UInt64) {
        if isTrigger {
            pointerInsideTrigger = inside
        } else {
            pointerInsidePanel = inside && presented.wrappedValue
            // A dismissed panel can report an exit after a new trigger entry.
            guard presented.wrappedValue else { return }
        }

        if inside {
            cancel()
            if isTrigger && !presented.wrappedValue { schedule(true, presented: presented, delay: 250_000_000) }
        } else if !pointerInsideTrigger && !pointerInsidePanel {
            cancel()
            if presented.wrappedValue && openedByHover {
                schedule(false, presented: presented, delay: closeDelay)
            }
        }
    }

    @MainActor
    func openFromTouch(_ presented: Binding<Bool>) {
        cancel()
        if openedByHover { openedByHover = false }
        presented.wrappedValue = true
    }

    @MainActor
    func presentationChanged(_ visible: Bool) {
        // The binding has already reached this transition's destination. An opposite
        // pending transition may belong to newer input and must stay scheduled.
        if transition?.opens == visible { cancel() }
        if !visible {
            pointerInsidePanel = false
            if openedByHover { openedByHover = false }
        }
    }

    @MainActor
    func disappear() {
        cancel()
        pointerInsideTrigger = false
        pointerInsidePanel = false
    }

    @MainActor
    private func cancel() {
        transition?.task.cancel()
        transition = nil
    }

    @MainActor
    private func schedule(_ show: Bool, presented: Binding<Bool>, delay: UInt64) {
        let task = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: delay) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.transition = nil
            guard presented.wrappedValue != show else { return }
            presented.wrappedValue = show
            if presented.wrappedValue == show {
                self.openedByHover = show
            }
        }
        transition = (opens: show, task: task)
    }
}
