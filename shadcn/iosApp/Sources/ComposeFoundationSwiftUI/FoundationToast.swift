import SwiftUI

public struct Toast: ViewModifier {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding private var isPresented: Bool
    @State private var dismissal: Task<Void, Never>?

    private let title: String
    private let message: String?
    private let autoDismiss: Bool

    public init(isPresented: Binding<Bool>, title: String, message: String? = nil, autoDismiss: Bool = true) {
        self._isPresented = isPresented
        self.title = title
        self.message = message
        self.autoDismiss = autoDismiss
    }

    public func body(content: Content) -> some View {
        let nova = theme.preset == .nova
        content.overlay(
            Group {
                if isPresented {
                    FoundationToastCard(title: title, message: message) { isPresented = false }
                        .padding(nova ? 0 : 16)
                        .transition(nova ? NovaToastMotion.transition() : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(nova ? 16 : 0)
            .modifier(ToastMotionViewport(enabled: nova, alignment: .bottom)),
            alignment: .bottom
        )
        .animation(
            reduceMotion ? nil : nova ? NovaToastMotion.animation : .easeInOut(duration: theme.preset?.metrics.visibility ?? 0.15),
            value: isPresented
        )
        .onAppear(perform: updateDismissal)
        .onChange(of: isPresented) { _ in updateDismissal() }
        .onDisappear { dismissal?.cancel() }
    }

    private func updateDismissal() {
        dismissal?.cancel()
        dismissal = nil
        guard isPresented, autoDismiss else { return }
        dismissal = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 4_000_000_000)
                guard !Task.isCancelled else { return }
                isPresented = false
            } catch {
                return
            }
        }
    }
}

public enum ToastVariant: Sendable {
    case success, error, warning, info, loading

    fileprivate var icon: String {
        switch self {
        case .success: return "checkmark.circle"
        case .error: return "xmark.circle"
        case .warning: return "exclamationmark.triangle"
        case .info: return "info.circle"
        case .loading: return "clock"
        }
    }
}

public struct ToastAction {
    public let title: String
    fileprivate let handler: @MainActor () -> Void

    public init(_ title: String, perform handler: @escaping @MainActor () -> Void) {
        self.title = title
        self.handler = handler
    }
}

/// Own one state object per notification viewport.
@MainActor public final class ToastState: ObservableObject {
    public struct Message: Identifiable {
        public let id: UUID
        public let title: String
        public let message: String?
        public let variant: ToastVariant?
        fileprivate let action: ToastAction?
    }

    @Published public private(set) var messages: [Message] = []
    private var dismissals: [UUID: Task<Void, Never>] = [:]

    public init() {}

    deinit {
        for task in dismissals.values { task.cancel() }
    }

    /// Pass an empty title with a message for a description-only toast.
    /// Set durationMilliseconds to zero for a toast that stays until dismissed.
    @discardableResult
    public func show(
        _ title: String, message: String? = nil, variant: ToastVariant? = nil,
        durationMilliseconds: UInt64 = 5_000, action: ToastAction? = nil
    ) -> UUID {
        let id = UUID()
        messages.append(Message(id: id, title: title, message: message, variant: variant, action: action))
        if durationMilliseconds > 0 {
            let nanosecondsPerMillisecond: UInt64 = 1_000_000
            let duration = min(durationMilliseconds, UInt64.max / nanosecondsPerMillisecond)
            dismissals[id] = Task { [weak self] in
                do {
                    try await Task.sleep(nanoseconds: duration * nanosecondsPerMillisecond)
                } catch {
                    return
                }
                self?.dismiss(id)
            }
        }
        return id
    }

    public func dismiss(_ id: UUID) {
        dismissals.removeValue(forKey: id)?.cancel()
        messages.removeAll { $0.id == id }
    }

    public func dismissAll() {
        for task in dismissals.values { task.cancel() }
        dismissals.removeAll()
        messages.removeAll()
    }

    fileprivate func performAction(for id: UUID) {
        guard let action = messages.first(where: { $0.id == id })?.action else { return }
        dismiss(id)
        action.handler()
    }

    func visibleMessages(limit: Int) -> ArraySlice<Message> {
        messages.suffix(max(0, limit))
    }
}

/// Attach this modifier to the root of the area that displays notifications.
public struct Toaster: ViewModifier {
    @ObservedObject private var state: ToastState
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let visibleToasts: Int
    private let alignment: Alignment

    public init(
        state: ToastState, visibleToasts: Int = 3, alignment: Alignment = .bottomTrailing
    ) {
        self.state = state
        self.visibleToasts = visibleToasts
        self.alignment = alignment
    }

    public func body(content: Content) -> some View {
        let messages = state.visibleMessages(limit: visibleToasts)
        let towardTop = alignment.vertical == .top
        let slidesAtEdge = theme.preset == .nova && (towardTop || alignment.vertical == .bottom)
        let transition = slidesAtEdge && !reduceMotion
            ? NovaToastMotion.stackTransition(towardTop: towardTop) : .opacity
        content.overlay(
            VStack(spacing: 8) {
                ForEach(messages) { toast in
                    let label = toast.title.isEmpty ? toast.message : toast.title
                    FoundationToastCard(
                        title: toast.title, message: toast.message, variant: toast.variant,
                        actionTitle: toast.action?.title,
                        closeLabel: label.map { Text("Dismiss \($0)") } ?? Text("Dismiss"),
                        performAction: { state.performAction(for: toast.id) }
                    ) {
                        state.dismiss(toast.id)
                    }
                    .transition(transition)
                }
            }
            .frame(maxWidth: 384)
            .padding(16)
            .modifier(ToastMotionViewport(enabled: slidesAtEdge, alignment: alignment))
            .animation(
                reduceMotion ? nil : slidesAtEdge ? NovaToastMotion.animation
                    : .easeInOut(duration: theme.preset?.metrics.visibility ?? 0.15),
                value: messages.map(\.id)
            ),
            alignment: alignment
        )
    }
}

private struct ToastMotionViewport: ViewModifier {
    let enabled: Bool
    let alignment: Alignment

    func body(content: Content) -> some View {
        if enabled {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
                .clipped()
        } else {
            content
        }
    }
}

private struct NovaToastMotion: GeometryEffect {
    static var animation: Animation { .timingCurve(0.22, 1, 0.36, 1, duration: 0.5) }

    var progress: CGFloat
    let direction: CGFloat
    let heightMultiplier: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(
            translationX: 0, y: size.height * heightMultiplier * direction * progress
        ))
    }

    static func transition(towardTop: Bool = false) -> AnyTransition {
        slide(towardTop: towardTop, heightMultiplier: 1.5)
    }

    static func stackTransition(towardTop: Bool) -> AnyTransition {
        // Sonner 2.0.7 expanded stacks fade and move by the card's height on dismissal.
        let removal = slide(towardTop: towardTop, heightMultiplier: 1)
            .combined(with: .opacity)
            .animation(.timingCurve(0.25, 0.1, 0.25, 1, duration: 0.4))
        return .asymmetric(insertion: transition(towardTop: towardTop), removal: removal)
    }

    private static func slide(towardTop: Bool, heightMultiplier: CGFloat) -> AnyTransition {
        let direction: CGFloat = towardTop ? -1 : 1
        return .modifier(
            active: Self(progress: 1, direction: direction, heightMultiplier: heightMultiplier),
            identity: Self(progress: 0, direction: direction, heightMultiplier: heightMultiplier)
        )
    }
}

private struct FoundationToastCard: View {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.font) private var inheritedFont
    #if TOAST_STACK_MOTION_AUDIT
    @Environment(\.toastStackMotionMarker) private var stackMotionMarker
    #endif
    @ScaledMetric(relativeTo: .subheadline) private var novaTextSize: CGFloat = 14

    let title: String
    let message: String?
    var variant: ToastVariant? = nil
    var actionTitle: String? = nil
    var closeLabel = Text("Dismiss")
    var performAction: () -> Void = {}
    var dismiss: () -> Void

    var body: some View {
        let palette = theme.palette(for: colorScheme)
        let nova = theme.preset == .nova
        let hasTitle = !title.isEmpty
        let shape = RoundedRectangle(cornerRadius: theme.cornerRadius + (nova ? 6 : 0))
        HStack(spacing: nova ? 8 : 12) {
            if let variant {
                Image(systemName: nova && variant == .error ? "xmark.octagon" : variant.icon)
                    .font(nova ? .system(size: 14, weight: .medium) : inheritedFont)
                    .frame(width: nova ? 16 : nil, height: nova ? 16 : nil)
                    .foregroundColor(variant == .error ? palette.destructive : palette.foreground)
                    #if TOAST_STACK_MOTION_AUDIT
                    .overlay(Group {
                        if stackMotionMarker && variant == .error {
                            Color(red: 0, green: 1, blue: 1)
                                .frame(width: 6, height: 6)
                                .allowsHitTesting(false)
                        }
                    })
                    #endif
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: nova ? 4 : 3) {
                if hasTitle {
                    Text(title)
                        .font(nova ? .system(size: novaTextSize, weight: .medium)
                              : theme.font(.subheadline, weight: .semibold))
                        .foregroundColor(palette.foreground)
                }
                if let message {
                    Text(message)
                        .font(nova ? .system(size: novaTextSize) : theme.font(.caption))
                        .foregroundColor(palette.mutedForeground)
                }
            }
            Spacer(minLength: 0)
            if let actionTitle {
                Button(actionTitle, action: performAction)
                    .buttonStyle(nova ? Shadcn.ButtonStyle(.outline, size: .small) : Shadcn.ButtonStyle(.outline))
            }
            Button(action: dismiss) {
                if nova {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(palette.mutedForeground)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                } else {
                    Image(systemName: "xmark").padding(7)
                }
            }
            .buttonStyle(PlainButtonStyle())
            .accessibilityLabel(closeLabel)
        }
        .foregroundColor(palette.foreground)
        .padding(.leading, nova ? 16 : 12)
        .padding(.trailing, nova ? 9 : 12)
        .padding(.vertical, nova ? (hasTitle && message != nil ? 17 : 9) : 12)
        .background(shape.fill(palette.card).shadow(color: nova ? .black.opacity(0.12) : .clear, radius: 6, y: 4))
        .overlay(shape.strokeBorder(palette.border).allowsHitTesting(false))
        .shadow(color: nova ? .clear : .black.opacity(0.12), radius: 6, y: 2)
    }
}

#if TOAST_STACK_MOTION_AUDIT
private struct ToastStackMotionMarkerKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var toastStackMotionMarker: Bool {
        get { self[ToastStackMotionMarkerKey.self] }
        set { self[ToastStackMotionMarkerKey.self] = newValue }
    }
}
#endif
