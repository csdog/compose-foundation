import SwiftUI

struct FoundationPresentationHeader<Close: View>: View {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.textCase) private var textCase
    let title: String
    let description: Text?
    let alignment: VerticalAlignment
    let close: Close
    let dismiss: () -> Void

    var body: some View {
        let heading = Text(title)
            .font(theme.font(.headline, heading: true))
            .textCase(theme.preset == .sera ? .uppercase : textCase)
            .accessibilityAddTraits(.isHeader)
        let dismissButton = close.keyboardShortcut(.cancelAction)
        if #available(iOS 17, macOS 14, *) {
            FoundationPresentationFocus(heading: heading, close: dismissButton, onActivate: dismiss) { heading, close in
                FoundationPresentationHeaderRow(
                    heading: heading, description: description, alignment: alignment, close: close
                )
            }
        } else {
            FoundationPresentationHeaderRow(
                heading: heading, description: description, alignment: alignment, close: dismissButton
            )
        }
    }
}

@available(iOS 15, macOS 12, *)
struct FoundationPresentationFocus<Heading: View, Close: View, Layout: View>: View {
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @FocusState private var closeFocused: Bool
    @AccessibilityFocusState(for: .voiceOver) private var headingFocused: Bool
    #if os(macOS) && DRAWER_CLOSE_REQUEST_AUDIT
    @State private var closeAuditMount = UUID()
    #endif

    let heading: Heading
    let close: Close
    let onActivate: () -> Void
    @ViewBuilder let layout: (AnyView, AnyView) -> Layout

    @available(iOS 17, macOS 14, *)
    private var closeFocusInteractions: FocusInteractions {
        #if os(macOS)
        [.edit, .activate]
        #else
        .activate
        #endif
    }

    var body: some View {
        content
            #if os(macOS) && DRAWER_CLOSE_REQUEST_AUDIT
            .onAppear { DrawerCloseRequestWitness.update(closeAuditMount, focused: closeFocused) }
            .onChange(of: closeFocused) { DrawerCloseRequestWitness.update(closeAuditMount, focused: $0) }
            .onDisappear { DrawerCloseRequestWitness.remove(closeAuditMount) }
            #endif
            .task {
                await Task.yield()
                guard !Task.isCancelled else { return }
                if voiceOverEnabled {
                    headingFocused = true
                } else {
                    closeFocused = true
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        let focusedHeading = AnyView(heading.accessibilityFocused($headingFocused))
        if #available(iOS 17, macOS 14, *) {
            let focusTarget = close.focusable(interactions: closeFocusInteractions)
                .focused($closeFocused)
            layout(focusedHeading, AnyView(focusTarget
                .onKeyPress(keys: [.return, .space], phases: .down) { press in
                    guard press.modifiers.intersection([.command, .control, .option, .shift]).isEmpty else {
                        return .ignored
                    }
                    #if os(macOS) && DRAWER_CLOSE_REQUEST_AUDIT
                    DrawerCloseRequestWitness.activate(openMount: closeAuditMount, action: onActivate)
                    #else
                    onActivate()
                    #endif
                    return .handled
                }))
                .defaultFocus($closeFocused, !voiceOverEnabled)
        } else {
            layout(focusedHeading, AnyView(close.focused($closeFocused)))
        }
    }
}

#if os(macOS) && DRAWER_CLOSE_REQUEST_AUDIT
@MainActor
enum DrawerCloseRequestWitness {
    static let enabled = CommandLine.arguments.contains("--probe-drawer-close-interlock")
    private static var focus: [UUID: Bool] = [:]
    private(set) static var keyMounts: [UUID] = []
    private static var activePrimary: (() -> Void)?

    static var focusedMount: UUID? {
        let focused = focus.filter { $0.value }
        return focused.count == 1 ? focused.first?.key : nil
    }

    static func update(_ mount: UUID, focused: Bool) {
        guard enabled, focus[mount] != focused else { return }
        focus[mount] = focused
        print("DRAWER_PRIMARY_FOCUS mount=\(mount) focused=\(focused)")
    }

    static func remove(_ mount: UUID) {
        guard enabled, focus.removeValue(forKey: mount) != nil else { return }
        print("DRAWER_PRIMARY_FOCUS unmounted=\(mount)")
    }

    static func activate(openMount: UUID, action: @escaping () -> Void) {
        if enabled {
            keyMounts.append(openMount)
            print("DRAWER_PRIMARY_KEY mount=\(openMount) focused=\(focus[openMount] == true)")
            activePrimary = action
        }
        defer { activePrimary = nil }
        action()
    }

    static func reenterPrimary() -> Bool {
        guard let activePrimary else { return false }
        activePrimary()
        return true
    }
}
#endif

private struct FoundationPresentationHeaderRow<Heading: View, Close: View>: View {
    let heading: Heading
    let description: Text?
    let alignment: VerticalAlignment
    let close: Close

    var body: some View {
        HStack(alignment: alignment) {
            VStack(alignment: .leading, spacing: 5) {
                heading
                description
            }
            Spacer()
            close
        }
    }
}
