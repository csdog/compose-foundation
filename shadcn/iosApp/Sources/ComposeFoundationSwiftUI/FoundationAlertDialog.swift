import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

public struct AlertDialog: ViewModifier {
    public enum Size: Sendable {
        case regular, small
    }

    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ScaledMetric(relativeTo: .body) private var novaTitleSize: CGFloat = 16
    @ScaledMetric(relativeTo: .subheadline) private var novaMessageSize: CGFloat = 14
    @Binding private var isPresented: Bool
    @State private var retainsNovaOverlay = false
    @State private var presentationID = UUID()
    @State private var releaseNovaOverlay: Task<Void, Never>?
    #if os(macOS)
    @State private var focusHost = AlertDialogFocusHost()
    #endif

    private let styledDuration = 0.10
    private let title: String
    private let message: String
    private let confirmTitle: String
    private let cancelTitle: String
    private let destructive: Bool
    private let size: Size?
    private let media: AnyView?
    private let onCancel: () -> Void
    private let onConfirm: () -> Void
    private var panelDismissal: (() -> Void)?

    public init(
        isPresented: Binding<Bool>,
        title: String,
        message: String,
        confirmTitle: String = "Continue",
        destructive: Bool = false,
        onConfirm: @escaping () -> Void
    ) {
        self.init(isPresented: isPresented, title: title, message: message, confirmTitle: confirmTitle,
                  cancelTitle: "Cancel", destructive: destructive, panelSize: nil, media: nil,
                  onCancel: {}, onConfirm: onConfirm)
    }

    /// Presents a styled dialog over the modified view. Apply to a container that fills the presentation area.
    public init(
        isPresented: Binding<Bool>,
        title: String,
        message: String,
        size: Size,
        confirmTitle: String = "Continue",
        cancelTitle: String = "Cancel",
        destructive: Bool = false,
        onCancel: @escaping () -> Void = {},
        onConfirm: @escaping () -> Void
    ) {
        self.init(isPresented: isPresented, title: title, message: message, confirmTitle: confirmTitle,
                  cancelTitle: cancelTitle, destructive: destructive, panelSize: size, media: nil,
                  onCancel: onCancel, onConfirm: onConfirm)
    }

    /// Adds a media view to the styled panel's header.
    public init<Media: View>(
        isPresented: Binding<Bool>,
        title: String,
        message: String,
        size: Size,
        confirmTitle: String = "Continue",
        cancelTitle: String = "Cancel",
        destructive: Bool = false,
        onCancel: @escaping () -> Void = {},
        onConfirm: @escaping () -> Void,
        @ViewBuilder media: () -> Media
    ) {
        self.init(isPresented: isPresented, title: title, message: message, confirmTitle: confirmTitle,
                  cancelTitle: cancelTitle, destructive: destructive, panelSize: size, media: AnyView(media()),
                  onCancel: onCancel, onConfirm: onConfirm)
    }

    private init(
        isPresented: Binding<Bool>, title: String, message: String, confirmTitle: String, cancelTitle: String,
        destructive: Bool, panelSize: Size?, media: AnyView?,
        onCancel: @escaping () -> Void, onConfirm: @escaping () -> Void
    ) {
        self._isPresented = isPresented
        self.title = title
        self.message = message
        self.confirmTitle = confirmTitle
        self.cancelTitle = cancelTitle
        self.destructive = destructive
        self.size = panelSize
        self.media = media
        self.onCancel = onCancel
        self.onConfirm = onConfirm
    }

    /// Reports closure of the styled panel once its background controls are enabled again.
    /// Restore the presenting control's focus here when the caller owns that focus.
    public func onDismiss(perform action: @escaping () -> Void) -> Self {
        var dialog = self
        dialog.panelDismissal = action
        return dialog
    }

    @ViewBuilder
    public func body(content: Content) -> some View {
        if let size {
            animateStyled(content
                .disabled(blocksBackground)
                .allowsHitTesting(!blocksBackground)
                .accessibilityHidden(blocksBackground)
                .compositingGroup()
                .blur(radius: isPresented && !reduceTransparency ? 4 : 0)
                .overlay(styledOverlay(size)))
                .overlay(novaExitShield)
                .background(focusAnchor)
                .onAppear { retainsNovaOverlay = theme.preset == .nova && isPresented }
                .onChange(of: isPresented, perform: updatePresentation)
                .onChange(of: theme.preset) { preset in
                    releaseNovaOverlay?.cancel()
                    retainsNovaOverlay = preset == .nova && isPresented
                }
                .onChange(of: blocksBackground) { blocked in
                    guard !blocked else { return }
                    let dismissed = presentationID
                    DispatchQueue.main.async {
                        guard presentationID == dismissed, !isPresented, !retainsNovaOverlay else { return }
                        #if os(macOS)
                        focusHost.restoreContentResponderIfNeeded()
                        #endif
                        panelDismissal?()
                    }
                }
                .onDisappear {
                    releaseNovaOverlay?.cancel()
                    retainsNovaOverlay = false
                    presentationID = UUID()
                }
        } else {
            content.alert(isPresented: $isPresented) {
                let confirm: Alert.Button = destructive
                    ? .destructive(Text(confirmTitle), action: onConfirm)
                    : .default(Text(confirmTitle), action: onConfirm)
                return Alert(
                    title: Text(title),
                    message: Text(message),
                    primaryButton: confirm,
                    secondaryButton: .cancel()
                )
            }
        }
    }

    @ViewBuilder
    private var focusAnchor: some View {
        #if os(macOS)
        AlertDialogFocusAnchor(host: focusHost)
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        #else
        EmptyView()
        #endif
    }

    #if os(macOS)
    private var usesNativePanelFocus: Bool {
        if #available(macOS 12, *) { return theme.preset == .nova }
        return false
    }
    #endif

    private var styledAnimation: Animation? {
        guard !reduceMotion else { return nil }
        return theme.preset == .nova
            ? .timingCurve(0.25, 0.1, 0.25, 1, duration: styledDuration)
            : .easeOut(duration: styledDuration)
    }

    private var blocksBackground: Bool {
        isPresented || (theme.preset == .nova && retainsNovaOverlay)
    }

    @ViewBuilder
    private func animateStyled<Panel: View>(_ panel: Panel) -> some View {
        let animated = panel.animation(styledAnimation, value: isPresented)
        if #available(iOS 17, macOS 14, *) {
            animated.transaction(value: isPresented) { transaction in
                guard theme.preset == .nova, !isPresented, retainsNovaOverlay else { return }
                let dismissed = presentationID
                transaction.addAnimationCompletion(criteria: .removed) {
                    DispatchQueue.main.async {
                        guard presentationID == dismissed, !isPresented else { return }
                        retainsNovaOverlay = false
                    }
                }
            }
        } else {
            animated
        }
    }

    @ViewBuilder
    private func styledOverlay(_ size: Size) -> some View {
        if theme.preset == .nova {
            GeometryReader { geometry in
                // Keep the scrim and panel as separate transitions in a persistent stack.
                ZStack {
                    if isPresented || retainsNovaOverlay {
                        backdrop
                            .opacity(isPresented ? 1 : 0)
                            .transition(.asymmetric(insertion: .opacity, removal: .identity))
                            .zIndex(1)
                        positionedPanel(size, availableSize: geometry.size)
                            .scaleEffect(isPresented ? 1 : 0.95)
                            .opacity(isPresented ? 1 : 0)
                            .allowsHitTesting(isPresented)
                            .accessibilityHidden(!isPresented)
                            .transition(.asymmetric(insertion: .scale(scale: 0.95).combined(with: .opacity),
                                                    removal: .identity))
                            .zIndex(2)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else if isPresented {
            GeometryReader { geometry in
                ZStack {
                    backdrop
                    positionedPanel(size, availableSize: geometry.size)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .transition(.opacity)
        }
    }

    private func updatePresentation(_ presented: Bool) {
        releaseNovaOverlay?.cancel()
        if presented {
            #if os(macOS)
            if usesNativePanelFocus && retainsNovaOverlay {
                // An interrupted exit retains the panel. Recover its host before the Cancel focus task resumes.
                focusHost.restoreContentResponderIfNeeded()
            }
            #endif
            presentationID = UUID()
            retainsNovaOverlay = theme.preset == .nova
            return
        }
        guard theme.preset == .nova else { return }
        if #available(iOS 17, macOS 14, *) { return }
        if reduceMotion {
            retainsNovaOverlay = false
            return
        }
        // Older SwiftUI releases don't expose a transaction animation completion.
        let dismissed = presentationID
        releaseNovaOverlay = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: UInt64(styledDuration * 1_000_000_000)) }
            catch { return }
            guard !Task.isCancelled, presentationID == dismissed, !isPresented else { return }
            retainsNovaOverlay = false
        }
    }

    private var novaExitShield: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture {}
            .allowsHitTesting(!isPresented && blocksBackground)
            .accessibilityHidden(true)
            .transaction { transaction in
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
    }

    private var backdrop: some View {
        Color.black.opacity(0.10).accessibilityHidden(true)
    }

    private func positionedPanel(_ size: Size, availableSize: CGSize) -> some View {
        let wide = size == .regular && availableSize.width >= 640
        let padding: CGFloat = 16
        return panel(wide: wide, equalActions: size == .small, availableHeight: max(1, availableSize.height - 2 * padding))
            .frame(width: min(wide ? 384 : 320, max(1, availableSize.width - 32)))
            .padding(.vertical, padding)
    }

    private func panel(wide: Bool, equalActions: Bool, availableHeight: CGFloat) -> some View {
        let palette = theme.palette(for: colorScheme)
        let shape = RoundedRectangle(cornerRadius: theme.popoverCornerRadius + 2)
        let heading = Text(title)
            .font(theme.preset == .nova ? .system(size: novaTitleSize, weight: .medium)
                  : theme.font(.body, weight: .medium, heading: true))
            .accessibilityAddTraits(.isHeader)
        let cancel = Button { finish(with: onCancel) } label: {
            actionLabel(cancelTitle, flexible: !wide)
        }
        .buttonStyle(Shadcn.ButtonStyle(.outline))
        .keyboardShortcut(.cancelAction)
        let confirm = confirmationButton(flexible: !wide)
            .buttonStyle(Shadcn.ButtonStyle(destructive ? .destructive : .primary))

        return VStack(spacing: 0) {
            if #available(iOS 15, macOS 12, *) {
                FoundationAlertDialogFocus(
                    heading: heading, cancel: cancel, isPresented: isPresented, dismiss: { finish(with: onCancel) }
                ) { heading, cancel in
                    sections(heading: heading, actions: footer(cancel: cancel, confirm: confirm,
                                                                wide: wide, equalActions: equalActions),
                             palette: palette, wide: wide, availableHeight: availableHeight)
                }
            } else {
                sections(heading: heading, actions: footer(cancel: cancel, confirm: confirm,
                                                            wide: wide, equalActions: equalActions),
                         palette: palette, wide: wide, availableHeight: availableHeight)
            }
        }
        .foregroundColor(palette.foreground)
        .background(shape.fill(palette.card))
        .clipShape(shape)
        .overlay(shape.strokeBorder(palette.foreground.opacity(0.10)).allowsHitTesting(false))
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { finish(with: onCancel) }
    }

    private func sections<Heading: View, Actions: View>(
        heading: Heading, actions: Actions, palette: Palette, wide: Bool, availableHeight: CGFloat
    ) -> some View {
        let headerGap: CGFloat = 6
        let copy = VStack(alignment: wide ? .leading : .center, spacing: headerGap) {
            heading
            Text(message)
                .font(theme.preset == .nova ? .system(size: novaMessageSize) : theme.font(.subheadline))
                .foregroundColor(palette.mutedForeground)
                .multilineTextAlignment(wide ? .leading : .center)
                .fixedSize(horizontal: false, vertical: true)
        }
        let header = Group {
            if let media {
                let mediaFill = theme.preset == .nova ? palette.muted : palette.secondary
                let badge = media
                    .frame(width: 40, height: 40)
                    .background(RoundedRectangle(cornerRadius: theme.cornerRadius).fill(mediaFill))
                if wide {
                    HStack(alignment: .top, spacing: 16) {
                        badge
                        copy
                    }
                } else {
                    // Nova's stacked grid adds the media bottom margin to the header row gap.
                    let mediaBottomMargin: CGFloat = 8
                    VStack(spacing: theme.preset == .nova ? headerGap + mediaBottomMargin : 12) {
                        badge
                        copy
                    }
                }
            } else {
                copy
            }
        }
        .frame(maxWidth: .infinity, alignment: wide ? .leading : .center)
        .padding(16)
        let footer = VStack(spacing: 0) {
            Rectangle().fill(palette.border).frame(height: 1).accessibilityHidden(true)
            actions.padding(16)
        }
        .background((theme.preset == .nova ? palette.muted : palette.secondary).opacity(0.5))

        return AlertDialogSections(header: header, footer: footer, availableHeight: availableHeight)
    }

    @ViewBuilder
    private func footer<Cancel: View, Confirm: View>(
        cancel: Cancel, confirm: Confirm, wide: Bool, equalActions: Bool
    ) -> some View {
        if wide || equalActions {
            HStack(spacing: 8) {
                cancel
                confirm
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            VStack(spacing: 8) {
                confirm
                cancel
            }
        }
    }

    @ViewBuilder
    private func confirmationButton(flexible: Bool) -> some View {
        if #available(iOS 15, macOS 12, *) {
            Button(role: destructive ? .destructive : nil) { finish(with: onConfirm) } label: {
                actionLabel(confirmTitle, flexible: flexible)
            }
        } else {
            Button { finish(with: onConfirm) } label: {
                actionLabel(confirmTitle, flexible: flexible)
            }
        }
    }

    private func actionLabel(_ title: String, flexible: Bool) -> some View {
        Text(title).frame(maxWidth: flexible ? .infinity : nil)
    }

    private func finish(with action: () -> Void) {
        guard isPresented else { return }
        isPresented = false
        action()
    }
}

private struct AlertDialogSections<Header: View, Footer: View>: View {
    let header: Header
    let footer: Footer
    let availableHeight: CGFloat
    @State private var headerHeight: CGFloat = 0
    @State private var footerHeight: CGFloat = 0

    @ViewBuilder
    var body: some View {
        let header = measured(header, height: $headerHeight)
        let footer = measured(footer, height: $footerHeight)
        let headerRoom = availableHeight - footerHeight

        if headerRoom < 1 {
            // The actions alone may exceed a very short window. They must remain reachable.
            ScrollView {
                VStack(spacing: 0) {
                    header
                    footer
                }
            }
            .frame(height: availableHeight)
        } else {
            VStack(spacing: 0) {
                if headerHeight > headerRoom {
                    ScrollView { header }
                        .frame(height: headerRoom)
                } else {
                    header
                }
                footer
            }
        }
    }

    private func measured<SectionView: View>(_ view: SectionView, height: Binding<CGFloat>) -> some View {
        view.fixedSize(horizontal: false, vertical: true)
            .background(GeometryReader { geometry in
                Color.clear
                    .onAppear { height.wrappedValue = geometry.size.height }
                    .onChange(of: geometry.size.height) { height.wrappedValue = $0 }
            })
    }
}

#if os(macOS)
private final class AlertDialogFocusHost {
    weak var view: NSView?

    @MainActor
    func restoreContentResponderIfNeeded() {
        // When the panel's focused view disappears, AppKit can leave the window itself as first responder.
        // Reconnect SwiftUI's responder chain before the caller requests focus.
        guard let window = view?.window, window.isKeyWindow, window.firstResponder === window,
              let content = window.contentView, content.window === window else { return }
        window.makeFirstResponder(content)
    }
}

private struct AlertDialogFocusAnchor: NSViewRepresentable {
    let host: AlertDialogFocusHost

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        host.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        host.view = view
    }
}
#endif

@available(iOS 15, macOS 12, *)
private struct FoundationAlertDialogFocus<Heading: View, Cancel: View, Layout: View>: View {
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @FocusState private var cancelFocused: Bool
    #if os(iOS)
    @StateObject private var legacyKeyboardFocus = LegacyAlertDialogKeyboardFocus()
    #endif
    @AccessibilityFocusState(for: .voiceOver) private var headingFocused: Bool

    let heading: Heading
    let cancel: Cancel
    let isPresented: Bool
    let dismiss: () -> Void
    @ViewBuilder let layout: (AnyView, AnyView) -> Layout

    var body: some View {
        focusablePanel.task(id: isPresented) {
            guard isPresented else {
                cancelFocused = false
                headingFocused = false
                return
            }
            await Task.yield()
            guard !Task.isCancelled else { return }
            if voiceOverEnabled {
                headingFocused = true
            } else {
                cancelFocused = true
            }
        }
    }

    @ViewBuilder
    private var focusablePanel: some View {
        let focusedHeading = AnyView(heading.accessibilityFocused($headingFocused))
        if #available(iOS 17, macOS 14, *) {
            #if os(macOS)
            let interactions: FocusInteractions = [.edit, .activate]
            #else
            let interactions: FocusInteractions = .activate
            #endif
            layout(
                focusedHeading,
                AnyView(cancel
                    .focusable(isPresented, interactions: interactions)
                    .focused($cancelFocused)
                    .onKeyPress(keys: [.return, .space, .escape], phases: .down) { press in
                        guard isPresented, press.modifiers.intersection([.command, .control, .option, .shift]).isEmpty else {
                            return .ignored
                        }
                        dismiss()
                        return .handled
                    })
            )
            .defaultFocus($cancelFocused, isPresented && !voiceOverEnabled)
        } else {
            #if os(macOS)
            layout(focusedHeading, AnyView(cancel.focusable(isPresented).focused($cancelFocused)))
                .background(
                    Button(action: dismiss) { Color.clear }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!isPresented || !cancelFocused || voiceOverEnabled)
                        .frame(width: 0, height: 0)
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                )
            #else
            layout(focusedHeading, AnyView(cancel.focused($cancelFocused)
                .background(LegacyAlertDialogCancelAnchor(focus: legacyKeyboardFocus))))
                .background(
                    LegacyAlertDialogReturnShortcut(focus: legacyKeyboardFocus,
                                                    isEnabled: isPresented && !voiceOverEnabled, dismiss: dismiss)
                )
            #endif
        }
    }
}

#if os(iOS)
@available(iOS 15, *)
private struct LegacyAlertDialogReturnShortcut: View {
    @ObservedObject var focus: LegacyAlertDialogKeyboardFocus
    let isEnabled: Bool
    let dismiss: () -> Void

    var body: some View {
        Button {
            // Read live focus too, in case the shortcut arrived before SwiftUI rendered the latest update.
            guard isEnabled, focus.permitsDefaultAction else { return }
            dismiss()
        } label: {
            Color.clear
        }
        .keyboardShortcut(.defaultAction)
        .disabled(!isEnabled || !focus.defaultActionAvailable)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
        .onReceive(NotificationCenter.default.publisher(for: UIFocusSystem.didUpdateNotification)) { _ in
            focus.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIWindow.didBecomeKeyNotification)) { _ in
            focus.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIWindow.didResignKeyNotification)) { _ in
            focus.refresh()
        }
        .onChange(of: isEnabled) { _ in focus.refresh() }
    }
}

@available(iOS 15, *)
private struct LegacyAlertDialogCancelAnchor: UIViewRepresentable {
    let focus: LegacyAlertDialogKeyboardFocus

    func makeUIView(context: Context) -> WindowProbe {
        let view = WindowProbe()
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        view.focus = focus
        focus.anchor = view
        return view
    }

    func updateUIView(_ view: WindowProbe, context: Context) {}

    final class WindowProbe: UIView {
        weak var focus: LegacyAlertDialogKeyboardFocus?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            DispatchQueue.main.async { [weak self] in self?.focus?.refresh() }
        }
    }
}

@available(iOS 15, *)
@MainActor
private final class LegacyAlertDialogKeyboardFocus: ObservableObject {
    weak var anchor: UIView?
    @Published private(set) var defaultActionAvailable = false

    var permitsDefaultAction: Bool {
        guard let anchor, let window = anchor.window, window.isKeyWindow else { return false }
        guard let item = UIFocusSystem.focusSystem(for: window)?.focusedItem else { return true }

        // Legacy SwiftUI buttons don't reliably report UIKit focus through FocusState.
        // Compare the actual item's center in the Cancel button's local coordinates.
        let focusedFrame: CGRect
        if let view = item as? UIView {
            guard view.window === window else { return false }
            focusedFrame = anchor.convert(view.bounds, from: view)
        } else if let space = item.parentFocusEnvironment?.focusItemContainer?.coordinateSpace {
            if let view = space as? UIView, view.window !== window { return false }
            focusedFrame = anchor.convert(item.frame, from: space)
        } else {
            return false
        }
        return !focusedFrame.isEmpty &&
            anchor.bounds.contains(CGPoint(x: focusedFrame.midX, y: focusedFrame.midY))
    }

    func refresh() {
        let available = permitsDefaultAction
        if available != defaultActionAvailable { defaultActionAvailable = available }
    }
}
#endif
