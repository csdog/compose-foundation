import SwiftUI

#if os(macOS)
import AppKit
#endif

public struct Tooltip: ViewModifier {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.layoutDirection) private var direction
    @Environment(\.isEnabled) private var isEnabled
    @State private var isVisible = false
    @StateObject private var interaction: FoundationTooltipInteraction
    @ScaledMetric(relativeTo: .caption) private var novaFontSize: CGFloat = 12

    private let title: String
    private let side: Edge
    private let delay: UInt64
    private let presentation: Binding<Bool>?
    private let usesSystemHelp: Bool

    public init(_ title: String) {
        self.init(title, presentation: nil, side: .top, delay: 0, usesSystemHelp: true)
    }

    /// Places the hint on a logical edge. The hover delay is in seconds.
    public init(_ title: String, side: Edge, delay: TimeInterval = 0) {
        self.init(title, presentation: nil, side: side, delay: delay)
    }

    /// Binds persistent visibility so the caller can also present a hint from keyboard focus.
    /// A temporary touch hint from a long press is separate from this binding.
    public init(_ title: String, isPresented: Binding<Bool>, side: Edge = .top, delay: TimeInterval = 0) {
        self.init(title, presentation: isPresented, side: side, delay: delay)
    }

    init(_ title: String, presentation: Binding<Bool>?, side: Edge, delay: TimeInterval,
         usesSystemHelp: Bool = false, interaction: FoundationTooltipInteraction = FoundationTooltipInteraction()) {
        self.title = title
        self.presentation = presentation
        self.side = side
        let seconds = delay.isFinite ? min(max(0, delay), Double(UInt64.max / 1_000_000_000)) : 0
        self.delay = UInt64(seconds * 1_000_000_000)
        self.usesSystemHelp = usesSystemHelp
        self._interaction = StateObject(wrappedValue: interaction)
    }

    @ViewBuilder
    public func body(content: Content) -> some View {
        #if os(macOS)
        if usesSystemHelp {
            let nativeHelp = theme.preset != .nova
            hint(around: content.help(nativeHelp ? title : ""), usesNativeHelp: nativeHelp)
        } else {
            hint(around: content)
        }
        #else
        hint(around: content)
        #endif
    }

    @ViewBuilder
    private func hint<Trigger: View>(around content: Trigger, usesNativeHelp: Bool = false) -> some View {
        let presented = presentation ?? $isVisible
        let showsHint = !usesNativeHelp && isEnabled && (presented.wrappedValue || interaction.isLongPressVisible)
        let positionedBubble = bubble
            .fixedSize()
            .accessibilityHidden(true)
            .allowsHitTesting(false)
            .opacity(showsHint ? 1 : 0)
            .alignmentGuide(.top) { $0.height }
            .alignmentGuide(.bottom) { _ in 0 }
            .alignmentGuide(.leading) { $0.width }
            .alignmentGuide(.trailing) { _ in 0 }

        let trigger = content
            .accessibilityHint(Text(title))
            .onHover { inside in
                if !usesNativeHelp {
                    interaction.pointerChanged(inside && isEnabled, presented: presented, delay: delay)
                }
            }
            .overlay(positionedBubble, alignment: alignment)
            .onChange(of: isEnabled) { enabled in
                if !enabled { interaction.pointerChanged(false, presented: presented, delay: 0) }
            }
            .onChange(of: usesNativeHelp) { nativeHelp in
                if nativeHelp { interaction.pointerChanged(false, presented: presented, delay: 0) }
            }
            .onChange(of: presented.wrappedValue) { interaction.visibilityChanged($0) }
            .onDisappear { interaction.cancel() }
        #if os(macOS)
        trigger.background(
            TooltipEscapeMonitor(isActive: showsHint) {
                guard isEnabled, presented.wrappedValue || interaction.isLongPressVisible else { return false }
                interaction.pointerChanged(false, presented: presented, delay: 0)
                return !presented.wrappedValue
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        )
        #else
        trigger.simultaneousGesture(LongPressGesture().onEnded { _ in
            if isEnabled { interaction.longPressed(presented: presented) }
        })
        #endif
    }

    private var alignment: Alignment {
        switch side {
        case .top: return .top
        case .bottom: return .bottom
        case .leading: return .leading
        case .trailing: return .trailing
        }
    }

    @ViewBuilder
    private var bubble: some View {
        let palette = theme.palette(for: colorScheme)
        let isNova = theme.preset == .nova
        let label = Text(title)
            .font(isNova ? .system(size: novaFontSize) : .caption)
            .multilineTextAlignment(.center)
            .foregroundColor(palette.background)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, isNova ? 12 : 7)
            .padding(.vertical, isNova ? 6 : 7)
            .frame(maxWidth: 288)
            .background(RoundedRectangle(cornerRadius: 6).fill(palette.foreground))
        if isNova {
            let vertical = side == .top || side == .bottom
            let arrow = TooltipArrow(side: side, direction: direction)
                .fill(palette.foreground)
                // The path already points toward the trigger for both layout directions.
                .environment(\.layoutDirection, .leftToRight)
                .frame(width: vertical ? 10 : 4, height: vertical ? 4 : 10)
            switch side {
            case .top:
                VStack(spacing: 0) {
                    label
                    arrow
                }
            case .bottom:
                VStack(spacing: 0) {
                    arrow
                    label
                }
            case .leading:
                HStack(spacing: 0) {
                    label
                    arrow
                }
            case .trailing:
                HStack(spacing: 0) {
                    arrow
                    label
                }
            }
        } else {
            label.padding(oppositeEdge, 6)
        }
    }

    private var oppositeEdge: Edge.Set {
        switch side {
        case .top: return .bottom
        case .bottom: return .top
        case .leading: return .trailing
        case .trailing: return .leading
        }
    }
}

private struct TooltipArrow: Shape {
    let side: Edge
    let direction: LayoutDirection

    func path(in rect: CGRect) -> Path {
        let origin = rect.origin
        let topRight = CGPoint(x: rect.maxX, y: rect.minY)
        let bottomLeft = CGPoint(x: rect.minX, y: rect.maxY)
        let bottomRight = CGPoint(x: rect.maxX, y: rect.maxY)
        var path = Path()
        switch side {
        case .top:
            path.move(to: origin)
            path.addLine(to: topRight)
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        case .bottom:
            path.move(to: bottomLeft)
            path.addLine(to: bottomRight)
            path.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
        case .leading, .trailing:
            let pointsRight = (side == .leading) == (direction == .leftToRight)
            path.move(to: pointsRight ? origin : topRight)
            path.addLine(to: pointsRight ? bottomLeft : bottomRight)
            path.addLine(to: CGPoint(x: pointsRight ? rect.maxX : rect.minX, y: rect.midY))
        }
        path.closeSubpath()
        return path
    }
}

#if os(macOS)
private struct TooltipEscapeMonitor: NSViewRepresentable {
    let isActive: Bool
    let dismiss: @MainActor () -> Bool

    func makeNSView(context: Context) -> MonitorView {
        MonitorView()
    }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.update(dismiss: isActive ? dismiss : nil)
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) {
        view.update(dismiss: nil)
    }

    final class MonitorView: NSView {
        private var monitor: Any?
        private var dismiss: (@MainActor () -> Bool)?

        func update(dismiss: (@MainActor () -> Bool)?) {
            self.dismiss = dismiss
            // Change the key subscription without replacing the view under the pointer.
            if dismiss == nil {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            } else if monitor == nil {
                // Escape may belong to a parent command, and a hovered trigger may not have focus.
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    guard let self, let window = self.window, event.window === window, window.isKeyWindow,
                          event.keyCode == 53,
                          event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty,
                          self.dismiss?() == true else { return event }
                    return nil
                }
            }
        }
    }
}
#endif

final class FoundationTooltipInteraction: ObservableObject {
    @Published private(set) var isLongPressVisible = false
    private var transition: (task: Task<Void, Never>, startingVisibility: Bool)?

    @MainActor
    func pointerChanged(_ inside: Bool, presented: Binding<Bool>, delay: UInt64) {
        if inside && isLongPressVisible {
            // An already visible hint can transfer directly to hover. A rejected
            // presentation leaves the touch hint and its original timeout active.
            if !presented.wrappedValue { presented.wrappedValue = true }
            if presented.wrappedValue { cancel() }
            return
        }
        cancel()
        if inside && delay > 0 {
            let startingVisibility = presented.wrappedValue
            schedule(delay: delay, startingVisibility: startingVisibility) {
                if presented.wrappedValue == startingVisibility { presented.wrappedValue = true }
            }
        } else if presented.wrappedValue != inside {
            presented.wrappedValue = inside
        }
    }

    @MainActor
    func longPressed(presented: Binding<Bool>) {
        cancel()
        guard !presented.wrappedValue else { return }
        isLongPressVisible = true
        schedule(delay: 2_000_000_000, startingVisibility: false) { [weak self] in
            self?.isLongPressVisible = false
        }
    }

    @MainActor
    func cancel() {
        transition?.task.cancel()
        transition = nil
        if isLongPressVisible { isLongPressVisible = false }
    }

    @MainActor
    func visibilityChanged(_ visible: Bool) {
        if let transition, visible != transition.startingVisibility { cancel() }
    }

    @MainActor
    private func schedule(delay: UInt64, startingVisibility: Bool, perform: @escaping @MainActor () -> Void) {
        let task = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: delay) } catch { return }
            // Cancellation may win after the sleep finishes but before this continuation resumes.
            guard !Task.isCancelled, let self else { return }
            self.transition = nil
            perform()
        }
        transition = (task, startingVisibility)
    }
}
