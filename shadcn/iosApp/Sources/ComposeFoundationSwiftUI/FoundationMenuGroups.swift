import SwiftUI
#if os(iOS)
import OSLog
import QuartzCore
import UIKit
#endif

public struct FoundationMenuAction: Identifiable {
    public let id: String
    public let title: String
    public let isEnabled: Bool
    let perform: () -> Void

    public init(id: String, title: String, isEnabled: Bool = true, action: @escaping () -> Void) {
        self.id = id
        self.title = title
        self.isEnabled = isEnabled
        self.perform = action
    }
}

public struct FoundationMenuGroup: Identifiable {
    public let id: String
    public let title: String
    public let isEnabled: Bool
    public let actions: [FoundationMenuAction]

    public init(id: String, title: String, isEnabled: Bool = true, actions: [FoundationMenuAction]) {
        self.id = id
        self.title = title
        self.isEnabled = isEnabled
        self.actions = actions
    }
}

public enum FoundationNavigationMenuItem: Identifiable {
    case group(FoundationMenuGroup)
    case link(id: String, title: String, destination: URL, isEnabled: Bool = true)

    public var id: String {
        switch self {
        case .group(let group): group.id
        case .link(let id, _, _, _): id
        }
    }

    var isEnabled: Bool {
        switch self {
        case .group(let group): group.isEnabled
        case .link(_, _, _, let isEnabled): isEnabled
        }
    }

    var group: FoundationMenuGroup? {
        if case .group(let group) = self { return group }
        return nil
    }
}

enum FoundationMenuTriggerStyle {
    case standard, novaMenubar, novaNavigation
}

struct FoundationMenuGroups: View {
    @Environment(\.foundationTheme) private var theme
    let items: [FoundationNavigationMenuItem]
    let spacing: CGFloat
    let novaStyle: FoundationMenuTriggerStyle

    init(groups: [FoundationMenuGroup], spacing: CGFloat, novaStyle: FoundationMenuTriggerStyle = .standard) {
        self.init(items: groups.map { .group($0) }, spacing: spacing, novaStyle: novaStyle)
    }

    init(items: [FoundationNavigationMenuItem], spacing: CGFloat, novaStyle: FoundationMenuTriggerStyle) {
        self.items = items
        self.spacing = spacing
        self.novaStyle = novaStyle
    }

    var body: some View {
        let style = theme.preset == .nova ? novaStyle : .standard
        let triggerSpacing: CGFloat = switch style {
        case .standard: spacing
        case .novaMenubar: 2
        case .novaNavigation: 0
        }
        if #available(iOS 17, macOS 14, *) {
            FoundationKeyboardMenuGroups(items: items, spacing: triggerSpacing, style: style)
        } else {
            HStack(spacing: triggerSpacing) {
                ForEach(items) { item in
                    switch item {
                    case .group(let group):
                        Menu(group.title) {
                            ForEach(group.actions) { action in
                                Button(action.title, action: action.perform).disabled(!action.isEnabled)
                            }
                        }
                        .disabled(!group.isEnabled)
                    case .link(_, let title, let destination, let enabled):
                        FoundationMenuLink(title: title, destination: destination, enabled: enabled, focused: false, style: style)
                    }
                }
            }
        }
    }
}

@available(iOS 17, macOS 14, *)
private struct FoundationKeyboardMenuGroups: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.openURL) private var openURL
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var popoverAnchorID: String?
    @State private var popoverFocusRecovery: FoundationMenuPopoverFocusRecovery?
    #endif
    #if os(macOS)
    @FocusState private var triggersFocused: Bool
    @State private var activeTriggerID: String?
    #else
    @FocusState private var focus: String?
    #endif
    @State private var openID: String?
    @State private var entryActionID: String?
    @State private var returnID: String?

    let items: [FoundationNavigationMenuItem]
    let spacing: CGFloat
    let style: FoundationMenuTriggerStyle

    private var enabledItems: [FoundationNavigationMenuItem] { isEnabled ? items.filter(\.isEnabled) : [] }
    private var openGroup: FoundationMenuGroup? { enabledItems.first { $0.id == openID }?.group }

    #if os(iOS)
    private var usesRegularPadPopover: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && horizontalSizeClass == .regular
    }
    #endif

    #if os(macOS)
    private var activeTrigger: FoundationNavigationMenuItem? {
        enabledItems.first { $0.id == activeTriggerID } ?? enabledItems.first
    }
    #endif

    private var isPresented: Binding<Bool> {
        Binding(get: { openID != nil }, set: { if !$0 { dismiss() } })
    }

    var body: some View {
        #if os(iOS)
        if horizontalSizeClass == .compact {
            triggers.sheet(isPresented: isPresented, onDismiss: restoreFocus) { panel }
        } else {
            popover
        }
        #else
        popover
        #endif
    }

    private var triggers: some View {
        HStack(spacing: spacing) {
            ForEach(items) { item in
                trigger(item)
                #if !os(macOS)
                .focusable(isEnabled && item.isEnabled)
                .focused($focus, equals: item.id)
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end, .return, .space]) {
                    handleTrigger($0, item: item)
                }
                #endif
            }
        }
        #if os(macOS)
        .focusable(!enabledItems.isEmpty)
        .focusEffectDisabled()
        .focused($triggersFocused)
        .defaultFocus($triggersFocused, true, priority: .userInitiated)
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end, .return, .space]) {
            guard let activeTrigger else { return .ignored }
            return handleTrigger($0, item: activeTrigger)
        }
        #else
        .defaultFocus($focus, enabledItems.first?.id, priority: .userInitiated)
        #endif
        .onChange(of: openGroup?.id) { _, visibleID in
            if openID != nil, visibleID == nil { dismiss() }
        }
    }

    @ViewBuilder private func trigger(_ item: FoundationNavigationMenuItem) -> some View {
        switch item {
        case .group(let group):
            FoundationMenuGroupButton(
                title: group.title, enabled: group.isEnabled, focused: triggerIsFocused(group.id),
                style: style, expanded: openID == group.id
            ) {
                open(group)
            }
            .accessibilityValue(openID == group.id ? Text("Expanded") : Text("Collapsed"))
        case .link(let id, let title, let destination, let enabled):
            FoundationMenuLink(
                title: title, destination: destination, enabled: enabled, focused: triggerIsFocused(id), style: style
            )
        }
    }

    private func triggerIsFocused(_ id: String) -> Bool {
        #if os(macOS)
        triggersFocused && activeTrigger?.id == id
        #else
        focus == id
        #endif
    }

    @ViewBuilder private var panel: some View {
        if let group = openGroup {
            FoundationMenuGroupPanel(
                group: group, entryID: entryActionID,
                dismiss: dismiss, moveAcrossTriggers: { key in moveAcrossTriggers(key, from: group.id) }
            )
            #if !os(macOS)
            .id(group.id)
            #endif
        }
    }

    @ViewBuilder private var popover: some View {
        #if os(macOS)
        triggers.modifier(FoundationPopover(isPresented: isPresented, onDismiss: restoreFocus) { panel })
        #else
        if usesRegularPadPopover {
            triggers.popover(isPresented: isPresented) {
                // Keep the dismissal observer alive when moving between presented menu groups.
                ZStack { panel }
                    .background {
                        FoundationMenuPopoverDismissalObserver(didDismiss: restorePadPopoverFocus(in:windowScene:))
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
            }
            .onChange(of: focus) { previous, current in
                MenuPopoverTrace.emit("swiftui-focus", "from=\(previous ?? "nil") to=\(current ?? "nil") open=\(openID ?? "nil") anchor=\(popoverAnchorID ?? "nil") recovery=\(MenuPopoverTrace.identity(popoverFocusRecovery))")
                popoverFocusRecovery?.observeSwiftUIFocus(previous: previous, current: current)
            }
            .onChange(of: enabledItems.map(\.id)) { _, _ in
                popoverFocusRecovery?.cancel(reason: "available-triggers-changed")
            }
            .onDisappear {
                popoverAnchorID = nil
                popoverFocusRecovery?.cancel(reason: "trigger-bar-disappeared")
            }
        } else {
            triggers.popover(isPresented: isPresented) { panel }
                .onChange(of: openID) { previous, current in
                    if previous != nil, current == nil { restoreFocus() }
                }
        }
        #endif
    }

    #if os(iOS)
    private func restorePadPopoverFocus(in focusSystem: UIFocusSystem?, windowScene: UIWindowScene?) {
        MenuPopoverTrace.emit("dismissal", "scene=\(MenuPopoverTrace.identity(windowScene)) activation=\(windowScene?.activationState.rawValue ?? -1) open=\(openID ?? "nil") target=\(returnID ?? "nil") focus=\(focus ?? "nil") anchor=\(popoverAnchorID ?? "nil") system=\(MenuPopoverTrace.identity(focusSystem))")
        guard openID == nil, let returnID else {
            MenuPopoverTrace.emit("dismissal-skipped", "reason=open-or-no-target")
            return
        }
        // A UIKit-hosted menu can receive input while SwiftUI reports a background scene.
        guard let windowScene, windowScene.activationState == .foregroundActive else {
            MenuPopoverTrace.emit("dismissal-skipped", "reason=window-scene-missing-or-inactive")
            self.returnID = nil
            return
        }
        guard let focusSystem, let anchor = popoverAnchorID, returnID != anchor,
              enabledItems.contains(where: { $0.id == returnID }) else {
            MenuPopoverTrace.emit("dismissal-fallback", "reason=missing-system-or-anchor-same-or-unavailable-target")
            restoreFocus()
            return
        }
        self.returnID = nil
        popoverFocusRecovery?.cancel(reason: "replacement")
        guard focus == nil else {
            MenuPopoverTrace.emit("dismissal-skipped", "reason=focus-already-assigned")
            return
        }

        let recovery = FoundationMenuPopoverFocusRecovery(
            focusSystem: focusSystem, windowScene: windowScene, anchor: anchor
        ) { recovery, restoredAnchor in
            MenuPopoverTrace.emit("completion", "recovery=\(MenuPopoverTrace.identity(recovery)) restored=\(restoredAnchor) activeRecovery=\(MenuPopoverTrace.identity(popoverFocusRecovery)) open=\(openID ?? "nil") focus=\(focus ?? "nil") target=\(returnID)")
            guard popoverFocusRecovery === recovery else { return }
            popoverFocusRecovery = nil
            guard restoredAnchor, openID == nil, focus == anchor,
                  enabledItems.contains(where: { $0.id == returnID }) else { return }
            MenuPopoverTrace.emit("set-focus", "recovery=\(MenuPopoverTrace.identity(recovery)) target=\(returnID)")
            focus = returnID
        }
        popoverFocusRecovery = recovery
        MenuPopoverTrace.emit("arm", "recovery=\(MenuPopoverTrace.identity(recovery)) anchor=\(anchor) target=\(returnID)")
        recovery.observeNextUpdate()
    }
    #endif

    private func dismiss() {
        dismiss(returningTo: nil)
    }

    private func dismiss(returningTo id: String?) {
        guard let openID else { return }
        returnID = id ?? openID
        self.openID = nil
    }

    private func restoreFocus() {
        guard openID == nil, let returnID else { return }
        self.returnID = nil
        #if os(macOS)
        activeTriggerID = returnID
        triggersFocused = !enabledItems.isEmpty
        #else
        focus = enabledItems.first { $0.id == returnID }?.id ?? enabledItems.first?.id
        #endif
    }

    private func open(_ group: FoundationMenuGroup, atEnd: Bool = false) {
        guard isEnabled, group.isEnabled else { return }
        #if os(macOS)
        activeTriggerID = group.id
        #else
        if usesRegularPadPopover, openID == nil {
            popoverFocusRecovery?.cancel(reason: "menu-opened")
            popoverAnchorID = group.id
        }
        #endif
        returnID = nil
        let enabled = group.actions.filter(\.isEnabled)
        entryActionID = (atEnd ? enabled.last : enabled.first)?.id
        openID = group.id
    }

    private func handleTrigger(_ press: KeyPress, item: FoundationNavigationMenuItem) -> KeyPress.Result {
        guard isEnabled, item.isEnabled, menuAccepts(press) else { return .ignored }
        #if os(iOS)
        popoverFocusRecovery?.cancel(reason: "trigger-key")
        #endif
        switch press.key {
        case .leftArrow, .rightArrow, .home, .end:
            if let target = menuDestination(press.key, from: item.id, within: enabledItems.map(\.id), layoutDirection: layoutDirection) {
                #if os(macOS)
                activeTriggerID = target
                #else
                focus = target
                #endif
            }
        case .upArrow, .downArrow, .return, .space:
            switch item {
            case .group(let group):
                if press.phase == .down { open(group, atEnd: press.key == .upArrow) }
            case .link(_, _, let destination, _):
                // Consume vertical arrows and Space so they stay within the trigger bar.
                if press.key == .return, press.phase == .down { openURL(destination) }
            }
        default: return .ignored
        }
        return .handled
    }

    private func moveAcrossTriggers(_ key: KeyEquivalent, from id: String) {
        let candidates = enabledItems
        guard let target = menuDestination(key, from: id, within: candidates.map(\.id), layoutDirection: layoutDirection),
              let next = candidates.first(where: { $0.id == target }) else { return }
        switch next {
        case .group(let group): open(group)
        case .link: dismiss(returningTo: target)
        }
    }
}

#if os(iOS)
private enum MenuPopoverTrace {
    private static let logger = Logger(subsystem: "com.toutiaoyan.compose.foundation.menu-audit", category: "PopoverLifecycle")

    static func emit(_ event: String, _ details: String) {
        guard ProcessInfo.processInfo.arguments.contains("--menus-interaction") else { return }
        logger.notice("event=\(event, privacy: .public) \(details, privacy: .public)")
    }

    static func identity(_ value: AnyObject?) -> String {
        value.map { String(describing: ObjectIdentifier($0)) } ?? "nil"
    }
}

@available(iOS 17, *)
private struct FoundationMenuPopoverDismissalObserver: UIViewControllerRepresentable {
    let didDismiss: @MainActor (UIFocusSystem?, UIWindowScene?) -> Void

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.didDismiss = didDismiss
        return controller
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.didDismiss = didDismiss
    }

    final class Controller: UIViewController {
        var didDismiss: (@MainActor (UIFocusSystem?, UIWindowScene?) -> Void)?
        private weak var focusSystem: UIFocusSystem?
        private weak var presentationScene: UIWindowScene?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            let window = view.window
            presentationScene = window?.windowScene
            focusSystem = window.flatMap { UIFocusSystem.focusSystem(for: $0) }
                ?? UIFocusSystem.focusSystem(for: self)
            MenuPopoverTrace.emit("uikit-appear", "system=\(MenuPopoverTrace.identity(focusSystem)) window=\(MenuPopoverTrace.identity(window)) scene=\(MenuPopoverTrace.identity(presentationScene)) activation=\(presentationScene?.activationState.rawValue ?? -1)")
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            // The popover can be detached by this point. Use its last presentation scene.
            let attachedScene = view.window?.windowScene
            let matchesPresentation = attachedScene == nil || attachedScene === presentationScene
            let dismissalScene = matchesPresentation ? presentationScene : nil
            MenuPopoverTrace.emit("uikit-disappear", "system=\(MenuPopoverTrace.identity(focusSystem)) window=\(MenuPopoverTrace.identity(view.window)) attachedScene=\(MenuPopoverTrace.identity(attachedScene)) presentationScene=\(MenuPopoverTrace.identity(presentationScene)) matchesPresentation=\(matchesPresentation) activation=\(dismissalScene?.activationState.rawValue ?? -1)")
            didDismiss?(focusSystem, dismissalScene)
        }
    }
}

@available(iOS 17, *)
@MainActor
private final class FoundationMenuPopoverFocusRecovery: NSObject {
    private weak var focusSystem: UIFocusSystem?
    private weak var windowScene: UIWindowScene?
    private let anchor: String
    private var automaticFocusItem: ObjectIdentifier?
    private var sawAnchor = false
    private var displayLink: CADisplayLink?
    // Allow UIKit to restore focus and SwiftUI to publish it across render passes, including at 120 Hz.
    // This only expires a request. The actual focus events are what allow it to complete.
    private var remainingFrames = 8
    private var completion: (@MainActor (FoundationMenuPopoverFocusRecovery, Bool) -> Void)?

    init(
        focusSystem: UIFocusSystem, windowScene: UIWindowScene, anchor: String,
        completion: @escaping @MainActor (FoundationMenuPopoverFocusRecovery, Bool) -> Void
    ) {
        self.focusSystem = focusSystem
        self.windowScene = windowScene
        self.anchor = anchor
        self.completion = completion
        super.init()
    }

    func observeNextUpdate() {
        guard let windowScene else {
            cancel(reason: "window-scene-deallocated")
            return
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(focusDidUpdate(_:)), name: UIFocusSystem.didUpdateNotification, object: nil)
        center.addObserver(self, selector: #selector(focusMovementDidFail(_:)), name: UIFocusSystem.movementDidFailNotification, object: nil)
        center.addObserver(self, selector: #selector(sceneWillDeactivate(_:)), name: UIScene.willDeactivateNotification, object: windowScene)
        let link = CADisplayLink(target: self, selector: #selector(checkExpiry(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
        trace("observers-installed", "frames=\(remainingFrames) scene=\(MenuPopoverTrace.identity(windowScene))")
    }

    func observeSwiftUIFocus(previous: String?, current: String?) {
        guard let current else {
            if sawAnchor { cancel(reason: "swiftui-left-anchor") }
            return
        }
        guard previous == nil, current == anchor, !sawAnchor else {
            cancel(reason: "swiftui-other-or-repeated-focus")
            return
        }
        sawAnchor = true
        trace("saw-anchor", "anchor=\(anchor)")
        finishIfReady()
    }

    func cancel(reason: String) {
        trace("cancel", "reason=\(reason) frames=\(remainingFrames)")
        finish(restoredAnchor: false)
    }

    @objc private func focusDidUpdate(_ notification: Notification) {
        guard let focusSystem else {
            cancel(reason: "focus-system-deallocated")
            return
        }
        let system = notification.object as? UIFocusSystem
        let context = notification.userInfo?[UIFocusSystem.focusUpdateContextUserInfoKey] as? UIFocusUpdateContext
        let next = context?.nextFocusedItem
        trace("native-update", "source=\(MenuPopoverTrace.identity(system)) owner=\(MenuPopoverTrace.identity(focusSystem)) heading=\(context?.focusHeading.rawValue.description ?? "nil") next=\(MenuPopoverTrace.identity(next)) current=\(MenuPopoverTrace.identity(focusSystem.focusedItem)) frames=\(remainingFrames)")
        guard system == nil || system === focusSystem else {
            trace("native-update-ignored", "reason=other-system")
            return
        }
        guard system != nil || (next != nil && next === focusSystem.focusedItem) else {
            trace("native-update-ignored", "reason=unknown-system")
            return
        }
        guard let context, context.focusHeading.isEmpty, let next, automaticFocusItem == nil else {
            cancel(reason: "native-directional-empty-or-repeated")
            return
        }
        automaticFocusItem = ObjectIdentifier(next)
        trace("saw-automatic", "item=\(MenuPopoverTrace.identity(next))")
        finishIfReady()
    }

    @objc private func focusMovementDidFail(_ notification: Notification) {
        if let system = notification.object as? UIFocusSystem, system !== focusSystem { return }
        cancel(reason: "native-movement-failed")
    }

    @objc private func sceneWillDeactivate(_: Notification) {
        cancel(reason: "window-scene-deactivating")
    }

    @objc private func checkExpiry(_ link: CADisplayLink) {
        if remainingFrames == 8 {
            trace("first-frame", "timestamp=\(link.timestamp) target=\(link.targetTimestamp)")
        }
        remainingFrames -= 1
        if remainingFrames == 0 {
            trace("expired", "timestamp=\(link.timestamp) target=\(link.targetTimestamp) sawAnchor=\(sawAnchor) sawNative=\(automaticFocusItem != nil)")
            cancel(reason: "render-frame-expiry")
        }
    }

    private func finishIfReady() {
        guard sawAnchor, let automaticFocusItem else { return }
        guard windowScene?.activationState == .foregroundActive else {
            cancel(reason: "window-scene-missing-or-inactive")
            return
        }
        let currentItem = focusSystem?.focusedItem.map { ObjectIdentifier($0) }
        trace("matched", "currentMatches=\(automaticFocusItem == currentItem)")
        finish(restoredAnchor: automaticFocusItem == currentItem)
    }

    private func finish(restoredAnchor: Bool) {
        guard let completion else { return }
        self.completion = nil
        NotificationCenter.default.removeObserver(self)
        displayLink?.invalidate()
        displayLink = nil
        completion(self, restoredAnchor)
    }

    private func trace(_ event: String, _ details: String) {
        MenuPopoverTrace.emit(event, "recovery=\(MenuPopoverTrace.identity(self)) \(details)")
    }
}
#endif

@available(iOS 17, macOS 14, *)
private struct FoundationMenuGroupPanel: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.foundationTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    #if os(macOS)
    // Retain the same focus owner when the popover replaces the visible menu group.
    @FocusState private var panelFocused: Bool
    @State private var activeActionID: String?
    #else
    @FocusState private var focus: String?
    #endif

    let group: FoundationMenuGroup
    let entryID: String?
    let dismiss: () -> Void
    let moveAcrossTriggers: (KeyEquivalent) -> Void

    var body: some View {
        let palette = theme.palette(for: colorScheme)
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(group.actions) { action in
                        FoundationMenuGroupButton(
                            title: action.title, enabled: action.isEnabled, focused: highlightedActionID == action.id, fillsWidth: true
                        ) {
                            activate(action)
                        }
                        #if os(macOS)
                        .id(action.id)
                        #else
                        .focusable(action.isEnabled)
                        .focused($focus, equals: action.id)
                        .id(action.id)
                        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end, .return, .space, .escape]) {
                            handle($0, action: action, scroll: scroll)
                        }
                        #endif
                    }
                }
            }
            .frame(minWidth: 156, maxWidth: 280, maxHeight: 314)
            .fixedSize(horizontal: false, vertical: true)
            #if os(macOS)
            .focusable()
            .focusEffectDisabled()
            .focused($panelFocused)
            .defaultFocus($panelFocused, true)
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end, .return, .space, .escape]) {
                handle($0, action: nil, scroll: scroll)
            }
            .task(id: group.id) {
                activeActionID = entryID
                if let entryID { scroll.scrollTo(entryID) }
                panelFocused = true
            }
            #else
            .onChange(of: focus) { _, target in
                if let target { scroll.scrollTo(target) }
            }
            #endif
        }
        .padding(5)
        .background(palette.card)
        #if !os(macOS)
        .defaultFocus($focus, entryID)
        .task(id: group.id) {
            await Task.yield()
            guard !Task.isCancelled else { return }
            focus = entryID
        }
        #endif
        .accessibilityAction(.escape, dismiss)
    }

    private var highlightedActionID: String? {
        #if os(macOS)
        let intended = activeActionID ?? entryID
        return group.actions.first { $0.id == intended && $0.isEnabled }?.id
            ?? group.actions.first(where: \.isEnabled)?.id
        #else
        focus
        #endif
    }

    private func activate(_ action: FoundationMenuAction) {
        guard isEnabled, action.isEnabled else { return }
        dismiss()
        action.perform()
    }

    private func handle(_ press: KeyPress, action: FoundationMenuAction?, scroll: ScrollViewProxy) -> KeyPress.Result {
        guard isEnabled, menuAccepts(press) else { return .ignored }
        let enabled = group.actions.filter(\.isEnabled)
        let active = enabled.first { $0.id == highlightedActionID } ?? action ?? enabled.first
        switch press.key {
        case .escape: dismiss()
        case .return, .space:
            if press.phase == .down, let active { activate(active) }
        case .upArrow, .downArrow, .home, .end:
            if let active,
               let target = menuDestination(press.key, from: active.id, within: enabled.map(\.id), layoutDirection: .leftToRight) {
                #if os(macOS)
                activeActionID = target
                scroll.scrollTo(target)
                #else
                focus = target
                #endif
            }
        case .leftArrow, .rightArrow:
            moveAcrossTriggers(press.key)
        default: return .ignored
        }
        return .handled
    }
}

private struct FoundationMenuGroupButton: View {
    let title: String
    let enabled: Bool
    let focused: Bool
    var fillsWidth = false
    var style: FoundationMenuTriggerStyle = .standard
    var expanded = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            FoundationMenuTriggerLabel(
                title: title, enabled: enabled, focused: focused, style: style, fillsWidth: fillsWidth,
                showsChevron: style == .novaNavigation, expanded: expanded
            )
        }
        .buttonStyle(PlainButtonStyle())
        .disabled(!enabled)
    }
}

private struct FoundationMenuLink: View {
    let title: String
    let destination: URL
    let enabled: Bool
    let focused: Bool
    let style: FoundationMenuTriggerStyle

    var body: some View {
        Link(destination: destination) {
            FoundationMenuTriggerLabel(title: title, enabled: enabled, focused: focused, style: style)
        }
        .buttonStyle(PlainButtonStyle())
        .disabled(!enabled)
    }
}

private struct FoundationMenuTriggerLabel: View {
    @Environment(\.isEnabled) private var ancestorEnabled
    @Environment(\.foundationTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @State private var hovered = false

    let title: String
    let enabled: Bool
    let focused: Bool
    let style: FoundationMenuTriggerStyle
    var fillsWidth = false
    var showsChevron = false
    var expanded = false

    var body: some View {
        let palette = theme.palette(for: colorScheme)
        let shape = RoundedRectangle(cornerRadius: style == .novaMenubar ? max(0, theme.cornerRadius - 6) : theme.cornerRadius)
        #if os(macOS)
        let hitHeight: CGFloat = switch style {
        case .standard: 44
        case .novaMenubar: 26
        case .novaNavigation: 36
        }
        #else
        let hitHeight: CGFloat = 44
        #endif
        let available = ancestorEnabled && enabled
        let activeFill: Color = if style != .standard, available, hovered || (style == .novaNavigation && focused) {
            palette.secondary
        } else if style != .standard, available, expanded {
            palette.secondary.opacity(style == .novaNavigation ? 0.5 : 1)
        } else {
            .clear
        }
        HStack(spacing: 4) {
            Text(title)
            if showsChevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .medium))
                    .frame(width: 12, height: 12)
                    .rotationEffect(.degrees(expanded ? 180 : 0))
                    .offset(y: 1)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, style == .novaMenubar ? 6 : 10)
        .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: hitHeight, alignment: .leading)
        .foregroundColor(enabled ? palette.foreground : palette.mutedForeground)
        .background(shape.fill(activeFill))
        .overlay(shape.strokeBorder(focused ? palette.ring : .clear, lineWidth: 2).allowsHitTesting(false))
        .contentShape(Rectangle())
        .onHover { hovered = style != .standard && $0 }
    }
}

@available(iOS 17, macOS 14, *)
private func menuDestination(
    _ key: KeyEquivalent, from current: String, within ids: [String], layoutDirection: LayoutDirection
) -> String? {
    guard let index = ids.firstIndex(of: current) else { return nil }
    switch key {
    case .home: return ids.first
    case .end: return ids.last
    default:
        let forward = key == .downArrow || key == (layoutDirection == .rightToLeft ? .leftArrow : .rightArrow)
        return ids[(index + (forward ? 1 : -1) + ids.count) % ids.count]
    }
}

@available(iOS 17, macOS 14, *)
private func menuAccepts(_ press: KeyPress) -> Bool {
    press.modifiers.intersection([.command, .control, .option, .shift]).isEmpty
}
