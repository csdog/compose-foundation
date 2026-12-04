import SwiftUI
#if os(iOS)
import QuartzCore
import UIKit
#endif

#if os(iOS) && MENU_COMPACT_TRACE
enum CompactMenuKeyTrace {
    static let isEnabled = ProcessInfo.processInfo.arguments.contains("--menus-compact-routing-trace")
        && ProcessInfo.processInfo.arguments.contains("--menus-interaction")

    static func record(_ message: @autoclosure () -> String) {
        guard isEnabled else { return }
        let uptime = ProcessInfo.processInfo.systemUptime
        FileHandle.standardOutput.write(Data("MENU ROUTE \(uptime) \(message())\n".utf8))
    }
}
#endif

public struct MenuAction: Identifiable {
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

public struct MenuGroup: Identifiable {
    public let id: String
    public let title: String
    public let isEnabled: Bool
    public let actions: [MenuAction]

    public init(id: String, title: String, isEnabled: Bool = true, actions: [MenuAction]) {
        self.id = id
        self.title = title
        self.isEnabled = isEnabled
        self.actions = actions
    }
}

public enum NavigationMenuItem: Identifiable {
    case group(MenuGroup)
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

    var group: MenuGroup? {
        if case .group(let group) = self { return group }
        return nil
    }
}

enum FoundationMenuTriggerStyle {
    case standard, novaMenubar, novaNavigation
}

struct FoundationMenuGroups: View {
    @Environment(\.shadcnTheme) private var theme
    let items: [NavigationMenuItem]
    let spacing: CGFloat
    let novaStyle: FoundationMenuTriggerStyle

    init(groups: [MenuGroup], spacing: CGFloat, novaStyle: FoundationMenuTriggerStyle = .standard) {
        self.init(items: groups.map { .group($0) }, spacing: spacing, novaStyle: novaStyle)
    }

    init(items: [NavigationMenuItem], spacing: CGFloat, novaStyle: FoundationMenuTriggerStyle) {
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
    @State private var popoverAnchorIdentity: (system: ObjectIdentifier, item: ObjectIdentifier)?
    @State private var triggerHost = FoundationMenuTriggerHost()
    @State private var popoverFocusRecovery: FoundationMenuPopoverFocusRecovery?
    #if MENU_COMPACT_TRACE
    @Environment(\.foundationCompactNavigationAdaptive) private var compactNavigationAdaptive
    @Environment(\.displayScale) private var displayScale
    @Environment(\.scenePhase) private var scenePhase
    @State private var adaptiveViewport: CGFloat = 0
    @State private var adaptiveRowWidth: CGFloat = 0
    @State private var adaptiveFits = false
    @State private var adaptiveReturnFocus: String?
    #endif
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

    let items: [NavigationMenuItem]
    let spacing: CGFloat
    let style: FoundationMenuTriggerStyle

    private var enabledItems: [NavigationMenuItem] { isEnabled ? items.filter(\.isEnabled) : [] }
    private var openGroup: MenuGroup? { enabledItems.first { $0.id == openID }?.group }

    #if os(iOS)
    private var usesRegularPadPopover: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && horizontalSizeClass == .regular
    }
    #endif

    #if os(macOS)
    private var activeTrigger: NavigationMenuItem? {
        enabledItems.first { $0.id == activeTriggerID } ?? enabledItems.first
    }
    #endif

    private var isPresented: Binding<Bool> {
        Binding(get: { openID != nil }, set: { if !$0 { dismiss() } })
    }

    var body: some View {
        #if os(iOS)
        if horizontalSizeClass == .compact {
            #if MENU_COMPACT_TRACE
            if compactNavigationAdaptive {
                adaptiveTriggers.sheet(isPresented: isPresented, onDismiss: restoreFocus) { panel }
            } else {
                triggers.sheet(isPresented: isPresented, onDismiss: restoreFocus) { panel }
            }
            #else
            triggers.sheet(isPresented: isPresented, onDismiss: restoreFocus) { panel }
            #endif
        } else {
            popover
        }
        #else
        popover
        #endif
    }

    #if os(iOS) && MENU_COMPACT_TRACE
    private var adaptiveTriggers: some View {
        Group {
            if adaptiveFits {
                measuredNavigationRow
            } else {
                ScrollViewReader { scroll in
                    ScrollView(.horizontal, showsIndicators: false) { measuredNavigationRow }
                        .onChange(of: focus) { _, target in
                            guard openID == nil, let target,
                                  enabledItems.contains(where: { $0.id == target }) else { return }
                            scroll.scrollTo(target)
                        }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            adaptiveViewport = width
            updateAdaptiveNavigationLayout(viewport: width, row: adaptiveRowWidth)
        }
        .task(id: adaptiveFits) {
            guard let target = adaptiveReturnFocus else { return }
            await Task.yield()
            guard !Task.isCancelled, adaptiveReturnFocus == target else { return }
            adaptiveReturnFocus = nil
            guard scenePhase == .active, openID == nil, returnID == nil,
                  focus == nil || focus == target, enabledItems.contains(where: { $0.id == target }) else { return }
            focus = target
        }
    }

    private var measuredNavigationRow: some View {
        triggers
            .padding(.horizontal, style == .novaNavigation ? 0 : 8)
            .fixedSize(horizontal: true, vertical: false)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                adaptiveRowWidth = width
                updateAdaptiveNavigationLayout(viewport: adaptiveViewport, row: width)
            }
    }

    private func updateAdaptiveNavigationLayout(viewport: CGFloat, row: CGFloat) {
        guard viewport > 0, row > 0 else { return }
        let fits = (row * displayScale).rounded(.up) <= (viewport * displayScale).rounded(.down)
        CompactMenuKeyTrace.record("navigation adaptive geometry viewport=\(viewport) row=\(row) fits=\(fits)")
        guard fits != adaptiveFits else { return }
        adaptiveReturnFocus = scenePhase == .active && openID == nil && returnID == nil ? focus : nil
        adaptiveFits = fits
    }
    #endif

    #if os(iOS) && MENU_COMPACT_TRACE
    #if os(iOS)
    private var triggerEntryID: String? {
        #if MENU_COMPACT_TRACE
        if compactNavigationAdaptive, let adaptiveReturnFocus,
           enabledItems.contains(where: { $0.id == adaptiveReturnFocus }) {
            return adaptiveReturnFocus
        }
        #endif
        return enabledItems.first?.id
    }
    #endif

    private var triggers: some View {
        triggerRow
            .onChange(of: openGroup?.id) { _, visibleID in
                if openID != nil, visibleID == nil { dismiss() }
            }
            #if os(iOS) && MENU_COMPACT_TRACE
            .onChange(of: focus, initial: true) { previous, current in
                CompactMenuKeyTrace.record("trigger focus \(String(describing: previous))->\(String(describing: current))")
            }
            .onChange(of: openID) { previous, current in
                CompactMenuKeyTrace.record("group \(String(describing: previous))->\(String(describing: current))")
            }
            #endif
    }

    @ViewBuilder private var triggerRow: some View {
        #if os(iOS) && MENU_COMPACT_TRACE
        if CompactMenuKeyTrace.isEnabled && UIDevice.current.userInterfaceIdiom == .phone
            && horizontalSizeClass == .compact
            && ProcessInfo.processInfo.arguments.contains("--menus-compact-native-triggers") {
            HStack(spacing: spacing) {
                ForEach(items) { item in trigger(item) }
            }
            .onAppear { CompactMenuKeyTrace.record("compact native trigger row") }
        } else {
            keyboardTriggerRow
        }
        #else
        keyboardTriggerRow
        #endif
    }

    private var keyboardTriggerRow: some View {
        HStack(spacing: spacing) {
            ForEach(items) { item in
                trigger(item)
                #if !os(macOS)
                .focusable(isEnabled && item.isEnabled)
                .focused($focus, equals: item.id)
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end, .return, .space]) {
                    handleTrigger($0, item: item)
                }
                .id(item.id)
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
        .defaultFocus($focus, triggerEntryID, priority: .userInitiated)
        #endif
    }

    #else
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

    #endif

    @ViewBuilder private func trigger(_ item: NavigationMenuItem) -> some View {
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
        triggers.modifier(Popover(isPresented: isPresented, onDismiss: restoreFocus) { panel })
        #else
        if usesRegularPadPopover {
            triggers.background {
                FoundationMenuTriggerHostReader(host: triggerHost)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .popover(isPresented: isPresented) {
                // Keep the dismissal observer alive when moving between presented menu groups.
                ZStack { panel }
                    .background {
                        FoundationMenuPopoverDismissalObserver(didDismiss: restorePadPopoverFocus(in:windowScene:))
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
            }
            .onChange(of: focus) { previous, current in
                popoverFocusRecovery?.observeSwiftUIFocus(previous: previous, current: current)
            }
            .onChange(of: enabledItems.map(\.id)) { _, _ in
                popoverFocusRecovery?.cancel()
            }
            .onDisappear {
                popoverAnchorID = nil
                popoverAnchorIdentity = nil
                popoverFocusRecovery?.cancel()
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
        guard openID == nil, let returnID else { return }
        // A UIKit-hosted menu can receive input while SwiftUI reports a background scene.
        guard let windowScene, windowScene.activationState == .foregroundActive else {
            self.returnID = nil
            return
        }
        guard let focusSystem, let anchor = popoverAnchorID, returnID != anchor,
              enabledItems.contains(where: { $0.id == returnID }) else {
            restoreFocus()
            return
        }
        self.returnID = nil
        popoverFocusRecovery?.cancel()
        let knownAnchorItem = popoverAnchorIdentity.flatMap { identity in
            identity.system == ObjectIdentifier(focusSystem) ? identity.item : nil
        }
        let anchorAlreadyFocused = focus == anchor && knownAnchorItem.map { anchorItem in
            focusSystem.focusedItem.map { ObjectIdentifier($0) } == anchorItem
        } == true
        guard focus == nil || anchorAlreadyFocused else { return }

        let recovery = FoundationMenuPopoverFocusRecovery(
            focusSystem: focusSystem, windowScene: windowScene, anchor: anchor, knownAnchorItem: knownAnchorItem
        ) { recovery, restoredAnchor in
            guard popoverFocusRecovery === recovery else { return }
            popoverFocusRecovery = nil
            guard restoredAnchor, openID == nil, focus == anchor,
                  enabledItems.contains(where: { $0.id == returnID }) else { return }
            focus = returnID
        }
        popoverFocusRecovery = recovery
        recovery.observeNextUpdate(anchorAlreadyFocused: anchorAlreadyFocused)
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
        #if os(iOS) && MENU_COMPACT_TRACE
        CompactMenuKeyTrace.record("restore trigger=\(returnID) before=\(String(describing: focus))")
        #endif
        self.returnID = nil
        #if os(macOS)
        activeTriggerID = returnID
        triggersFocused = !enabledItems.isEmpty
        #else
        focus = enabledItems.first { $0.id == returnID }?.id ?? enabledItems.first?.id
        #endif
    }

    private func open(_ group: MenuGroup, atEnd: Bool = false, fromKeyboard: Bool = false) {
        guard isEnabled, group.isEnabled else { return }
        #if os(iOS) && MENU_COMPACT_TRACE
        CompactMenuKeyTrace.record("open group=\(group.id) triggerKey=\(fromKeyboard) before=\(String(describing: openID))")
        #endif
        #if os(macOS)
        activeTriggerID = group.id
        #else
        if usesRegularPadPopover, openID == nil {
            popoverFocusRecovery?.cancel()
            popoverAnchorID = group.id
            popoverAnchorIdentity = nil
            // This key is delivered to the focused trigger before presenting the popover.
            if fromKeyboard, focus == group.id, let window = triggerHost.window,
               let focusSystem = UIFocusSystem.focusSystem(for: window), let item = focusSystem.focusedItem {
                popoverAnchorIdentity = (ObjectIdentifier(focusSystem), ObjectIdentifier(item))
            }
        }
        #endif
        returnID = nil
        let enabled = group.actions.filter(\.isEnabled)
        entryActionID = (atEnd ? enabled.last : enabled.first)?.id
        openID = group.id
    }

    private func handleTrigger(_ press: KeyPress, item: NavigationMenuItem) -> KeyPress.Result {
        #if os(iOS) && MENU_COMPACT_TRACE
        CompactMenuKeyTrace.record("trigger key=\(press.key) phase=\(press.phase) item=\(item.id) focus=\(String(describing: focus))")
        #endif
        guard isEnabled, item.isEnabled, menuAccepts(press) else { return .ignored }
        #if os(iOS)
        popoverFocusRecovery?.cancel()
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
                if press.phase == .down { open(group, atEnd: press.key == .upArrow, fromKeyboard: true) }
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
        #if os(iOS) && MENU_COMPACT_TRACE
        CompactMenuKeyTrace.record("move across groups key=\(key) from=\(id) to=\(target)")
        #endif
        switch next {
        case .group(let group): open(group)
        case .link: dismiss(returningTo: target)
        }
    }
}

#if os(iOS)
@MainActor
private final class FoundationMenuTriggerHost {
    weak var window: UIWindow?
}

private struct FoundationMenuTriggerHostReader: UIViewRepresentable {
    let host: FoundationMenuTriggerHost

    func makeUIView(context: Context) -> Observer {
        let view = Observer()
        view.host = host
        return view
    }

    func updateUIView(_ view: Observer, context: Context) {}

    final class Observer: UIView {
        weak var host: FoundationMenuTriggerHost?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            host?.window = window
        }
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
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            // The popover can be detached by this point. Use its last presentation scene.
            let attachedScene = view.window?.windowScene
            let matchesPresentation = attachedScene == nil || attachedScene === presentationScene
            didDismiss?(focusSystem, matchesPresentation ? presentationScene : nil)
        }
    }
}

@available(iOS 17, *)
@MainActor
private final class FoundationMenuPopoverFocusRecovery: NSObject {
    private weak var focusSystem: UIFocusSystem?
    private weak var windowScene: UIWindowScene?
    private let anchor: String
    private let knownAnchorItem: ObjectIdentifier?
    private var automaticFocusItem: ObjectIdentifier?
    private var sawAnchor = false
    private var displayLink: CADisplayLink?
    // Allow UIKit to restore focus and SwiftUI to publish it across render passes, including at 120 Hz.
    // This only expires a request. The actual focus events are what allow it to complete.
    private var remainingFrames = 8
    private var completion: (@MainActor (FoundationMenuPopoverFocusRecovery, Bool) -> Void)?

    init(
        focusSystem: UIFocusSystem, windowScene: UIWindowScene, anchor: String, knownAnchorItem: ObjectIdentifier?,
        completion: @escaping @MainActor (FoundationMenuPopoverFocusRecovery, Bool) -> Void
    ) {
        self.focusSystem = focusSystem
        self.windowScene = windowScene
        self.anchor = anchor
        self.knownAnchorItem = knownAnchorItem
        self.completion = completion
        super.init()
    }

    func observeNextUpdate(anchorAlreadyFocused: Bool) {
        guard let windowScene else {
            cancel()
            return
        }
        sawAnchor = anchorAlreadyFocused
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(focusDidUpdate(_:)), name: UIFocusSystem.didUpdateNotification, object: nil)
        center.addObserver(self, selector: #selector(focusMovementDidFail(_:)), name: UIFocusSystem.movementDidFailNotification, object: nil)
        center.addObserver(self, selector: #selector(sceneWillDeactivate(_:)), name: UIScene.willDeactivateNotification, object: windowScene)
        let link = CADisplayLink(target: self, selector: #selector(checkExpiry(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
        if sawAnchor {
            DispatchQueue.main.async { [weak self] in self?.finishIfReady() }
        }
    }

    func observeSwiftUIFocus(previous: String?, current: String?) {
        guard let current else {
            if sawAnchor { cancel() }
            return
        }
        guard previous == nil, current == anchor else {
            cancel()
            return
        }
        sawAnchor = true
        finishIfReady()
    }

    func cancel() { finish(restoredAnchor: false) }

    @objc private func focusDidUpdate(_ notification: Notification) {
        guard let focusSystem else {
            cancel()
            return
        }
        let system = notification.object as? UIFocusSystem
        guard system == nil || system === focusSystem else { return }
        let context = notification.userInfo?[UIFocusSystem.focusUpdateContextUserInfoKey] as? UIFocusUpdateContext
        let next = context?.nextFocusedItem
        guard system != nil || (next != nil && next === focusSystem.focusedItem) else { return }
        guard let context, context.focusHeading.isEmpty else {
            cancel()
            return
        }
        guard let next else {
            if knownAnchorItem == nil || sawAnchor || automaticFocusItem != nil { cancel() }
            return
        }
        let item = ObjectIdentifier(next)
        if let expected = knownAnchorItem ?? automaticFocusItem, expected != item {
            cancel()
            return
        }
        automaticFocusItem = item
        finishIfReady()
    }

    @objc private func focusMovementDidFail(_ notification: Notification) {
        if let system = notification.object as? UIFocusSystem, system !== focusSystem { return }
        cancel()
    }

    @objc private func sceneWillDeactivate(_: Notification) {
        cancel()
    }

    @objc private func checkExpiry(_: CADisplayLink) {
        remainingFrames -= 1
        if remainingFrames == 0 { cancel() }
    }

    private func finishIfReady() {
        guard sawAnchor else { return }
        guard windowScene?.activationState == .foregroundActive else {
            cancel()
            return
        }
        let currentItem = focusSystem?.focusedItem.map { ObjectIdentifier($0) }
        if let automaticFocusItem {
            finish(restoredAnchor: automaticFocusItem == currentItem)
        } else if let knownAnchorItem, knownAnchorItem == currentItem {
            // UIKit may have restored the anchor before viewDidDisappear installed the observer.
            finish(restoredAnchor: true)
        }
    }

    private func finish(restoredAnchor: Bool) {
        guard let completion else { return }
        self.completion = nil
        NotificationCenter.default.removeObserver(self)
        displayLink?.invalidate()
        displayLink = nil
        completion(self, restoredAnchor)
    }
}
#endif

@available(iOS 17, macOS 14, *)
private struct FoundationMenuGroupPanel: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    #if os(macOS)
    // The popover reuses its focus surface, but each visible group needs its own focus target.
    @FocusState private var focusedGroup: String?
    @State private var activeActionID: String?
    #else
    private enum PanelFocus: Hashable {
        case action(String), panel
    }

    private struct FocusScope: Hashable {
        let groupID: String
        let hasEnabledActions: Bool
    }

    @FocusState private var focus: PanelFocus?
    #endif

    let group: MenuGroup
    let entryID: String?
    let dismiss: () -> Void
    let moveAcrossTriggers: (KeyEquivalent) -> Void

    #if os(iOS)
    private var enabledEntryID: String? {
        let enabled = group.actions.filter(\.isEnabled)
        return enabled.first { $0.id == entryID }?.id ?? enabled.first?.id
    }
    #endif

    var body: some View {
        let palette = theme.palette(for: colorScheme)
        ScrollViewReader { scroll in
            let scrollView = ScrollView {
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
                        .focused($focus, equals: .action(action.id))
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
            scrollView.focusable()
            .focusEffectDisabled()
            .focused($focusedGroup, equals: group.id)
            .defaultFocus($focusedGroup, group.id)
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end, .return, .space, .escape]) {
                handle($0, action: nil, scroll: scroll)
            }
            .task(id: group.id) {
                activeActionID = entryID
                if let entryID { scroll.scrollTo(entryID) }
                focusedGroup = group.id
            }
            #else
            if enabledEntryID != nil {
                scrollView.onChange(of: focus) { previous, target in
                    #if os(iOS) && MENU_COMPACT_TRACE
                    CompactMenuKeyTrace.record("panel focus group=\(group.id) \(String(describing: previous))->\(String(describing: target))")
                    #endif
                    if case .action(let id) = target { scroll.scrollTo(id) }
                }
            } else {
                // The existing action rows cannot receive Escape or a horizontal move in this group.
                Group {
                    if group.actions.isEmpty {
                        Rectangle()
                            .fill(palette.card)
                            .frame(width: 156, height: 44)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text("\(group.title) menu"))
                    } else {
                        scrollView
                            .frame(minHeight: 44)
                            .accessibilityElement(children: .contain)
                            .accessibilityLabel(Text("\(group.title) menu"))
                    }
                }
                .focusable(isEnabled)
                .focused($focus, equals: .panel)
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end, .return, .space, .escape]) {
                    handle($0, action: nil, scroll: scroll)
                }
            }
            #endif
        }
        .padding(5)
        .background(palette.card)
        #if !os(macOS)
        .defaultFocus($focus, enabledEntryID.map(PanelFocus.action) ?? .panel)
        .task(id: FocusScope(groupID: group.id, hasEnabledActions: enabledEntryID != nil)) {
            await Task.yield()
            guard !Task.isCancelled, isEnabled else { return }
            #if os(iOS) && MENU_COMPACT_TRACE
            CompactMenuKeyTrace.record("panel entry group=\(group.id) action=\(String(describing: enabledEntryID))")
            #endif
            focus = enabledEntryID.map(PanelFocus.action) ?? .panel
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
        if case .action(let id) = focus { return id }
        return nil
        #endif
    }

    private func activate(_ action: MenuAction) {
        guard isEnabled, action.isEnabled else { return }
        dismiss()
        action.perform()
    }

    private func handle(_ press: KeyPress, action: MenuAction?, scroll: ScrollViewProxy) -> KeyPress.Result {
        #if os(iOS) && MENU_COMPACT_TRACE
        CompactMenuKeyTrace.record("panel key=\(press.key) phase=\(press.phase) group=\(group.id) action=\(String(describing: action?.id)) focus=\(String(describing: focus))")
        #endif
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
                focus = .action(target)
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
    @Environment(\.shadcnTheme) private var theme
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
