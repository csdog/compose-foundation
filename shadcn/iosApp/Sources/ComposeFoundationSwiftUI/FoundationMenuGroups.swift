import SwiftUI
#if os(iOS)
import OSLog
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
    @Environment(\.scenePhase) private var scenePhase
    @State private var popoverAnchorID: String?
    @State private var popoverFocusRecovery: PadPopoverFocusRecovery?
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

    private struct PadPopoverFocusRecovery {
        let focusSystem: UIFocusSystem
        let anchor: String
        let target: String
        var nativeItem: ObjectIdentifier?
        var sawSwiftUIAnchor = false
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
                // Keep the lifecycle observer outside the panel whose identity changes with the group.
                ZStack { panel }
                    .background {
                        FoundationMenuPopoverLifecycle { event, focusSystem in
                            tracePopoverFocus(event.rawValue)
                            guard case .didDisappear = event else { return }
                            armPopoverFocusRecovery(in: focusSystem)
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                    .onDisappear { tracePopoverFocus("SwiftUI onDisappear") }
            }
            .onChange(of: focus) { previous, current in
                tracePopoverFocus("SwiftUI focus changed \(previous ?? "nil") -> \(current ?? "nil")")
                observePopoverFocus(previous: previous, current: current)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIFocusSystem.didUpdateNotification)) {
                observeNativePopoverFocus($0)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIFocusSystem.movementDidFailNotification)) { update in
                guard let recovery = popoverFocusRecovery else { return }
                if let source = update.object as? UIFocusSystem, source !== recovery.focusSystem { return }
                cancelPopoverFocusRecovery("native focus movement failed")
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { cancelPopoverFocusRecovery("scene inactive") }
            }
            .onChange(of: enabledItems.map(\.id)) { _, _ in
                cancelPopoverFocusRecovery("available triggers changed")
            }
            .onDisappear {
                popoverAnchorID = nil
                cancelPopoverFocusRecovery("trigger bar disappeared")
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
    private func armPopoverFocusRecovery(in focusSystem: UIFocusSystem?) {
        // Keep this experiment in the audit app until actual input and focus ordering are verified.
        guard ProcessInfo.processInfo.arguments.contains("--menus-interaction"),
              openID == nil, focus == nil, let focusSystem, let anchor = popoverAnchorID,
              let returnID, returnID != anchor, enabledItems.contains(where: { $0.id == returnID }) else {
            restoreFocus()
            tracePopoverFocus("UIKit restoreFocus returned")
            return
        }
        self.returnID = nil
        popoverFocusRecovery = PadPopoverFocusRecovery(focusSystem: focusSystem, anchor: anchor, target: returnID)
        tracePopoverFocus("UIKit armed diagnostic recovery for first return")
    }

    private func observePopoverFocus(previous: String?, current: String?) {
        guard var recovery = popoverFocusRecovery else { return }
        guard let current else {
            if recovery.sawSwiftUIAnchor { cancelPopoverFocusRecovery("SwiftUI focus left the anchor") }
            return
        }
        guard previous == nil, current == recovery.anchor, !recovery.sawSwiftUIAnchor else {
            cancelPopoverFocusRecovery("SwiftUI focus went elsewhere")
            return
        }
        recovery.sawSwiftUIAnchor = true
        popoverFocusRecovery = recovery
        finishPopoverFocusRecovery()
    }

    private func observeNativePopoverFocus(_ update: Notification) {
        guard var recovery = popoverFocusRecovery else { return }
        let source = update.object as? UIFocusSystem
        guard source == nil || source === recovery.focusSystem else { return }
        let context = update.userInfo?[UIFocusSystem.focusUpdateContextUserInfoKey] as? UIFocusUpdateContext
        let next = context?.nextFocusedItem
        guard source != nil || (next != nil && next === recovery.focusSystem.focusedItem) else { return }
        guard let context, context.focusHeading.isEmpty, let next, recovery.nativeItem == nil else {
            cancelPopoverFocusRecovery("native update was directional, empty, or repeated")
            return
        }
        recovery.nativeItem = ObjectIdentifier(next)
        popoverFocusRecovery = recovery
        tracePopoverFocus("UIKit observed an automatic focus update")
        finishPopoverFocusRecovery()
    }

    private func finishPopoverFocusRecovery() {
        guard let recovery = popoverFocusRecovery, recovery.sawSwiftUIAnchor, let nativeItem = recovery.nativeItem else { return }
        popoverFocusRecovery = nil
        guard openID == nil, focus == recovery.anchor, enabledItems.contains(where: { $0.id == recovery.target }),
              let focusedItem = recovery.focusSystem.focusedItem, ObjectIdentifier(focusedItem) == nativeItem else {
            tracePopoverFocus("Focus changed before diagnostic recovery")
            return
        }
        tracePopoverFocus("Request focus once: \(recovery.anchor) -> \(recovery.target)")
        focus = recovery.target
    }

    private func cancelPopoverFocusRecovery(_ reason: String) {
        guard popoverFocusRecovery != nil else { return }
        tracePopoverFocus("Cancel diagnostic recovery: \(reason)")
        popoverFocusRecovery = nil
    }

    private func tracePopoverFocus(_ event: String) {
        guard ProcessInfo.processInfo.arguments.contains("--menus-interaction") else { return }
        let logger = Logger(subsystem: "com.toutiaoyan.compose.foundation.menu-audit", category: "PopoverLifecycle")
        let group = openID ?? "nil"
        let target = returnID ?? "nil"
        let trigger = focus ?? "nil"
        let anchor = popoverAnchorID ?? "nil"
        let recovery = popoverFocusRecovery?.target ?? "nil"
        logger.notice("\(event, privacy: .public) open=\(group, privacy: .public) target=\(target, privacy: .public) focus=\(trigger, privacy: .public) anchor=\(anchor, privacy: .public) recovery=\(recovery, privacy: .public)")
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
        cancelPopoverFocusRecovery("opening a menu")
        if usesRegularPadPopover, openID == nil {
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
        cancelPopoverFocusRecovery("keyboard input reached the trigger bar")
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
@available(iOS 17, *)
private struct FoundationMenuPopoverLifecycle: UIViewControllerRepresentable {
    enum Event: String {
        case didAppear = "UIKit viewDidAppear"
        case didDisappear = "UIKit viewDidDisappear"
    }

    let onEvent: @MainActor (Event, UIFocusSystem?) -> Void

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.onEvent = onEvent
        return controller
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.onEvent = onEvent
    }

    final class Controller: UIViewController {
        var onEvent: (@MainActor (Event, UIFocusSystem?) -> Void)?
        private weak var focusSystem: UIFocusSystem?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            focusSystem = view.window.flatMap { UIFocusSystem.focusSystem(for: $0) }
                ?? UIFocusSystem.focusSystem(for: self)
            onEvent?(.didAppear, focusSystem)
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            onEvent?(.didDisappear, focusSystem)
        }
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
