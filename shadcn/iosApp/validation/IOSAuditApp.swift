import CoreText
import SwiftUI
import UIKit

@main
final class IOSAuditApp: NSObject, UIApplicationDelegate {}

#if CHOICE_KEY_TRACE
private final class ChoiceKeyAuditWindow: UIWindow {
    override func sendEvent(_ event: UIEvent) {
        if let event = event as? UIPressesEvent {
            for press in event.allPresses {
                if let key = press.key {
                    ChoiceKeyTrace.record("window press phase=\(press.phase.rawValue) usage=\(key.keyCode.rawValue)")
                }
            }
        }
        super.sendEvent(event)
    }
}
#endif

#if MENU_COMPACT_TRACE
private final class CompactMenuAuditWindow: UIWindow {
    private static let menuUsages: Set<Int> = [40, 41, 43, 44, 79, 80, 81, 82]
    private let capturesNavigationScroll = ProcessInfo.processInfo.arguments.contains("--menus-navigation-scroll-geometry")
        && ProcessInfo.processInfo.arguments.contains("--menus-navigation-only")
    private let disablesFittedNavigationScroll = ProcessInfo.processInfo.arguments.contains("--menus-navigation-fit")
        && ProcessInfo.processInfo.arguments.contains("--menus-navigation-disable-fitted-scroll")
    private var lastScrollTrace: String?
    private var requestedNavigationScrollOverride = false

    func observeFocus() {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(focusUpdated(_:)),
                           name: UIFocusSystem.didUpdateNotification, object: nil)
        center.addObserver(self, selector: #selector(focusUpdated(_:)),
                           name: UIFocusSystem.movementDidFailNotification, object: nil)
        if capturesNavigationScroll {
            Task { @MainActor [weak self] in
                // The hosting view can measure its scroll content after the window first becomes visible.
                for _ in 0..<20 {
                    self?.recordNavigationScroll()
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        recordNavigationScroll()
    }

    private func recordNavigationScroll() {
        guard capturesNavigationScroll, let root = rootViewController?.viewIfLoaded else { return }
        var pending = [root]
        var scrollViews: [UIScrollView] = []
        while let view = pending.popLast() {
            guard view.window === self, !view.isHidden, view.alpha > 0 else { continue }
            pending.append(contentsOf: view.subviews.reversed())
            guard let scroll = view as? UIScrollView, !scroll.bounds.isEmpty else { continue }
            scrollViews.append(scroll)
        }
        if disablesFittedNavigationScroll, scrollViews.count == 1, let scroll = scrollViews.first {
            scheduleFittedNavigationScrollOverride(scroll)
        }
        let records: [[String: Any]] = scrollViews.map { scroll in
            let bounds = scroll.bounds
            let frame = scroll.convert(bounds, to: self)
            let size = scroll.contentSize
            let inset = scroll.adjustedContentInset
            return [
                "identity": String(describing: ObjectIdentifier(scroll)),
                "class": String(describing: type(of: scroll)),
                "bounds": [bounds.minX, bounds.minY, bounds.width, bounds.height].map { Double($0) },
                "windowFrame": [frame.minX, frame.minY, frame.width, frame.height].map { Double($0) },
                "contentSize": [size.width, size.height].map { Double($0) },
                "contentOffset": [scroll.contentOffset.x, scroll.contentOffset.y].map { Double($0) },
                "adjustedInsets": [inset.top, inset.left, inset.bottom, inset.right].map { Double($0) },
                "isScrollEnabled": scroll.isScrollEnabled,
            ]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: records, options: .sortedKeys),
              let record = String(data: data, encoding: .utf8), record != lastScrollTrace else { return }
        lastScrollTrace = record
        CompactMenuKeyTrace.record("navigation scroll geometry \(record)")
    }

    private func scheduleFittedNavigationScrollOverride(_ scroll: UIScrollView) {
        guard !requestedNavigationScrollOverride, scroll.isScrollEnabled, fitsNavigationScroll(scroll) else { return }
        requestedNavigationScrollOverride = true
        // Change only the identified underlying row. A SwiftUI environment override would also affect its sheet.
        DispatchQueue.main.async { [weak self, weak scroll] in
            guard let self else { return }
            guard let scroll, scroll.window === self, self.fitsNavigationScroll(scroll) else {
                self.requestedNavigationScrollOverride = false
                return
            }
            scroll.isScrollEnabled = false
            CompactMenuKeyTrace.record("navigation scroll policy disabled \(ObjectIdentifier(scroll))")
            self.recordNavigationScroll()
        }
    }

    private func fitsNavigationScroll(_ scroll: UIScrollView) -> Bool {
        let size = scroll.contentSize
        let inset = scroll.adjustedContentInset
        return size.width > 0 && size.height > 0 && size.width + inset.left + inset.right <= scroll.bounds.width + 1
    }

    override func sendEvent(_ event: UIEvent) {
        if #available(iOS 15, *), let event = event as? UIPressesEvent {
            for press in event.allPresses {
                guard let key = press.key, Self.menuUsages.contains(Int(key.keyCode.rawValue)) else { continue }
                let focused = UIFocusSystem.focusSystem(for: self)?.focusedItem
                CompactMenuKeyTrace.record("window press usage=\(key.keyCode.rawValue) phase=\(press.phase.rawValue) focus=\(describe(focused))")
            }
        }
        super.sendEvent(event)
        recordNavigationScroll()
    }

    @objc private func focusUpdated(_ notification: Notification) {
        guard let context = notification.userInfo?[UIFocusSystem.focusUpdateContextUserInfoKey] as? UIFocusUpdateContext else {
            return
        }
        let failed = notification.name == UIFocusSystem.movementDidFailNotification
        CompactMenuKeyTrace.record("UIKit focus failed=\(failed) heading=\(context.focusHeading.rawValue) "
            + "previous=\(describe(context.previouslyFocusedItem)) next=\(describe(context.nextFocusedItem))")
        if capturesNavigationScroll {
            DispatchQueue.main.async { [weak self] in self?.recordNavigationScroll() }
        }
    }

    private func describe(_ item: (any UIFocusItem)?) -> String {
        guard let item else { return "nil" }
        let view = item as? UIView
        return "\(type(of: item))@\(ObjectIdentifier(item)) label=\(String(describing: view?.accessibilityLabel)) "
            + "frame=\(String(describing: view?.accessibilityFrame))"
    }
}

@available(iOS 17, *)
private final class CompactStockOverflowScrollView: UIScrollView {
    var prefersEntry = false
    weak var entry: UIButton?

    override var preferredFocusEnvironments: [any UIFocusEnvironment] {
        if prefersEntry, let entry, entry.isEnabled {
            CompactMenuKeyTrace.record("stock overflow focus preference returnedEntry=true")
            return [entry]
        }
        CompactMenuKeyTrace.record("stock overflow focus preference returnedEntry=false")
        return super.preferredFocusEnvironments
    }
}

@available(iOS 17, *)
private final class CompactStockOverflowController: UIViewController, UIScrollViewDelegate {
    private let scroll = CompactStockOverflowScrollView()
    private let result = UILabel()
    private let titles = ["Near action", "Restricted action", "Middle action", "Far action"]
    private var buttons: [UIButton] = []
    private var activations = [0, 0, 0, 0]
    private var positioned = false
    private var lastGeometry: String?
    private let rightToLeft: Bool

    init(rightToLeft: Bool, prefersEntry: Bool) {
        self.rightToLeft = rightToLeft
        super.init(nibName: nil, bundle: nil)
        scroll.prefersEntry = prefersEntry
    }

    required init?(coder: NSCoder) { return nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.semanticContentAttribute = rightToLeft ? .forceRightToLeft : .forceLeftToRight
        scroll.semanticContentAttribute = view.semanticContentAttribute
        scroll.delegate = self
        scroll.isScrollEnabled = true
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)

        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 8
        row.semanticContentAttribute = view.semanticContentAttribute
        row.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(row)
        for (index, title) in titles.enumerated() {
            let button = UIButton(type: .system)
            button.setTitle(title, for: .normal)
            button.isEnabled = index != 1
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.activations[index] += 1
                self.updateResult()
            }, for: .primaryActionTriggered)
            row.addArrangedSubview(button)
            button.widthAnchor.constraint(equalToConstant: 122).isActive = true
            buttons.append(button)
        }
        scroll.entry = buttons.first
        result.translatesAutoresizingMaskIntoConstraints = false
        result.isAccessibilityElement = true
        view.addSubview(result)
        updateResult()

        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            scroll.heightAnchor.constraint(equalToConstant: 44),
            row.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            row.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            row.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
            result.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            result.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 22),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard scroll.contentSize.width > scroll.bounds.width, scroll.bounds.width > 0 else { return }
        if !positioned {
            let start = rightToLeft ? scroll.contentSize.width - scroll.bounds.width : 0
            scroll.setContentOffset(CGPoint(x: start, y: 0), animated: false)
            positioned = true
        }
        recordGeometry()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if positioned { recordGeometry() }
    }

    private func updateResult() {
        result.text = "Stock selections: \(activations.map { String($0) }.joined(separator: "/"))"
    }

    private func recordGeometry() {
        guard let window = view.window else { return }
        func frame(of child: UIView) -> [Double] {
            let rect = child.convert(child.bounds, to: window)
            return [rect.minX, rect.minY, rect.width, rect.height].map { Double($0) }
        }
        let payload: [String: Any] = [
            "viewport": frame(of: scroll), "width": Double(scroll.contentSize.width),
            "contentOffset": Double(scroll.contentOffset.x), "scrollEnabled": scroll.isScrollEnabled,
            "rtl": view.effectiveUserInterfaceLayoutDirection == .rightToLeft,
            "prefersEntry": scroll.prefersEntry,
            "children": Dictionary(uniqueKeysWithValues: zip(titles, buttons.map { frame(of: $0) })),
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: .sortedKeys),
              let json = String(data: data, encoding: .utf8), json != lastGeometry else { return }
        lastGeometry = json
        CompactMenuKeyTrace.record("stock overflow geometry \(json)")
    }
}

@available(iOS 17, *)
private struct CompactStockMenubarControl: View {
    let rightToLeft: Bool
    let vertical: Bool
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var presented = false
    @State private var edited = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 6) {
                stockButton("File") { presented = true }
                stockButton("Restricted menu") {}.disabled(true)
                stockButton("Edit") { edited = true }
            }
            .padding(5)
            Text(edited ? "Stock Edit activated" : "Stock Edit idle")
            Text(horizontalSizeClass == .compact ? "Layout: compact" : "Layout: other")
            Spacer()
        }
        .padding()
        .sheet(isPresented: $presented) {
            CompactStockMenuSheet(vertical: vertical)
                .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
        }
        .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
    }

    private func stockButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).padding(.horizontal, 10).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

@available(iOS 17, *)
private struct CompactStockMenuSheet: View {
    let vertical: Bool
    @FocusState private var actionFocus: String?
    @State private var result = "None"
    @State private var direction = "None"

    var body: some View {
        VStack(spacing: 12) {
            if vertical {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(["New file", "Locked file", "Save file"], id: \.self) { row in
                            rowButton(row)
                                .disabled(row == "Locked file")
                                .focusable(row != "Locked file")
                                .focused($actionFocus, equals: row)
                                .onKeyPress(keys: [.leftArrow, .rightArrow], phases: .down) { press in
                                    direction = press.key == .leftArrow ? "Left" : "Right"
                                    CompactMenuKeyTrace.record("stock vertical row=\(row) arrow=\(direction)")
                                    return .ignored
                                }
                        }
                    }
                }
                .frame(width: 280, height: 136)
                .defaultFocus($actionFocus, "New file")
                .task {
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    actionFocus = "New file"
                }
                Text("Stock row focus: \(actionFocus ?? "None")")
                Text("Stock row arrow: \(direction)")
            } else {
                HStack(spacing: 22) {
                    rowButton("New file")
                    rowButton("Save file")
                }
            }
            Text("Stock action: \(result)")
        }
        .padding()
    }

    private func rowButton(_ label: String) -> some View {
        Button { result = label } label: {
            Text(label)
                .frame(maxWidth: vertical ? .infinity : nil, minHeight: 44)
                .padding(.horizontal, 10)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
#endif

@objc(IOSAuditSceneDelegate)
final class IOSAuditSceneDelegate: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?
    private var animationMarker: UIWindow?

    func sceneDidBecomeActive(_ scene: UIScene) {
        traceSystemDialogForeground("active")
    }

    func sceneWillResignActive(_ scene: UIScene) {
        traceSystemDialogForeground("inactive")
    }

    private func traceSystemDialogForeground(_ state: String) {
        if ProcessInfo.processInfo.arguments.contains("--trace-system-dialog-foreground") {
            let pid = ProcessInfo.processInfo.processIdentifier
            FileHandle.standardOutput.write(Data("SYSTEM_DIALOG_FOREGROUND: \(pid) \(state)\n".utf8))
        }
    }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        #if CHOICE_KEY_TRACE
        let window = ChoiceKeyAuditWindow(windowScene: windowScene)
        ChoiceKeyTrace.record("audit scene connected")
        #elseif MENU_COMPACT_TRACE
        let window: UIWindow
        if CompactMenuKeyTrace.isEnabled {
            let traceWindow = CompactMenuAuditWindow(windowScene: windowScene)
            traceWindow.observeFocus()
            window = traceWindow
        } else {
            window = UIWindow(windowScene: windowScene)
        }
        #else
        let window = UIWindow(windowScene: windowScene)
        #endif
        self.window = window

        if ProcessInfo.processInfo.arguments.contains("--progress-motion") {
            window.rootViewController = UIHostingController(rootView: IOSProgressMotionFixture())
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--progress-accessibility") {
            window.rootViewController = UIHostingController(rootView: ProgressAccessibilityFixture())
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--sheet-animation") {
            window.overrideUserInterfaceStyle = .light
            let marker = UIWindow(windowScene: windowScene)
            marker.rootViewController = UIViewController()
            marker.windowLevel = .alert
            marker.isUserInteractionEnabled = false
            marker.backgroundColor = .clear
            let signal = UIView(frame: CGRect(x: 0, y: 64, width: 16, height: 16))
            signal.backgroundColor = .red
            let heartbeat = UIView(frame: CGRect(x: 20, y: 64, width: 16, height: 16))
            heartbeat.backgroundColor = .blue
            // Keep simulator video emitting frames without changing the cropped comparison region.
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 0.2
            pulse.toValue = 1
            pulse.duration = 0.5
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            heartbeat.layer.add(pulse, forKey: "recordingHeartbeat")
            marker.rootViewController?.view.backgroundColor = .clear
            marker.rootViewController?.view.addSubview(signal)
            marker.rootViewController?.view.addSubview(heartbeat)
            animationMarker = marker
            let state = SheetAnimationState {
                signal.backgroundColor = .green
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.25) {
                    signal.backgroundColor = .blue
                }
            }
            window.rootViewController = UIHostingController(rootView: SheetAnimationFixture(state: state))
            window.makeKeyAndVisible()
            marker.isHidden = false
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--attachment-group-interaction") {
            window.rootViewController = UIHostingController(rootView: RheaAttachmentStatesFixture(grouped: true))
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--combobox-interaction") {
            window.rootViewController = UIHostingController(rootView: ComboboxInteractionFixture())
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--choice-groups-interaction") {
            window.rootViewController = UIHostingController(rootView: ChoiceGroupsInteractionFixture(
                usesNativeSelect: ProcessInfo.processInfo.arguments.contains("--native-select-control")
            ))
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--calendar-navigation") {
            window.rootViewController = UIHostingController(rootView: ScrollView {
                CalendarNavigationFixture()
            }.shadcnTheme(Theme(preset: .nova)))
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--chart-interaction") {
            window.rootViewController = UIHostingController(rootView: ChartAxesScreenshotFixture(
                showsLegend: true, fixedViewport: false,
                showsTooltip: ProcessInfo.processInfo.arguments.contains("--chart-tooltip")
            ))
            window.makeKeyAndVisible()
            return
        }

        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--carousel-interaction") {
            window.rootViewController = UIHostingController(rootView: CarouselInteractionFixture(
                rightToLeft: arguments.contains("--carousel-rtl"),
                nova: arguments.contains("--carousel-nova"),
                disabled: arguments.contains("--carousel-disabled")
            ))
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--input-otp-interaction") {
            window.rootViewController = UIHostingController(rootView: InputOtpInteractionFixture())
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--numeric-otp-interaction") {
            window.rootViewController = UIHostingController(rootView: NumericInputOtpInteractionFixture())
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--slider-interaction") {
            let arguments = ProcessInfo.processInfo.arguments
            window.rootViewController = UIHostingController(rootView: SliderTouchFixture(
                rightToLeft: arguments.contains("--slider-rtl"),
                disabled: arguments.contains("--slider-disabled")
            ))
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--questionnaire-reset") {
            window.rootViewController = UIHostingController(rootView: QuestionnaireResetAuditFixture())
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--stepper-overflow") {
            window.rootViewController = UIHostingController(rootView: StepperOverflowAuditFixture()
                .environment(\.layoutDirection,
                    ProcessInfo.processInfo.arguments.contains("--stepper-rtl") ? .rightToLeft : .leftToRight))
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--message-scroller-interaction") {
            window.rootViewController = UIHostingController(rootView: MessageScrollerTouchFixture())
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--theme-presets") {
            window.rootViewController = UIHostingController(rootView: ThemePresetsInteractionFixture())
            window.makeKeyAndVisible()
            return
        }

        if #available(iOS 17, *), ProcessInfo.processInfo.arguments.contains("--menus-stock-keyboard-control") {
            window.rootViewController = UIHostingController(rootView: MenuStockKeyboardControl())
            window.makeKeyAndVisible()
            return
        }

        #if MENU_COMPACT_TRACE
        let menuArguments = ProcessInfo.processInfo.arguments
        if #available(iOS 17, *), CompactMenuKeyTrace.isEnabled,
           menuArguments.contains("--menus-stock-navigation-overflow") {
            window.rootViewController = CompactStockOverflowController(
                rightToLeft: menuArguments.contains("--menus-rtl"),
                prefersEntry: menuArguments.contains("--menus-stock-overflow-prefer-entry")
            )
            window.makeKeyAndVisible()
            return
        }
        if #available(iOS 17, *), CompactMenuKeyTrace.isEnabled,
           menuArguments.contains("--menus-stock-compact-menubar") {
            window.rootViewController = UIHostingController(rootView: CompactStockMenubarControl(
                rightToLeft: menuArguments.contains("--menus-rtl"),
                vertical: menuArguments.contains("--menus-stock-vertical")
            ))
            window.makeKeyAndVisible()
            return
        }
        #endif

        if ProcessInfo.processInfo.arguments.contains("--menus-interaction") {
            let arguments = ProcessInfo.processInfo.arguments
            let scope: MenuGroupsInteractionFixture.Scope
            if arguments.contains("--menus-menubar-only") {
                scope = .menubar
            } else if arguments.contains("--menus-navigation-only") {
                scope = .navigation
            } else {
                scope = .both
            }
            window.rootViewController = UIHostingController(rootView: MenuGroupsInteractionFixture(
                rightToLeft: arguments.contains("--menus-rtl"), scope: scope,
                includesOutsideInput: arguments.contains("--menus-outside-input"),
                usesEmptyPanels: arguments.contains("--menus-empty-panels"),
                constrainsEmptyNavigation: arguments.contains("--menus-narrow-empty-navigation")
            ))
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--dropdown-menu-interaction") {
            window.rootViewController = UIHostingController(rootView: DropdownMenuInteractionFixture())
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--context-menu-interaction") {
            window.rootViewController = UIHostingController(rootView: ContextMenuInteractionFixture())
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--command-interaction") {
            window.rootViewController = UIHostingController(rootView: CommandInteractionFixture())
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--command-dialog-interaction") {
            window.rootViewController = UIHostingController(rootView: CommandDialogInteractionFixture())
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--command-states-interaction") {
            window.rootViewController = UIHostingController(rootView: CommandStatesInteractionFixture())
            window.makeKeyAndVisible()
            return
        }

        if #available(iOS 17, *), ProcessInfo.processInfo.arguments.contains("--sheet-trigger-fka") {
            window.rootViewController = UIHostingController(rootView: SheetTriggerFKAFixture(
                usesSheetTrigger: ProcessInfo.processInfo.arguments.contains("--sheet-trigger"),
                usesEdgeSheet: ProcessInfo.processInfo.arguments.contains("--sheet-trigger-edge")
            ))
            window.makeKeyAndVisible()
            return
        }

        if #available(iOS 17, *), ProcessInfo.processInfo.arguments.contains("--overlay-focus") {
            window.rootViewController = UIHostingController(rootView: OverlayFocusInteractionFixture())
            window.makeKeyAndVisible()
            return
        }

        if #available(iOS 17, *), ProcessInfo.processInfo.arguments.contains("--overlay-slots") {
            window.rootViewController = UIHostingController(rootView: OverlaySlotInteractionFixture(
                centeredDialog: ProcessInfo.processInfo.arguments.contains("--centered-dialog-slots")
            ))
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--standalone-popover-slots") {
            window.rootViewController = UIHostingController(rootView: StandalonePopoverSlotInteractionFixture())
            window.makeKeyAndVisible()
            return
        }

        if #available(iOS 17, *), ProcessInfo.processInfo.arguments.contains("--drawer-focus") {
            window.rootViewController = UIHostingController(rootView: DrawerFocusInteractionFixture())
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--drawer-slots") {
            window.rootViewController = UIHostingController(rootView: DrawerSlotsTouchFixture())
            window.makeKeyAndVisible()
            return
        }

        if #available(iOS 17, *), ProcessInfo.processInfo.arguments.contains("--popover-focus") {
            window.rootViewController = UIHostingController(rootView: PopoverFocusInteractionFixture())
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--popover-interaction") {
            window.rootViewController = UIHostingController(rootView: PopoverInteractionFixture())
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--toast-interaction") {
            window.rootViewController = UIHostingController(rootView: ToastInteractionFixture())
            window.makeKeyAndVisible()
            return
        }

        let isManualTabsAudit = ProcessInfo.processInfo.arguments.contains("--tabs-manual-interaction")
        if isManualTabsAudit || ProcessInfo.processInfo.arguments.contains("--tabs-interaction") {
            window.rootViewController = UIHostingController(
                rootView: TabsInteractionFixture(showAutomatic: !isManualTabsAudit)
            )
            window.makeKeyAndVisible()
            return
        }

        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()

        if let outputDirectory = try? prepareOutputDirectory() {
            saveProgress("iOS capture window initialized", in: outputDirectory)
        }
        Task { @MainActor in
            do {
                let count = try await captureFixtures(in: root, window: window)
                try saveSummary("PASS \(count) iOS screenshots")
            } catch {
                try? saveSummary("FAIL \(error.localizedDescription)")
            }
        }
    }

    private func prepareOutputDirectory() throws -> URL {
        let files = FileManager.default
        let documents = try files.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let directory = documents.appendingPathComponent("ParityAudit", isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func saveSummary(_ result: String) throws {
        let outputDirectory = try prepareOutputDirectory()
        try result.write(to: outputDirectory.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
    }

    private func saveProgress(_ message: String, in outputDirectory: URL) {
        try? message.write(to: outputDirectory.appendingPathComponent("progress.txt"), atomically: true, encoding: .utf8)
    }

    private func captureFixtures(in root: UIViewController, window: UIWindow) async throws -> Int {
        let fixtures = SwiftUIAuditFixtures.cases
        guard let manifest = Bundle.main.url(forResource: "registry", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let catalog = try JSONDecoder().decode(SwiftUIAuditFixtures.Registry.self, from: Data(contentsOf: manifest))
        guard Set(catalog.items.map(\.name)) == Set(fixtures.keys) else {
            throw CocoaError(.fileReadCorruptFile)
        }

        let requested = ProcessInfo.processInfo.arguments.compactMap { argument -> String? in
            let prefix = "--audit-component="
            return argument.hasPrefix(prefix) ? String(argument.dropFirst(prefix.count)) : nil
        }
        let names = requested.isEmpty ? Set(fixtures.keys) : Set(requested)
        guard names.isSubset(of: fixtures.keys) else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "Unknown audit component"])
        }
        let casePrefix = "--audit-case="
        var requestedCases: [String: Set<String>] = [:]
        for argument in ProcessInfo.processInfo.arguments where argument.hasPrefix(casePrefix) {
            let parts = argument.dropFirst(casePrefix.count).split(separator: ":", maxSplits: 1)
            guard parts.count == 2, names.contains(String(parts[0])) else {
                throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "Invalid audit case"])
            }
            requestedCases[String(parts[0]), default: []].insert(String(parts[1]))
        }
        if #available(iOS 16, *), names.contains("button") {
            try ButtonTypographyProbe.verifyDynamicType()
        }
        if names.contains("switch") {
            try await SwitchDisabledAppearanceProbe.verify(in: root)
        }
        if #available(iOS 16, *), names.contains("textarea") {
            try await TextareaPlaceholderProbe.verify(in: root)
        }

        let outputDirectory = try prepareOutputDirectory()
        let comparisonFixtures: [String: () -> AnyView] = [
            "attachment": { AnyView(RheaAttachmentStatesFixture()) },
            "sidebar": { AnyView(SidebarInitialScreenshotFixture()) },
            "bubble": { AnyView(RheaConversationFixture(.bubbles)) },
            "message": { AnyView(RheaConversationFixture(.messages)) },
            "marker": { AnyView(SwiftUIAuditFixtures.RheaMarkerSeparatorFixture()) },
            "tabs": { AnyView(TabsInitialScreenshotFixture()) },
            "label": { AnyView(LabelFieldScreenshotFixture(example: .label)) },
            "button": { AnyView(ButtonInitialScreenshotFixture()) },
            "badge": { AnyView(BadgeInitialScreenshotFixture()) },
            "separator": { AnyView(SeparatorInitialScreenshotFixture()) },
            "skeleton": { AnyView(StatusInitialScreenshotFixture(example: .skeleton)) },
            "spinner": { AnyView(StatusInitialScreenshotFixture(example: .spinner)) },
        ]
        typealias Capture = (filename: String, content: (() -> AnyView)?)
        let variantFixtures: [String: [Capture]] = [
            "progress": ProgressScreenshotFixture.Example.allCases.map { example in
                ("progress-\(example.rawValue)-initial", { AnyView(ProgressScreenshotFixture(example: example)) })
            },
            "kbd": [
                ("kbd-default-initial", { AnyView(StatusInitialScreenshotFixture(example: .kbd)) }),
                ("kbd-rtl-initial", {
                    AnyView(StatusInitialScreenshotFixture(example: .kbd).environment(\.layoutDirection, .rightToLeft))
                }),
            ],
            "resizable": ResizableScreenshotFixture.Example.allCases.map { example in
                ("resizable-\(example.rawValue)-initial", { AnyView(ResizableScreenshotFixture(example: example)) })
            },
            "chart": [
                ("chart-example-axis-initial", { AnyView(ChartAxesScreenshotFixture(showsLegend: false)) }),
                ("chart-example-legend-initial", { AnyView(ChartAxesScreenshotFixture(showsLegend: true)) }),
                ("chart-example-tooltip-initial", {
                    AnyView(ChartAxesScreenshotFixture(showsLegend: false, showsTooltip: true))
                }),
                ("chart-example-tooltip-selected", {
                    AnyView(ChartAxesScreenshotFixture(showsLegend: false, showsTooltip: true, initialSelection: 1))
                }),
            ],
            "theme": StylePreset.allCases.map { preset in
                ("theme-\(preset.rawValue)-initial", { AnyView(ThemePresetScreenshotFixture(preset: preset)) })
            },
            "carousel": [
                ("carousel-default-initial", { AnyView(CarouselScreenshotFixture(rightToLeft: false)) }),
                ("carousel-rtl-initial", { AnyView(CarouselScreenshotFixture(rightToLeft: true)) }),
            ],
            "toast": ToastScreenshotFixture.Example.allCases.map { example in
                ("toast-\(example.rawValue)", { AnyView(ToastScreenshotFixture(example: example)) })
            },
            "select": SelectScreenshotFixture.Example.allCases.map { example in
                ("select-\(example.rawValue)-initial", { AnyView(SelectScreenshotFixture(example: example)) })
            },
            "combobox": ComboboxScreenshotFixture.Example.allCases.map { example in
                ("combobox-\(example.rawValue)-initial", { AnyView(ComboboxScreenshotFixture(example: example)) })
            },
            "navigation-menu": [
                ("navigation-menu-default-initial", { AnyView(NavigationMenuScreenshotFixture(rightToLeft: false)) }),
                ("navigation-menu-rtl-initial", { AnyView(NavigationMenuScreenshotFixture(rightToLeft: true)) }),
            ],
            "menubar": [
                ("menubar-default-initial", { AnyView(MenubarScreenshotFixture(rightToLeft: false)) }),
                ("menubar-rtl-initial", { AnyView(MenubarScreenshotFixture(rightToLeft: true)) }),
            ],
            "calendar": CalendarScreenshotFixture.Example.allCases.map { example in
                ("calendar-\(example.rawValue)-initial", { AnyView(CalendarScreenshotFixture(example: example)) })
            },
            "sheet": [
                ("sheet-default-initial", { AnyView(SheetScreenshotFixture(isOpen: false)) }),
                ("sheet-default-open", { AnyView(SheetScreenshotFixture(isOpen: true)) }),
                ("sheet-no-close-button-initial", { AnyView(SheetNoCloseScreenshotFixture(isOpen: false)) }),
                ("sheet-no-close-button-open", { AnyView(SheetNoCloseScreenshotFixture(isOpen: true)) }),
                ("sheet-rtl-initial", { AnyView(SheetScreenshotFixture(isOpen: false, rightToLeft: true)) }),
                ("sheet-rtl-open", { AnyView(SheetScreenshotFixture(isOpen: true, rightToLeft: true)) }),
                ("sheet-side-initial", { AnyView(SheetSidesScreenshotFixture(open: nil)) }),
                ("sheet-side-open", { AnyView(SheetSidesScreenshotFixture(open: .top)) }),
                ("sheet-side-bottom-open", { AnyView(SheetSidesScreenshotFixture(open: .bottom)) }),
                ("sheet-side-left-open", { AnyView(SheetSidesScreenshotFixture(open: .left)) }),
            ],
            "dialog": [
                ("dialog-default-initial", { AnyView(DialogScreenshotFixture(isOpen: false)) }),
                ("dialog-default-open", { AnyView(DialogScreenshotFixture(isOpen: true)) }),
            ],
            "drawer": [
                ("drawer-default-initial", { AnyView(DrawerScreenshotFixture(isOpen: false)) }),
                ("drawer-default-open", { AnyView(DrawerScreenshotFixture(isOpen: true)) }),
            ],
            "alert-dialog": AlertDialogScreenshotFixture.Example.allCases.flatMap { example in
                [false, true].map { isOpen in
                    let state = isOpen ? "open" : "initial"
                    return ("alert-dialog-\(example.rawValue)-\(state)", {
                        AnyView(AlertDialogScreenshotFixture(example: example, isOpen: isOpen))
                    })
                }
            } + [
                ("alert-dialog-rtl-initial", { AnyView(AlertDialogRTLScreenshotFixture(initialPanel: nil)) }),
                ("alert-dialog-rtl-open", { AnyView(AlertDialogRTLScreenshotFixture(initialPanel: .regular)) }),
                ("alert-dialog-rtl-small-open", { AnyView(AlertDialogRTLScreenshotFixture(initialPanel: .small)) }),
            ],
            "tooltip": [
                ("tooltip-default-initial", { AnyView(TooltipScreenshotFixture(isOpen: false)) }),
                ("tooltip-default-open", { AnyView(TooltipScreenshotFixture(isOpen: true)) }),
            ],
            "table": TableScreenshotFixture.Example.allCases.map { example in
                ("table-\(example.rawValue)-initial", { AnyView(TableScreenshotFixture(example: example)) })
            },
            "input-group": InputGroupScreenshotFixture.Example.allCases.map { example in
                ("input-group-\(example.rawValue)-initial", { AnyView(InputGroupScreenshotFixture(example: example)) })
            },
            "pagination": PaginationScreenshotFixture.Example.allCases.map { example in
                ("pagination-\(example.rawValue)-initial", { AnyView(PaginationScreenshotFixture(example: example)) })
            },
            "scroll-area": ScrollAreaScreenshotFixture.Example.allCases.map { example in
                ("scroll-area-\(example.rawValue)-initial", { AnyView(ScrollAreaScreenshotFixture(example: example)) })
            },
            "aspect-ratio": AspectRatioScreenshotFixture.Example.allCases.map { example in
                ("aspect-ratio-\(example.rawValue)-initial", { AnyView(AspectRatioScreenshotFixture(example: example)) })
            },
            "item": ItemScreenshotFixture.Example.allCases.map { example in
                ("item-\(example.rawValue)-initial", { AnyView(ItemScreenshotFixture(example: example)) })
            },
            "avatar": AvatarScreenshotFixture.Example.allCases.map { example in
                ("avatar-\(example.rawValue)-initial", { AnyView(AvatarScreenshotFixture(example: example)) })
            },
            "breadcrumb": BreadcrumbScreenshotFixture.Example.allCases.map { example in
                ("breadcrumb-\(example.rawValue)-initial", { AnyView(BreadcrumbScreenshotFixture(example: example)) })
            },
            "empty": [
                ("empty-default-initial", { AnyView(EmptyScreenshotFixture(outlined: false)) }),
                ("empty-outline-initial", { AnyView(EmptyScreenshotFixture(outlined: true)) }),
            ],
            "collapsible": [
                ("collapsible-default-initial", { AnyView(CollapsibleScreenshotFixture(expanded: false)) }),
                ("collapsible-default-open", { AnyView(CollapsibleScreenshotFixture(expanded: true)) }),
            ],
            "accordion": AccordionScreenshotFixture.Example.allCases.map { example in
                ("accordion-\(example.rawValue)", { AnyView(AccordionScreenshotFixture(example: example)) })
            },
            "alert": [
                ("alert-basic-initial", { AnyView(AlertScreenshotFixture(destructive: false)) }),
                ("alert-destructive-initial", { AnyView(AlertScreenshotFixture(destructive: true)) }),
            ],
            "card": [
                ("card-default-initial", { AnyView(CardScreenshotFixture(small: false)) }),
                ("card-small-initial", { AnyView(CardScreenshotFixture(small: true)) }),
            ],
            "field": [
                ("field-input-initial", { AnyView(LabelFieldScreenshotFixture(example: .input)) }),
                ("field-textarea-initial", { AnyView(LabelFieldScreenshotFixture(example: .textarea)) }),
                ("field-fieldset-initial", { AnyView(LabelFieldScreenshotFixture(example: .fieldset)) }),
                ("field-switch-initial", { AnyView(LabelFieldScreenshotFixture(example: .horizontalSwitch)) }),
            ],
            "button-group": [
                ("button-group-size-initial", { AnyView(ButtonGroupScreenshotFixture(vertical: false)) }),
                ("button-group-orientation-initial", { AnyView(ButtonGroupScreenshotFixture(vertical: true)) }),
            ],
            "switch": SwitchScreenshotFixture.Example.allCases.map { example in
                ("switch-\(example.rawValue)", { AnyView(SwitchScreenshotFixture(example: example)) })
            },
            "checkbox": CheckboxScreenshotFixture.Example.allCases.map { example in
                ("checkbox-\(example.rawValue)", { AnyView(CheckboxScreenshotFixture(example: example)) })
            },
            "radio-group": RadioGroupScreenshotFixture.Example.allCases.map { example in
                ("radio-group-\(example.rawValue)", { AnyView(RadioGroupScreenshotFixture(example: example)) })
            },
            "input": [
                ("input-default-initial", { AnyView(TextFieldScreenshotFixture(example: .input)) }),
                ("input-basic-initial", { AnyView(TextFieldScreenshotFixture(example: .basicInput)) }),
                ("input-rtl-initial", { AnyView(TextFieldScreenshotFixture(example: .rtlInput)) }),
            ],
            "input-otp": InputOtpScreenshotFixture.Example.allCases.map { example in
                ("input-otp-\(example.rawValue)", { AnyView(InputOtpScreenshotFixture(example: example)) })
            },
            "slider": SliderScreenshotFixture.Example.allCases.map { example in
                ("slider-\(example.rawValue)", { AnyView(SliderScreenshotFixture(example: example)) })
            },
            "toggle": [
                ("toggle-default-initial", { AnyView(ToggleScreenshotFixture(grouped: false, selected: false)) }),
                ("toggle-default-pressed", { AnyView(ToggleScreenshotFixture(grouped: false, selected: true)) }),
            ],
            "toggle-group": [
                ("toggle-group-default-initial", { AnyView(ToggleScreenshotFixture(grouped: true, selected: false)) }),
                ("toggle-group-default-bold", { AnyView(ToggleScreenshotFixture(grouped: true, selected: true)) }),
                ("toggle-group-vertical-initial", {
                    AnyView(ToggleScreenshotFixture(grouped: true, selected: true, vertical: true))
                }),
            ],
            "textarea": [
                ("textarea-default-initial", { AnyView(TextFieldScreenshotFixture(example: .textarea)) }),
                ("textarea-field-initial", { AnyView(TextFieldScreenshotFixture(example: .textareaField)) }),
                ("textarea-disabled-initial", { AnyView(TextFieldScreenshotFixture(example: .textareaDisabled)) }),
                ("textarea-invalid-initial", { AnyView(TextFieldScreenshotFixture(example: .textareaInvalid)) }),
                ("textarea-rtl-initial", { AnyView(TextFieldScreenshotFixture(example: .textareaRTL)) }),
            ],
            "dropdown-menu": [
                ("dropdown-menu-default-initial", { AnyView(DropdownMenuScreenshotFixture(rtl: false)) }),
                ("dropdown-menu-rtl-initial", { AnyView(DropdownMenuScreenshotFixture(rtl: true)) }),
            ],
            "context-menu": [
                ("context-menu-default-initial", { AnyView(ContextMenuScreenshotFixture(rtl: false)) }),
                ("context-menu-rtl-initial", { AnyView(ContextMenuScreenshotFixture(rtl: true)) }),
            ],
            "command": [
                ("command-default-initial", { AnyView(CommandScreenshotFixture(query: "")) }),
                ("command-default-filtered", { AnyView(CommandScreenshotFixture(query: "Calendar")) }),
                ("command-default-empty", { AnyView(CommandScreenshotFixture(query: "xyz")) }),
                ("command-default-loading", { AnyView(CommandScreenshotFixture(query: "xyz", loading: true, showsFooter: true)) }),
                ("command-footer-initial", { AnyView(CommandScreenshotFixture(query: "", showsFooter: true)) }),
                ("command-dialog-initial", { AnyView(CommandDialogScreenshotFixture(open: false)) }),
                ("command-dialog-open", { AnyView(CommandDialogScreenshotFixture(open: true)) }),
                ("command-shortcuts-open", { AnyView(CommandShortcutsScreenshotFixture()) }),
            ],
        ]
        let popoverCases = try names.contains("popover") ? loadPopoverCases() : []
        let useComparisonFixtures = (names.contains("hover-card")
            || !names.isDisjoint(with: Set(comparisonFixtures.keys).union(variantFixtures.keys)))
            && Bundle.main.url(forResource: "geist_medium", withExtension: "ttf") != nil
        if useComparisonFixtures || !popoverCases.isEmpty {
            try registerParityFonts(includeSemibold: names.contains("resizable"))
        }
        if useComparisonFixtures, names.contains("scroll-area"),
           !(0..<3).allSatisfy({ Bundle.main.url(forResource: "scroll_area_art_\($0)", withExtension: "jpg") != nil }) {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "Scroll Area artwork is missing"])
        }
        let viewports = useComparisonFixtures ? try loadComparisonViewports() : [:]
        var count = 0
        for name in names.sorted() {
            let allowedCases = requestedCases[name]
            saveProgress("Preparing \(name) after \(count) screenshots", in: outputDirectory)
            if name == "popover", !popoverCases.isEmpty {
                for item in popoverCases {
                    let filename = "popover-\(item.variant.rawValue)-\(item.status.rawValue)"
                    if allowedCases?.contains(filename) == false { continue }
                    for dark in [false, true] {
                        try await capturePopover(item, dark: dark, root: root, window: window,
                                                 outputDirectory: outputDirectory)
                        count += 1
                    }
                }
                continue
            }
            if name == "hover-card", useComparisonFixtures {
                for isOpen in [false, true] {
                    let filename = "hover-card-default-\(isOpen ? "open" : "initial")"
                    if allowedCases?.contains(filename) == false { continue }
                    guard let viewport = viewports[filename] else { throw CocoaError(.fileReadCorruptFile) }
                    for dark in [false, true] {
                        try await captureFloatingPanel(filename: filename, isOpen: isOpen, viewport: viewport,
                                                       dark: dark, root: root, window: window,
                                                       outputDirectory: outputDirectory,
                                                       content: HoverCardScreenshotFixture(isOpen: isOpen))
                        count += 1
                    }
                }
                continue
            }
            guard let fixture = fixtures[name] else { continue }
            let captures: [Capture]
            if useComparisonFixtures, let variants = variantFixtures[name] {
                captures = variants
            } else {
                captures = [(name, comparisonFixtures[name])]
            }
            for (filename, comparisonFixture) in captures {
                if allowedCases?.contains(filename) == false { continue }
                for dark in [false, true] {
                    let appearance = dark ? "dark" : "light"
                    saveProgress("Rendering \(filename)-\(appearance) after \(count) screenshots", in: outputDirectory)
                    let scheme: ColorScheme = dark ? .dark : .light
                    let palette = Theme().palette(for: scheme)
                    window.overrideUserInterfaceStyle = dark ? .dark : .light
                    let comparison = comparisonFixture?()
                    let content = comparison ?? AnyView(fixture().padding(16)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(palette.background))
                    let host = UIHostingController(rootView: content
                        .environment(\.colorScheme, scheme)
                        .environment(\.locale, Locale(identifier: "en_US")))
                    root.addChild(host)
                    host.view.frame = root.view.bounds
                    root.view.addSubview(host.view)
                    host.didMove(toParent: root)
                    root.view.layoutIfNeeded()
                    try await Task.sleep(nanoseconds: 32_000_000)
                    let format = UIGraphicsImageRendererFormat()
                    format.scale = 1
                    var bounds = root.view.bounds
                    if comparison != nil {
                        // Compare the shared viewport at one pixel per layout point.
                        if let viewport = viewports[filename] {
                            guard viewport.count == 2, viewport[0] > 0, viewport[1] > 0,
                                  CGFloat(viewport[0]) <= bounds.width, CGFloat(viewport[1]) <= bounds.height else {
                                throw CocoaError(.fileWriteUnknown, userInfo: [
                                    NSLocalizedDescriptionKey: "Viewport \(viewport) does not fit \(bounds.size) for \(filename)",
                                ])
                            }
                            bounds.size = CGSize(width: viewport[0], height: viewport[1])
                        } else {
                            bounds.size.height = min(bounds.height, 520)
                        }
                        format.preferredRange = .standard
                        format.opaque = true
                    }
                    var captureSucceeded = false
                    let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
                        captureSucceeded = root.view.drawHierarchy(in: root.view.bounds, afterScreenUpdates: true)
                    }
                    guard captureSucceeded, let data = image.pngData() else {
                        throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: name])
                    }
                    try data.write(to: outputDirectory.appendingPathComponent("\(filename)-\(appearance).png"))
                    host.willMove(toParent: nil)
                    host.view.removeFromSuperview()
                    host.removeFromParent()
                    count += 1
                }
            }
        }
        saveProgress("Rendered \(count) screenshots", in: outputDirectory)
        window.rootViewController = UIHostingController(rootView: Text("Rendered \(count) audit fixtures"))
        return count
    }

    private func registerParityFonts(includeSemibold: Bool) throws {
        let fonts = ["geist_regular", "geist_medium"] + (includeSemibold ? ["geist_semibold"] : [])
        for name in fonts {
            guard let font = Bundle.main.url(forResource: name, withExtension: "ttf"),
                  CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil) else {
                throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: name])
            }
        }
    }

    private func loadComparisonViewports() throws -> [String: [Int]] {
        guard let manifest = Bundle.main.url(forResource: "parity-plan", withExtension: "json") else {
            return [:]
        }
        struct Plan: Decodable {
            struct Component: Decodable {
                struct Variant: Decodable {
                    let variant: String
                    let status: String
                    let viewport: [Int]?
                }
                let shadcnComparisonViewport: [String: [Int]]?
                let platformCases: [String: [Variant]]?
            }
            let components: [String: Component]
        }
        let plan = try JSONDecoder().decode(Plan.self, from: Data(contentsOf: manifest))
        var viewports: [String: [Int]] = [:]
        for (component, config) in plan.components {
            if let viewport = config.shadcnComparisonViewport?["swiftui-ios"] {
                viewports[component] = viewport
            }
            for item in config.platformCases?["swiftui-ios"] ?? [] {
                viewports["\(component)-\(item.variant)-\(item.status)"] = item.viewport
            }
        }
        return viewports
    }

    private func loadPopoverCases() throws -> [PopoverAuditCase] {
        guard let manifest = Bundle.main.url(forResource: "parity-plan", withExtension: "json") else {
            return []
        }
        struct Plan: Decodable {
            struct Components: Decodable {
                struct Popover: Decodable { let platformCases: [String: [PopoverAuditCase]] }
                let popover: Popover
            }
            let components: Components
        }
        let plan = try JSONDecoder().decode(Plan.self, from: Data(contentsOf: manifest))
        guard let cases = plan.components.popover.platformCases["swiftui-ios"], !cases.isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return cases
    }

    private func capturePopover(
        _ item: PopoverAuditCase, dark: Bool, root: UIViewController, window: UIWindow, outputDirectory: URL
    ) async throws {
        try await captureFloatingPanel(filename: "popover-\(item.variant.rawValue)-\(item.status.rawValue)",
                                       isOpen: item.status.isOpen, viewport: item.viewport, dark: dark,
                                       root: root, window: window, outputDirectory: outputDirectory,
                                       content: PopoverScreenshotFixture(item: item))
    }

    private func captureFloatingPanel<Panel: View>(
        filename: String, isOpen: Bool, viewport: [Int], dark: Bool, root: UIViewController, window: UIWindow,
        outputDirectory: URL, content: Panel
    ) async throws {
        let name = "\(filename)-\(dark ? "dark" : "light")"
        let scheme: ColorScheme = dark ? .dark : .light
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        let host = UIHostingController(rootView: content
            .environment(\.colorScheme, scheme)
            .environment(\.layoutDirection, .leftToRight)
            .environment(\.locale, Locale(identifier: "en_US"))
            .environment(\.foundationPopoverFullViewport, true))
        root.addChild(host)
        host.view.frame = root.view.bounds
        root.view.addSubview(host.view)
        host.didMove(toParent: root)
        defer {
            host.willMove(toParent: nil)
            host.view.removeFromSuperview()
            host.removeFromParent()
        }
        root.view.layoutIfNeeded()
        try await Task.sleep(nanoseconds: 200_000_000)

        let surfaces = window.windowScene?.windows.filter {
            $0 !== window && !$0.isHidden && $0.windowLevel.rawValue == window.windowLevel.rawValue + 1
        } ?? []
        guard surfaces.count == (isOpen ? 1 : 0),
              viewport.count == 2,
              viewport[0] == Int(root.view.bounds.width),
              viewport[1] > 0, viewport[1] <= Int(root.view.bounds.height) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "Unexpected viewport or panel for \(name)"])
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        format.opaque = true
        let size = CGSize(width: CGFloat(viewport[0]), height: CGFloat(viewport[1]))
        var rendered = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            rendered = root.view.drawHierarchy(in: root.view.bounds, afterScreenUpdates: true)
            for surface in surfaces {
                let overlayFormat = UIGraphicsImageRendererFormat()
                overlayFormat.scale = 1
                overlayFormat.preferredRange = .standard
                let overlay = UIGraphicsImageRenderer(size: size, format: overlayFormat).image { _ in
                    rendered = surface.drawHierarchy(in: surface.bounds, afterScreenUpdates: true) && rendered
                }
                overlay.draw(at: .zero)
            }
        }
        guard rendered, let data = image.pngData() else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: name])
        }
        try data.write(to: outputDirectory.appendingPathComponent(name + ".png"))
    }
}

private struct MessageScrollerTouchFixture: View {
    @State private var count = 50
    @State private var followsLatest = true

    var body: some View {
        VStack(spacing: 0) {
            Text(followsLatest ? "Following latest" : "Reading history")
            Text("Message count: \(count)")
            Button("Append four messages") { count += 4 }
                .padding(.vertical, 8)

            Text("Viewport start")
            MessageScroller(revision: count, followsLatest: $followsLatest) {
                ForEach(1...count, id: \.self) { number in
                    Text("Message \(number)")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 32)
                }
            }
            .frame(width: 280, height: 220)
            Text("Viewport end")
        }
        .shadcnTheme(Theme(preset: .nova))
    }
}

@MainActor
private final class SheetAnimationState: ObservableObject {
    @Published var presented = false
    private let markTrigger: () -> Void
    private var waiting = false
    private var measuring = false
    private var marked = false

    init(markTrigger: @escaping () -> Void) {
        self.markTrigger = markTrigger
    }

    func appeared() {
        guard measuring, !marked else { return }
        marked = true
        markTrigger()
    }

    func waitForCapture() async {
        guard !waiting else { return }
        waiting = true
        do {
            let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                         appropriateFor: nil, create: true)
            let warm = documents.appendingPathComponent("warm-sheet")
            let ready = documents.appendingPathComponent("sheet-warmed")
            let capture = documents.appendingPathComponent("open-sheet")
            while !Task.isCancelled {
                if FileManager.default.fileExists(atPath: warm.path) {
                    try FileManager.default.removeItem(at: warm)
                    presented = true
                    try await Task.sleep(nanoseconds: 800_000_000)
                    presented = false
                    try await Task.sleep(nanoseconds: 800_000_000)
                    try Data().write(to: ready, options: .atomic)
                }
                if FileManager.default.fileExists(atPath: capture.path) {
                    measuring = true
                    presented = true
                    return
                }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
        } catch {
            print("Sheet animation command failed: \(error)")
        }
    }
}

private struct SheetAnimationFixture: View {
    @ObservedObject var state: SheetAnimationState

    var body: some View {
        Button("Edit profile") { state.presented = true }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(Sheet(isPresented: $state.presented, title: "Profile") {
                Text("Update your profile details.").onAppear(perform: state.appeared)
            })
            .onAppear { Task { await state.waitForCapture() } }
    }
}

private struct PopoverAuditCase: Decodable {
    enum Variant: String, Decodable { case `default`, basic, alignments, form, rtl }
    enum Status: String, Decodable {
        case initial, open
        case keyboardFocused = "keyboard-focused"
        case keyboardActivated = "keyboard-activated"

        var isOpen: Bool { self == .open || self == .keyboardActivated }
    }

    let variant: Variant
    let status: Status
    let viewport: [Int]
}

private struct PopoverScreenshotFixture: View {
    let item: PopoverAuditCase
    @Environment(\.colorScheme) private var scheme
    @State private var active: String?
    @State private var width = "100%"
    @State private var maxWidth = "300px"
    @State private var height = "25px"
    @State private var maxHeight = "none"

    init(item: PopoverAuditCase) {
        self.item = item
        let first = item.variant == .alignments ? "Start" : item.variant == .rtl ? "يسار" :
            item.variant == .default ? "Open popover" : "Open Popover"
        _active = State(initialValue: item.status.isOpen ? first : nil)
    }

    private var palette: Palette { Theme().palette(for: scheme) }
    private var dark: Bool { scheme == .dark }

    var body: some View {
        Group {
            switch item.variant {
            case .default:
                trigger("Open popover", width: 320, alignment: .center) { form(twoFields: false) }
            case .basic:
                trigger("Open Popover", width: 288, alignment: .start) { heading() }
            case .form:
                trigger("Open Popover", width: 256, alignment: .start) { form(twoFields: true) }
            case .alignments:
                HStack(spacing: 24) {
                    aligned("Start", alignment: .start)
                    aligned("Center", alignment: .center)
                    aligned("End", alignment: .end)
                }
            case .rtl:
                VStack(spacing: 16) {
                    HStack(spacing: 8) {
                        rtl("يسار", edge: .leading, triggerWidth: 48)
                        rtl("أعلى", edge: .bottom, triggerWidth: 47)
                        rtl("أسفل", edge: .top, triggerWidth: 53)
                        rtl("يمين", edge: .trailing, triggerWidth: 50)
                    }
                    HStack(spacing: 8) {
                        rtl("بداية السطر", edge: .trailing, triggerWidth: 85)
                        rtl("نهاية السطر", edge: .leading, triggerWidth: 85)
                    }
                }
                .frame(maxWidth: .infinity)
                // The open example is cropped farther right to keep its entire panel in frame.
                .offset(x: item.status.isOpen ? -40 : 0)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.background)
        .ignoresSafeArea()
        .shadcnTheme(Theme(preset: .nova))
    }

    private func aligned(_ title: String, alignment: PopoverAlignment) -> some View {
        trigger(title, width: 160, alignment: alignment, compact: true) {
            Text("Aligned to \(title.lowercased())")
                .font(.custom("Geist-Regular", size: 14))
                .frame(height: 20)
        }
    }

    private func rtl(_ title: String, edge: Edge, triggerWidth: CGFloat) -> some View {
        trigger(title, width: 288, alignment: .center, edge: edge, rightToLeft: true, minimumTriggerWidth: triggerWidth) {
            heading(rightToLeft: true)
        }
    }

    private func trigger<Panel: View>(
        _ title: String,
        width: CGFloat,
        alignment: PopoverAlignment,
        compact: Bool = false,
        edge: Edge = .top,
        rightToLeft: Bool = false,
        minimumTriggerWidth: CGFloat? = nil,
        @ViewBuilder panel: @escaping () -> Panel
    ) -> some View {
        let open = Binding(get: { active == title }, set: { shown in
            if shown { active = title } else if active == title { active = nil }
        })
        let focus = item.status == .keyboardFocused
        let height: CGFloat = compact ? 28 : 32
        let radius: CGFloat = compact ? 8 : 10
        let shape = RoundedRectangle(cornerRadius: radius)
        let mutedTrigger = open.wrappedValue && (item.variant != .default || item.status != .open)
        let fill = dark ? (mutedTrigger ? grey(28) : palette.novaDarkOutlineFill) : (open.wrappedValue ? grey(245) : .white)
        return Group {
            if item.variant == .default && item.status == .initial {
                Button {
                    open.wrappedValue.toggle()
                } label: {
                    Text(title)
                        .font(.custom("Geist-Medium", size: 14, relativeTo: .subheadline))
                        .foregroundColor(dark ? palette.foreground : .black)
                }
                .buttonStyle(Shadcn.ButtonStyle(.outline))
                // Position the visual border, centered within the 44-point hit target, at the canvas inset.
                .padding(.top, -(44 - 32) / 2)
            } else {
                Button {
                    open.wrappedValue.toggle()
                } label: {
                    Text(title)
                        .font(rightToLeft ? .system(size: 14) : .custom("Geist-Medium", size: compact ? 12.8 : 14))
                        .foregroundColor(dark ? palette.foreground : .black)
                        .padding(.horizontal, 11)
                        .frame(minWidth: minimumTriggerWidth)
                        .frame(height: height)
                        .background(shape.fill(fill))
                        .overlay(shape.strokeBorder(focus && !dark ? grey(161) : dark ? grey(46) : grey(229)))
                        .overlay(
                            RoundedRectangle(cornerRadius: radius + 1.5)
                                .strokeBorder(focus ? (dark ? grey(63) : grey(208)) : .clear, lineWidth: 3)
                                .padding(-3).allowsHitTesting(false)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .modifier(PopoverAuditTriggerFocus(requestFocus: focus))
        .modifier(Popover(isPresented: open, arrowEdge: edge, alignment: alignment, width: width) {
            panel()
        })
        .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
    }

    private func heading(rightToLeft: Bool = false, compactTitle: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: compactTitle ? 8 : 2) {
            Text(rightToLeft ? "الأبعاد" : "Dimensions")
                .font(rightToLeft ? .system(size: 14) : .custom("Geist-Medium", size: 14))
                .foregroundColor(dark ? palette.foreground : .black)
                .frame(height: compactTitle ? 14 : 20)
                .accessibilityAddTraits(.isHeader)
            Text(rightToLeft ? "تعيين الأبعاد للطبقة." : "Set the dimensions for the layer.")
                .font(rightToLeft ? .system(size: 14) : .custom("Geist-Regular", size: 14))
                .foregroundColor(palette.mutedForeground)
                .frame(height: 20)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func form(twoFields: Bool) -> some View {
        VStack(alignment: .leading, spacing: twoFields ? 10 : 16) {
            heading(compactTitle: !twoFields)
            VStack(spacing: twoFields ? 16 : 8) {
                dimension("Width", value: $width, twoFields: twoFields, focused: true)
                if !twoFields {
                    dimension("Max. width", value: $maxWidth, twoFields: twoFields)
                }
                dimension("Height", value: $height, twoFields: twoFields)
                if !twoFields {
                    dimension("Max. height", value: $maxHeight, twoFields: twoFields)
                }
            }
        }
    }

    private func dimension(_ label: String, value: Binding<String>, twoFields: Bool, focused: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        return HStack(spacing: 16) {
            Text(label)
                .font(.custom("Geist-Medium", size: 14))
                .foregroundColor(dark ? palette.foreground : .black)
                .frame(width: twoFields ? 64 : 89, alignment: .leading)
                .accessibilityHidden(true)
            PopoverAuditTextField(label: label, value: value, requestFocus: focused)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity)
                .frame(height: 32)
                .background(shape.fill(dark ? grey(33) : .white))
                .overlay(shape.strokeBorder(focused ? (dark ? grey(69) : grey(161)) : dark ? grey(69) : grey(229)))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(focused ? (dark ? grey(66) : grey(208)) : .clear, lineWidth: 3)
                        .padding(-3).allowsHitTesting(false)
                )
        }
    }

    private func grey(_ value: Double) -> Color {
        Color(.sRGB, red: value / 255, green: value / 255, blue: value / 255, opacity: 1)
    }
}

private struct PopoverAuditTriggerFocus: ViewModifier {
    let requestFocus: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 17, *) {
            content.modifier(KeyboardFocus(requestFocus: requestFocus))
        } else {
            content
        }
    }

    @available(iOS 17, *)
    private struct KeyboardFocus: ViewModifier {
        let requestFocus: Bool
        @FocusState private var focused: Bool

        func body(content: Content) -> some View {
            content.focusable()
                .focused($focused)
                .focusEffectDisabled()
                .onAppear { if requestFocus { focused = true } }
        }
    }
}

private struct PopoverAuditTextField: UIViewRepresentable {
    let label: String
    @Binding var value: String
    let requestFocus: Bool

    func makeCoordinator() -> Coordinator { Coordinator(value: $value) }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.font = UIFont(name: "Geist-Regular", size: 16) ?? UIFont.systemFont(ofSize: 16)
        field.textColor = .label
        field.accessibilityLabel = label
        field.tintColor = .clear
        // The audit viewport represents hardware-keyboard entry and keeps the software keyboard out of frame.
        field.inputView = UIView()
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        if requestFocus {
            DispatchQueue.main.async { [weak field] in
                if field?.window != nil { field?.becomeFirstResponder() }
            }
        }
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.value = $value
        if field.text != value { field.text = value }
    }

    @MainActor final class Coordinator: NSObject {
        var value: Binding<String>
        init(value: Binding<String>) { self.value = value }

        @objc func changed(_ field: UITextField) { value.wrappedValue = field.text ?? "" }
    }
}

private struct TabsInitialScreenshotFixture: View {
    @Environment(\.colorScheme) private var scheme
    @State private var selection = "home"

    var body: some View {
        let theme = Theme(preset: .nova)
        Tabs([
            Choice("Home", value: "home"),
            Choice("Disabled", value: "settings", isEnabled: false),
        ], selection: $selection) { _ in
            EmptyView()
        }
        .shadcnTheme(theme)
        .padding(.horizontal, 24)
        // The 32-point rail is centered inside its 44-point touch targets.
        .padding(.top, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette(for: scheme).background)
        .ignoresSafeArea()
    }
}

@available(iOS 16, *)
private struct ButtonTypographyProbe: View {
    @Environment(\.font) private var font
    let report: (Font?) -> Void

    var body: some View {
        report(font)
        return Text("Button")
    }

    static func verifyDynamicType() throws {
        let sizes: [(Shadcn.ButtonStyle.Size, CGFloat)] = [
            (.extraSmall, 12), (.small, 12.8), (.regular, 14), (.large, 14),
        ]
        for (size, points) in sizes {
            let standard = try font(for: size, category: .large)
            let expectedFont = Font.system(size: points, weight: .medium)
            guard let expectedWidth = labelWidth(font: expectedFont),
                  let standardWidth = labelWidth(font: standard), standardWidth == expectedWidth else {
                throw CocoaError(.validationMissingMandatoryProperty, userInfo: [
                    NSLocalizedDescriptionKey: "Button size \(size) did not preserve its default label width",
                ])
            }
            var previousWidth = standardWidth
            for category: DynamicTypeSize in [.xLarge, .xxLarge, .accessibility5] {
                let enlarged = try font(for: size, category: category)
                guard let enlargedWidth = labelWidth(font: enlarged), enlargedWidth > previousWidth else {
                    throw CocoaError(.validationMissingMandatoryProperty, userInfo: [
                        NSLocalizedDescriptionKey: "Button size \(size) did not grow at \(category) (previous width \(previousWidth) px)",
                    ])
                }
                previousWidth = enlargedWidth
            }
        }

        guard let standardButtonWidth = paddedWidth(category: .large),
              let enlargedButtonWidth = paddedWidth(category: .xLarge),
              enlargedButtonWidth > standardButtonWidth else {
            throw CocoaError(.validationMissingMandatoryProperty, userInfo: [
                NSLocalizedDescriptionKey: "Button horizontal padding did not grow at xLarge",
            ])
        }
    }

    private static func font(for size: Shadcn.ButtonStyle.Size, category: DynamicTypeSize) throws -> Font {
        var measured: Font?
        let button = Button {} label: { ButtonTypographyProbe { measured = $0 } }
            .buttonStyle(Shadcn.ButtonStyle(size: size))
            .dynamicTypeSize(category)
            .fixedSize()
        guard ImageRenderer(content: button).cgImage != nil, let measured else {
            throw CocoaError(.coderValueNotFound, userInfo: [
                NSLocalizedDescriptionKey: "Could not measure the Button font for size \(size)",
            ])
        }
        return measured
    }

    private static func labelWidth(font: Font) -> Int? {
        renderedWidth(of: Text("Button").font(font))
    }

    private static func paddedWidth(category: DynamicTypeSize) -> Int? {
        let button = Button {} label: { Color.clear.frame(width: 80, height: 16) }
            .buttonStyle(Shadcn.ButtonStyle(size: .regular))
            .dynamicTypeSize(category)
            .fixedSize()
        return renderedWidth(of: button)
    }

    private static func renderedWidth(of view: some View) -> Int? {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        return renderer.cgImage?.width
    }
}

private struct ButtonInitialScreenshotFixture: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = Theme(preset: .nova)
        HStack(spacing: 2) {
            Button("Button") {}
                .buttonStyle(Shadcn.ButtonStyle(.outline))
            Button {} label: {
                Path { path in
                    path.move(to: CGPoint(x: 8, y: 12.67))
                    path.addLine(to: CGPoint(x: 8, y: 3.33))
                    path.move(to: CGPoint(x: 3.33, y: 8))
                    path.addLine(to: CGPoint(x: 8, y: 3.33))
                    path.addLine(to: CGPoint(x: 12.67, y: 8))
                }
                .stroke(style: StrokeStyle(lineWidth: 1.33, lineCap: .round, lineJoin: .round))
                .frame(width: 16, height: 16)
            }
            .buttonStyle(Shadcn.ButtonStyle(.outline, size: .icon))
            .accessibilityLabel("Arrow up")
        }
        .shadcnTheme(theme)
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette(for: scheme).background)
        .ignoresSafeArea()
    }
}

private struct BadgeInitialScreenshotFixture: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = Theme(preset: .nova)
        return HStack(spacing: 8) {
            Badge { Text("Badge") }
            Badge(.secondary) { Text("Secondary") }
            Badge(.destructive) { Text("Destructive") }
            Badge(.outline) { Text("Outline") }
        }
        .shadcnTheme(theme)
        .padding(.top, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.palette(for: scheme).background)
        .ignoresSafeArea()
    }
}

private struct SeparatorInitialScreenshotFixture: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = Theme(preset: .nova)
        let palette = theme.palette(for: scheme)
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("shadcn/ui")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(palette.foreground)
                Text("The Foundation for your Design System")
                    .foregroundColor(palette.mutedForeground)
                    .frame(minHeight: 20)
            }
            Separator()
            Text("A set of beautifully designed components that you can customize, extend, and build on.")
                .foregroundColor(palette.foreground)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 14))
        .frame(width: 384, alignment: .leading)
        .shadcnTheme(theme)
        .padding(.leading, 18)
        .padding(.top, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.background)
        .ignoresSafeArea()
    }
}

private struct ThemePresetScreenshotFixture: View {
    @Environment(\.colorScheme) private var scheme
    let preset: StylePreset

    var body: some View {
        let theme = Theme(preset: preset)
        ThemePresetSample()
            .frame(width: 360)
            .shadcnTheme(theme)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.palette(for: scheme).background)
            .ignoresSafeArea()
    }
}

private struct CarouselScreenshotFixture: View {
    @Environment(\.colorScheme) private var scheme
    @State private var selection = 0
    let rightToLeft: Bool

    private let arabicPageNumbers = ["١", "٢", "٣", "٤", "٥"]

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        let theme = Theme(preset: .nova, light: light)
        return Carousel(pageCount: 5, selection: $selection, navigation: .sides) { index in
            Card {
                Text(rightToLeft ? arabicPageNumbers[index] : String(index + 1))
                    .font(.system(size: 36, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 312)
            }
            .padding(4)
        }
        .frame(width: 432)
        .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
        .shadcnTheme(theme)
        .offset(x: -32)
        .padding(.top, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette(for: scheme).background)
        .ignoresSafeArea()
    }

}

private struct ToastScreenshotFixture: View {
    enum Example: String, CaseIterable {
        case defaultInitial = "default-initial"
        case defaultVisible = "default-visible"
        case typesInitial = "types-initial"
        case typesSuccess = "types-success"
        case typesError = "types-error"

        var showsTypes: Bool { self != .defaultInitial && self != .defaultVisible }
    }

    @Environment(\.colorScheme) private var scheme
    @StateObject private var toasts: ToastState
    let example: Example

    init(example: Example) {
        self.example = example
        let toasts = ToastState()
        switch example {
        case .defaultVisible: Self.showEvent(in: toasts)
        case .typesSuccess: toasts.show("", message: "Event has been created.", variant: .success, durationMilliseconds: 0)
        case .typesError: toasts.show("", message: "The event could not be created.", variant: .error, durationMilliseconds: 0)
        default: break
        }
        _toasts = StateObject(wrappedValue: toasts)
    }

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        let theme = Theme(preset: .nova, light: light)
        return Group {
            if example.showsTypes {
                HStack(spacing: 8) {
                    typeButton("Default", message: "Event has been created.")
                    typeButton("Success", message: "Event has been created.", variant: .success)
                    typeButton("Info", message: "Be at the area 10 minutes before the event time.", variant: .info)
                    typeButton("Warning", message: "Event start time cannot be earlier than 8am.", variant: .warning)
                    typeButton("Error", message: "The event could not be created.", variant: .error)
                }
            } else {
                Button("Show Toast") { Self.showEvent(in: toasts) }
                    .buttonStyle(Shadcn.ButtonStyle(.outline, size: .regular))
            }
        }
        .padding(.leading, 24)
        .padding(.top, 18)
        .frame(width: 720, height: 520, alignment: .topLeading)
        .modifier(Toaster(state: toasts))
        .shadcnTheme(theme)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette(for: scheme).background)
        .ignoresSafeArea()
    }

    private func typeButton(_ title: String, message: String, variant: ToastVariant? = nil) -> some View {
        Button(title) { toasts.show("", message: message, variant: variant, durationMilliseconds: 0) }
            .buttonStyle(Shadcn.ButtonStyle(.outline, size: .regular))
    }

    private static func showEvent(in toasts: ToastState) {
        toasts.show("Event created", message: "Sunday, December 3 at 9:00 AM", durationMilliseconds: 0,
                    action: ToastAction("Undo") {})
    }
}

private struct SelectScreenshotFixture: View {
    enum Example: String, CaseIterable { case `default`, groups, disabled, rtl }

    @Environment(\.colorScheme) private var scheme
    let example: Example

    private var groups: [ChoiceGroup<String>] {
        if example == .rtl {
            return [
                .init("الفواكه", choices: [.init("تفاح", value: "apple"), .init("موز", value: "banana")]),
                .init("الخضروات", choices: [.init("جزر", value: "carrot")]),
            ]
        }
        let fruits = ChoiceGroup("Fruits", choices: [
            Choice("Apple", value: "apple"), Choice("Banana", value: "banana"),
        ])
        if example == .groups {
            return [fruits, .init("Vegetables", choices: [.init("Carrot", value: "carrot")])]
        }
        return [fruits]
    }

    var body: some View {
        let theme = Theme(preset: .nova)
        let rightToLeft = example == .rtl
        return Select(rightToLeft ? "اختر فاكهة" : "Select a fruit", groups: groups,
                                selection: .constant(nil as String?))
            .disabled(example == .disabled)
            .frame(width: rightToLeft ? 128 : 192)
            .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
            .shadcnTheme(theme)
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.palette(for: scheme).background)
            .ignoresSafeArea()
    }
}

private struct ComboboxScreenshotFixture: View {
    enum Example: String, CaseIterable { case `default`, groups, disabled }

    @Environment(\.colorScheme) private var scheme
    let example: Example

    var body: some View {
        let theme = Theme(preset: .nova)
        return Group {
            if example == .groups {
                Combobox("Select a timezone", groups: [
                    .init("Americas", choices: ["(GMT-5) New York", "(GMT-8) Los Angeles"].map { Choice($0, value: $0) }),
                    .init("Europe", choices: ["(GMT+0) London", "(GMT+1) Paris"].map { Choice($0, value: $0) }),
                    .init("Asia/Pacific", choices: ["(GMT+9) Tokyo", "(GMT+8) Shanghai"].map { Choice($0, value: $0) }),
                ], selection: .constant(nil))
            } else {
                Combobox("Select a framework",
                                   choices: ["Next.js", "SvelteKit", "Nuxt.js", "Remix", "Astro"].map {
                                       Choice($0, value: $0)
                                   }, selection: .constant(nil))
                    .disabled(example == .disabled)
            }
        }
        .frame(width: 672)
        .shadcnTheme(theme)
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette(for: scheme).background)
        .ignoresSafeArea()
    }
}

private struct NavigationMenuScreenshotFixture: View {
    @Environment(\.colorScheme) private var scheme
    let rightToLeft: Bool

    var body: some View {
        let theme = Theme(preset: .nova)
        NavigationMenu(items: [
            .group(.init(id: "start", title: rightToLeft ? "البدء" : "Getting started",
                         actions: [.init(id: "intro", title: rightToLeft ? "مقدمة" : "Introduction") {}])),
            .group(.init(id: "icons", title: rightToLeft ? "مع أيقونة" : "With Icon",
                         actions: [.init(id: "resources", title: rightToLeft ? "الموارد" : "Resources") {}])),
            .link(id: "docs", title: rightToLeft ? "الوثائق" : "Docs", destination: URL(string: "https://ui.shadcn.com/docs")!),
        ])
        .frame(width: rightToLeft ? 216 : 320)
        .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
        .shadcnTheme(theme)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette(for: scheme).background)
        .ignoresSafeArea()
    }
}

private struct MenubarScreenshotFixture: View {
    @Environment(\.colorScheme) private var scheme
    let rightToLeft: Bool

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        let theme = Theme(preset: .nova, light: light)
        let titles = rightToLeft ? ["ملف", "تعديل", "عرض", "الملفات الشخصية"] : ["File", "Edit", "View", "Profiles"]
        let groups = titles.map { MenuGroup(id: $0, title: $0, actions: []) }
        return Menubar {
            FoundationMenuGroups(groups: groups, spacing: 6, novaStyle: .novaMenubar)
                .frame(width: 282, alignment: .leading)
        }
        .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
        .shadcnTheme(theme)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette(for: scheme).background)
        .ignoresSafeArea()
    }
}

private struct CalendarScreenshotFixture: View {
    enum Example: String, CaseIterable { case `default`, basic, caption, range, rtl }

    private static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        value.firstWeekday = 1
        return value
    }

    private static func date(_ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day))!
    }

    @Environment(\.colorScheme) private var scheme
    @State private var selection: Date?
    @State private var range: CalendarRange? = .init(start: Self.date(1, 12), end: Self.date(2, 11))
    let example: Example

    init(example: Example) {
        self.example = example
        _selection = State(initialValue: example == .default || example == .rtl ? Self.date(11, 27) : nil)
    }

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        light.primary = .black
        let theme = Theme(preset: .nova, light: light)
        let rightToLeft = example == .rtl
        return calendarView
            .frame(width: 324)
            .environment(\.calendar, Self.calendar)
            .environment(\.locale, Locale(identifier: rightToLeft ? "ar_SA@numbers=latn" : "en_US"))
            .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
            .shadcnTheme(theme)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.palette(for: scheme).background)
            .ignoresSafeArea()
    }

    @ViewBuilder
    private var calendarView: some View {
        if example == .range {
            Shadcn.Calendar(range: $range, initialMonth: Self.date(1, 1), numberOfMonths: 2)
        } else {
            Shadcn.Calendar(selection: $selection, captionLayout: example == .basic ? .label : .dropdown,
                               referenceDate: Self.date(11, 27))
        }
    }
}

private struct SheetScreenshotFixture: View {
    @Environment(\.colorScheme) private var scheme
    @State private var isOpen: Bool
    @State private var name = "Pedro Duarte"
    @State private var username: String
    private let rightToLeft: Bool

    init(isOpen: Bool, rightToLeft: Bool = false) {
        self.rightToLeft = rightToLeft
        _isOpen = State(initialValue: isOpen)
        _username = State(initialValue: rightToLeft ? "peduarte" : "@peduarte")
    }

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        light.primary = .black
        let theme = Theme(preset: .nova, light: light)
        let palette = theme.palette(for: scheme)

        return Button(rightToLeft ? "فتح" : "Open") { isOpen = true }
            .buttonStyle(Shadcn.ButtonStyle(.outline))
            .padding(.top, 18)
            .padding(.horizontal, 24)
            .frame(width: 720, height: 520, alignment: .topLeading)
            .background(palette.background)
            .environment(\.layoutDirection, .leftToRight)
            .modifier(Sheet(
                isPresented: $isOpen, title: rightToLeft ? "تعديل الملف الشخصي" : "Edit profile",
                description: rightToLeft ? "قم بإجراء تغييرات على ملفك الشخصي هنا. انقر حفظ عند الانتهاء."
                    : "Make changes to your profile here. Click save when you're done.",
                side: .trailing
            ) {
                VStack(spacing: 8) {
                    Button {
                        isOpen = false
                    } label: {
                        Text(rightToLeft ? "حفظ التغييرات" : "Save changes").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(Shadcn.ButtonStyle(.primary))
                    Button {
                        isOpen = false
                    } label: {
                        Text(rightToLeft ? "إغلاق" : "Close").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(Shadcn.ButtonStyle(.outline))
                }
            } content: {
                VStack(alignment: .leading, spacing: 24) {
                    Field(rightToLeft ? "الاسم" : "Name") {
                        Input(rightToLeft ? "الاسم" : "Name", text: $name)
                            .font(.custom("Geist-Regular", size: 16))
                    }
                    Field(rightToLeft ? "اسم المستخدم" : "Username") {
                        Input(rightToLeft ? "اسم المستخدم" : "Username", text: $username)
                            .font(.custom("Geist-Regular", size: 16))
                    }
                }
                .font(.custom("Geist-Regular", size: 14))
            })
            .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
            .environment(\.locale, Locale(identifier: rightToLeft ? "ar" : "en_US"))
            .shadcnTheme(theme)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(palette.background)
            .ignoresSafeArea()
    }
}

private struct SheetNoCloseScreenshotFixture: View {
    @Environment(\.colorScheme) private var scheme
    @State private var isOpen: Bool

    init(isOpen: Bool) {
        _isOpen = State(initialValue: isOpen)
    }

    var body: some View {
        let theme = Theme(preset: .nova)
        let background = theme.palette(for: scheme).background
        Button("Open Sheet") { isOpen = true }
            .buttonStyle(Shadcn.ButtonStyle(.outline))
            .padding(.top, 18)
            .padding(.horizontal, 24)
            .frame(width: 720, height: 520, alignment: .topLeading)
            .background(background)
            .modifier(Sheet(
                isPresented: $isOpen, title: "No Close Button",
                description: "This sheet doesn't have a close button in the top-right corner. Click outside to close.",
                side: .trailing
            ) { EmptyView() }.showCloseButton(false))
            .shadcnTheme(theme)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(background)
            .ignoresSafeArea()
    }
}

private struct SheetSidesScreenshotFixture: View {
    enum Side: String, CaseIterable {
        case top, right, bottom, left

        var edge: Edge {
            switch self {
            case .top: return .top
            case .right: return .trailing
            case .bottom: return .bottom
            case .left: return .leading
            }
        }
    }

    @Environment(\.colorScheme) private var scheme
    @State private var selected: Side
    @State private var isOpen: Bool

    private let paragraph = """
        Lorem ipsum dolor sit amet, consectetur adipiscing elit. Sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. \
        Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris nisi ut aliquip ex ea commodo consequat. \
        Duis aute irure dolor in reprehenderit in voluptate velit esse cillum dolore eu fugiat nulla pariatur. \
        Excepteur sint occaecat cupidatat non proident, sunt in culpa qui officia deserunt mollit anim id est laborum.
        """

    init(open: Side?) {
        _selected = State(initialValue: open ?? .top)
        _isOpen = State(initialValue: open != nil)
    }

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        light.primary = .black
        let theme = Theme(preset: .nova, light: light)
        let palette = theme.palette(for: scheme)

        return HStack(spacing: 8) {
            ForEach(Side.allCases, id: \.self) { side in
                Button(side.rawValue.capitalized) {
                    selected = side
                    isOpen = true
                }
                .buttonStyle(Shadcn.ButtonStyle(.outline))
            }
        }
        .padding(.top, 18)
        .padding(.horizontal, 24)
        .frame(width: 720, height: 520, alignment: .topLeading)
        .background(palette.background)
        .modifier(Sheet(
            isPresented: $isOpen, title: "Edit profile",
            description: "Make changes to your profile here. Click save when you're done.", side: selected.edge
        ) {
            VStack(spacing: 8) {
                Button {
                    isOpen = false
                } label: {
                    Text("Save changes").frame(maxWidth: .infinity)
                }
                .buttonStyle(Shadcn.ButtonStyle(.primary))
                Button {
                    isOpen = false
                } label: {
                    Text("Cancel").frame(maxWidth: .infinity)
                }
                .buttonStyle(Shadcn.ButtonStyle(.outline))
            }
        } content: {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(0..<10) { _ in
                    Text(paragraph)
                        .font(.custom("Geist-Regular", size: 14))
                        .lineSpacing(4)
                }
            }
        }
        .maximumPanelHeight(selected == .top || selected == .bottom ? 260 : 520))
        .shadcnTheme(theme)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.background)
        .ignoresSafeArea()
    }
}

private struct DialogScreenshotFixture: View {
    @Environment(\.colorScheme) private var scheme
    @State private var isOpen: Bool
    @State private var name = "Pedro Duarte"
    @State private var username = "@peduarte"

    init(isOpen: Bool) {
        _isOpen = State(initialValue: isOpen)
    }

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        light.primary = .black
        let theme = Theme(preset: .nova, light: light)
        let palette = theme.palette(for: scheme)

        return Button("Open Dialog") { isOpen = true }
            .buttonStyle(Shadcn.ButtonStyle(.outline))
            .padding(.top, 18)
            .padding(.horizontal, 24)
            .frame(width: 720, height: 520, alignment: .topLeading)
            .background(palette.background)
            .modifier(Dialog(
                isPresented: $isOpen, title: "Edit profile",
                description: "Make changes to your profile here. Click save when you're done.", presentation: .centered
            ) {
                HStack(spacing: 8) {
                    Button("Cancel") { isOpen = false }
                        .buttonStyle(Shadcn.ButtonStyle(.outline))
                    Button("Save changes") { isOpen = false }
                        .buttonStyle(Shadcn.ButtonStyle(.primary))
                }
            } content: {
                VStack(alignment: .leading, spacing: 16) {
                    Field("Name") {
                        Input("Name", text: $name)
                            .font(.custom("Geist-Regular", size: 16))
                    }
                    Field("Username") {
                        Input("Username", text: $username)
                            .font(.custom("Geist-Regular", size: 16))
                    }
                }
                .font(.custom("Geist-Regular", size: 14))
            })
            .shadcnTheme(theme)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(palette.background)
            .ignoresSafeArea()
    }
}

private struct DrawerSlotsTouchFixture: View {
    @State private var isOpen = false
    @State private var closeRequests = 0
    @State private var dismissals = 0

    private var presentation: Binding<Bool> {
        Binding(get: { isOpen }, set: { open in
            if !open {
                closeRequests += 1
                if closeRequests == 1 { return }
            }
            isOpen = open
        })
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack {
                DrawerTrigger("Open delivery drawer", isPresented: presentation, variant: .secondary)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, 64)
            .modifier(Drawer(
                isPresented: presentation, title: "Pick a delivery time",
                description: "Delivery options", closeTitle: "Close drawer",
                onDismiss: { dismissals += 1 }, actions: {
                    DrawerClose("Cancel delivery")
                }
            ) {
                Text("As soon as possible")
            })
            VStack(alignment: .trailing) {
                Text("Drawer requests: \(closeRequests)")
                Text("Drawer dismissals: \(dismissals)")
            }
            .padding()
            .allowsHitTesting(false)
        }
        .shadcnTheme(.init(preset: .nova))
    }
}

private struct DrawerScreenshotFixture: View {
    private struct Delivery: Identifiable {
        let id: String
        let title: String
        let description: String
    }

    private let deliveries = [
        Delivery(id: "asap", title: "Standard delivery", description: "25–35 min · Driver assigned now"),
        Delivery(id: "5-00", title: "5:00 PM – 5:15 PM", description: "Prep starts at 4:45 PM"),
        Delivery(id: "5-30", title: "5:30 PM – 5:45 PM", description: "Good if you're heading home"),
        Delivery(id: "6-00", title: "6:00 PM – 6:15 PM", description: "Most popular · High demand"),
        Delivery(id: "6-30", title: "6:30 PM – 6:45 PM", description: "Last slot before kitchen closes"),
    ]

    @Environment(\.colorScheme) private var scheme
    @State private var isOpen: Bool
    @State private var selection = "asap"

    init(isOpen: Bool) {
        _isOpen = State(initialValue: isOpen)
    }

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        light.primary = .black
        let theme = Theme(preset: .rhea, light: light)
        let palette = theme.palette(for: scheme)
        return Button("Open Drawer") { isOpen = true }
            .buttonStyle(Shadcn.ButtonStyle(.secondary))
            .padding(.top, 18)
            .padding(.horizontal, 24)
            .frame(width: 720, height: 520, alignment: .topLeading)
            .background(palette.background)
            .modifier(Drawer(
                isPresented: $isOpen, title: "Pick a delivery time",
                description: "We'll prepare your order as soon as possible.", closeTitle: "Cancel"
            ) {
                Button {
                    isOpen = false
                } label: {
                    Text("Confirm Delivery Time").frame(maxWidth: .infinity)
                }
                .buttonStyle(Shadcn.ButtonStyle(.primary))
            } panel: {
                VStack(spacing: 8) {
                    ForEach(deliveries) { delivery in
                        deliveryRow(delivery, palette: palette)
                    }
                }
            })
            .shadcnTheme(theme)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(palette.background)
            .ignoresSafeArea()
    }

    private func deliveryRow(_ delivery: Delivery, palette: Palette) -> some View {
        let selected = selection == delivery.id
        let shape = RoundedRectangle(cornerRadius: 20)
        return Button {
            selection = delivery.id
        } label: {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(delivery.title).font(.system(size: 14, weight: .medium))
                        if delivery.id == "asap" {
                            Text("Fastest")
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(palette.secondary))
                        }
                    }
                    Text(delivery.description)
                        .font(.system(size: 14))
                        .foregroundColor(palette.mutedForeground)
                }
                Spacer(minLength: 8)
                Circle()
                    .fill(selected ? palette.card : palette.border)
                    .overlay(Circle().strokeBorder(selected ? palette.primary : .clear, lineWidth: 4))
                    .frame(width: 16, height: 16)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .padding(16)
            .foregroundColor(palette.foreground)
            .background(shape.fill(selected ? palette.secondary : palette.card))
            .overlay(shape.strokeBorder(palette.border))
            .contentShape(shape)
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct AlertDialogScreenshotFixture: View {
    enum Example: String, CaseIterable {
        case `default`, small, media, smallMedia = "small-media"

        var size: AlertDialog.Size {
            self == .small || self == .smallMedia ? .small : .regular
        }

        var trigger: String { self == .media ? "Share Project" : "Show Dialog" }

        var title: String {
            switch self {
            case .default: return "Are you absolutely sure?"
            case .small, .smallMedia: return "Allow accessory to connect?"
            case .media: return "Share this project?"
            }
        }

        var message: String {
            switch self {
            case .default: return "This action cannot be undone. This will permanently delete your account from our servers."
            case .small, .smallMedia: return "Do you want to allow the USB accessory to connect to this device?"
            case .media: return "Anyone with the link will be able to view and edit this project."
            }
        }

        var confirm: String {
            switch self {
            case .default: return "Continue"
            case .small, .smallMedia: return "Allow"
            case .media: return "Share"
            }
        }

        var cancel: String { size == .small ? "Don't allow" : "Cancel" }
    }

    @Environment(\.colorScheme) private var scheme
    @State private var isOpen: Bool
    let example: Example

    init(example: Example, isOpen: Bool) {
        self.example = example
        _isOpen = State(initialValue: isOpen)
    }

    var body: some View {
        let theme = Theme(preset: .nova)
        return Button(example.trigger) { isOpen = true }
            .buttonStyle(Shadcn.ButtonStyle(.outline))
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .frame(width: 720, height: 520, alignment: .topLeading)
            .background(theme.palette(for: scheme).background)
            .modifier(dialog)
            .shadcnTheme(theme)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.palette(for: scheme).background)
            .ignoresSafeArea()
    }

    private var dialog: AlertDialog {
        switch example {
        case .default, .small:
            return AlertDialog(
                isPresented: $isOpen, title: example.title, message: example.message,
                size: example.size, confirmTitle: example.confirm, cancelTitle: example.cancel, onConfirm: {}
            )
        case .media, .smallMedia:
            return AlertDialog(
                isPresented: $isOpen, title: example.title, message: example.message,
                size: example.size, confirmTitle: example.confirm, cancelTitle: example.cancel, onConfirm: {}
            ) {
                Group {
                    if example == .media {
                        Image(systemName: "plus.circle").font(.system(size: 24))
                    } else {
                        Self.bluetooth
                    }
                }
                .accessibilityHidden(true)
            }
        }
    }

    static var bluetooth: some View {
        Path { path in
            path.move(to: CGPoint(x: 7, y: 7))
            path.addLine(to: CGPoint(x: 17, y: 17))
            path.addLine(to: CGPoint(x: 12, y: 22))
            path.addLine(to: CGPoint(x: 12, y: 2))
            path.addLine(to: CGPoint(x: 17, y: 7))
            path.addLine(to: CGPoint(x: 7, y: 17))
        }
        .stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        .frame(width: 24, height: 24)
    }
}

private struct AlertDialogRTLScreenshotFixture: View {
    @Environment(\.colorScheme) private var scheme
    @State private var isOpen: Bool
    @State private var size: AlertDialog.Size

    init(initialPanel: AlertDialog.Size?) {
        _isOpen = State(initialValue: initialPanel != nil)
        _size = State(initialValue: initialPanel ?? .regular)
    }

    var body: some View {
        let theme = Theme(preset: .nova)

        return HStack(spacing: 16) {
            Button("إظهار الحوار") { present(.regular) }
            Button("إظهار الحوار (صغير)") { present(.small) }
        }
        .buttonStyle(Shadcn.ButtonStyle(.outline))
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .frame(width: 720, height: 520, alignment: .topLeading)
        .background(theme.palette(for: scheme).background)
        .modifier(dialog)
        .environment(\.layoutDirection, .rightToLeft)
        .environment(\.locale, Locale(identifier: "ar"))
        .shadcnTheme(theme)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette(for: scheme).background)
        .ignoresSafeArea()
    }

    private var dialog: AlertDialog {
        switch size {
        case .regular:
            return AlertDialog(
                isPresented: $isOpen, title: "هل أنت متأكد تمامًا؟",
                message: "لا يمكن التراجع عن هذا الإجراء. سيؤدي هذا إلى حذف حسابك نهائيًا من خوادمنا.",
                size: .regular, confirmTitle: "متابعة", cancelTitle: "إلغاء", onConfirm: {}
            )
        case .small:
            return AlertDialog(
                isPresented: $isOpen, title: "السماح للملحق بالاتصال؟",
                message: "هل تريد السماح لملحق USB بالاتصال بهذا الجهاز؟",
                size: .small, confirmTitle: "السماح", cancelTitle: "عدم السماح", onConfirm: {}
            ) {
                AlertDialogScreenshotFixture.bluetooth.accessibilityHidden(true)
            }
        }
    }

    private func present(_ size: AlertDialog.Size) {
        self.size = size
        isOpen = true
    }
}

private struct TooltipScreenshotFixture: View {
    @Environment(\.colorScheme) private var scheme
    @State private var isOpen: Bool

    init(isOpen: Bool) {
        _isOpen = State(initialValue: isOpen)
    }

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        let theme = Theme(preset: .nova, light: light)
        return Button("Hover") {}
            .buttonStyle(Shadcn.ButtonStyle(.outline))
            .modifier(Tooltip("Add to library", isPresented: $isOpen, side: .bottom))
            .shadcnTheme(theme)
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.palette(for: scheme).background)
            .ignoresSafeArea()
    }
}

private struct TableScreenshotFixture: View {
    enum Example: String, CaseIterable { case `default`, footer, rtl, actions }

    private enum Status: String {
        case paid = "Paid", pending = "Pending", unpaid = "Unpaid"

        var arabic: String {
            switch self {
            case .paid: return "مدفوع"
            case .pending: return "قيد الانتظار"
            case .unpaid: return "غير مدفوع"
            }
        }
    }

    private enum Method: String {
        case card = "Credit Card", paypal = "PayPal", transfer = "Bank Transfer"

        var arabic: String {
            switch self {
            case .card: return "بطاقة ائتمانية"
            case .paypal: return "PayPal"
            case .transfer: return "تحويل بنكي"
            }
        }
    }

    private struct Invoice: Identifiable {
        let id: String
        let status: Status?
        let method: Method?
        let amount: String
    }

    private struct Product: Identifiable {
        let id: String
        let price: String
    }

    @Environment(\.colorScheme) private var scheme
    @State private var lastAction = ""
    let example: Example

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        let theme = Theme(preset: .nova, light: light)
        return Group {
            if example == .actions {
                products
            } else {
                invoiceTable
            }
        }
        .shadcnTheme(theme)
        .frame(width: 672)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette(for: scheme).background)
        .ignoresSafeArea()
    }

    private var invoiceTable: some View {
        let rtl = example == .rtl
        let invoices = [
            Invoice(id: "INV001", status: .paid, method: .card, amount: "$250.00"),
            Invoice(id: "INV002", status: .pending, method: .paypal, amount: "$150.00"),
            Invoice(id: "INV003", status: .unpaid, method: .transfer, amount: "$350.00"),
            Invoice(id: "INV004", status: .paid, method: .card, amount: "$450.00"),
            Invoice(id: "INV005", status: .paid, method: .paypal, amount: "$550.00"),
            Invoice(id: "INV006", status: .pending, method: .transfer, amount: "$200.00"),
            Invoice(id: "INV007", status: .unpaid, method: .card, amount: "$300.00"),
        ]
        let columns: [Shadcn.Table<Invoice>.Column] = [
            .init(id: "invoice", title: rtl ? "الفاتورة" : "Invoice", width: 84, weight: .medium, value: { $0.id }),
            .init(id: "status", title: rtl ? "الحالة" : "Status", width: rtl ? 159 : 134,
                  value: { (rtl ? $0.status?.arabic : $0.status?.rawValue) ?? "" }),
            .init(id: "method", title: rtl ? "الطريقة" : "Method", width: rtl ? 188 : 204,
                  value: { (rtl ? $0.method?.arabic : $0.method?.rawValue) ?? "" }),
            .init(id: "amount", title: rtl ? "المبلغ" : "Amount", width: rtl ? 177 : 186,
                  alignment: rtl ? .leading : .trailing, value: { $0.amount }),
        ]
        return Shadcn.Table(
            columns: columns,
            rows: example == .footer ? Array(invoices.prefix(3)) : invoices,
            caption: rtl ? "قائمة بفواتيرك الأخيرة." : "A list of your recent invoices.",
            footer: Invoice(id: rtl ? "المجموع" : "Total", status: nil, method: nil, amount: "$2,500.00")
        )
        .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
    }

    private var products: some View {
        let columns: [Shadcn.Table<Product>.Column] = [
            .init(id: "product", title: "Product", width: 349, weight: .medium, value: { $0.id }),
            .init(id: "price", title: "Price", width: 136, value: { $0.price }),
            .init(id: "actions", title: "Actions", width: 139, alignment: .trailing, value: { _ in "" }) { product in
                Menu {
                    Button("Edit") { lastAction = "Edit \(product.id)" }
                    Button("Duplicate") { lastAction = "Duplicate \(product.id)" }
                    Divider()
                    if #available(iOS 15.0, *) {
                        Button("Delete", role: .destructive) { lastAction = "Delete \(product.id)" }
                    } else {
                        Button("Delete") { lastAction = "Delete \(product.id)" }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.primary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Open menu for \(product.id)")
            },
        ]
        return Shadcn.Table(columns: columns, rows: [
            Product(id: "Wireless Mouse", price: "$29.99"),
            Product(id: "Mechanical Keyboard", price: "$129.99"),
            Product(id: "USB-C Hub", price: "$49.99"),
        ])
        .overlay(Group {
            if !lastAction.isEmpty {
                Text(lastAction).font(.caption).padding(8)
            }
        }, alignment: .bottomLeading)
    }
}

private struct InputGroupScreenshotFixture: View {
    enum Example: String, CaseIterable { case `default`, blockStart = "block-start", blockEnd = "block-end" }

    @Environment(\.colorScheme) private var scheme
    @State private var input = ""
    @State private var message = ""
    let example: Example

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        light.primary = .black
        let theme = Theme(preset: .nova, light: light)
        let palette = theme.palette(for: scheme)
        return Group {
            if example == .default {
                InputGroup {
                    textField("Search...", palette: palette)
                } leading: {
                    Image(systemName: "magnifyingglass").font(.system(size: 14)).accessibilityHidden(true)
                } trailing: {
                    Text("12 results").font(.custom("Geist-Medium", size: 14))
                }
                .frame(width: 320)
                .padding(.top, 18)
            } else {
                blockExamples(palette: palette)
                    .frame(width: 384)
                    .padding(.top, 24)
            }
        }
        .foregroundColor(palette.foreground)
        .shadcnTheme(theme)
        .padding(.leading, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.background)
        .ignoresSafeArea()
    }

    private func textField(_ placeholder: String, palette: Palette) -> some View {
        Group {
            if #available(iOS 15, *) {
                TextField(placeholder, text: $input, prompt: Text(placeholder).foregroundColor(palette.mutedForeground))
            } else {
                TextField(placeholder, text: $input)
            }
        }
        .textFieldStyle(.plain)
        .font(.custom("Geist-Regular", size: 16))
        .frame(minHeight: 44)
    }

    private func blockExamples(palette: Palette) -> some View {
        let above = example == .blockStart
        return VStack(spacing: 24) {
            field("Input", description: "\(above ? "Header positioned above" : "Footer positioned below") the input.", palette: palette) {
                InputGroup(axis: .vertical) {
                    textField(above ? "Enter your name" : "Enter amount", palette: palette)
                } leading: {
                    if above { Text("Full Name").font(.custom("Geist-Medium", size: 14)) }
                } trailing: {
                    if !above { Text("USD").font(.custom("Geist-Medium", size: 14)) }
                }
            }
            field("Textarea", description: "\(above ? "Header positioned above" : "Footer positioned below") the textarea.", palette: palette) {
                InputGroup(axis: .vertical) {
                    editor(above ? "console.log('Hello, world!');" : "Write a comment...", monospaced: above, palette: palette)
                } leading: {
                    if above {
                        HStack(spacing: 8) {
                            Image(systemName: "doc.badge.gearshape").accessibilityHidden(true)
                            Text("script.js").font(.system(size: 14, design: .monospaced))
                            Spacer()
                            Button {} label: { Image(systemName: "doc.on.doc").foregroundColor(palette.mutedForeground) }
                                .accessibilityLabel(Text("Copy"))
                                .buttonStyle(Shadcn.ButtonStyle(.ghost, size: .iconExtraSmall))
                        }
                    }
                } trailing: {
                    if !above {
                        HStack(spacing: 8) {
                            Text("0/280").font(.custom("Geist-Medium", size: 14))
                            Spacer()
                            Button("Post") {}
                                .buttonStyle(Shadcn.ButtonStyle(.primary, size: .small))
                        }
                    }
                }
            }
        }
    }

    private func field<Content: View>(
        _ title: String, description: String, palette: Palette, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.custom("Geist-Medium", size: 14))
            content()
            Text(description).font(.custom("Geist-Regular", size: 14)).foregroundColor(palette.mutedForeground)
        }
    }

    private func editor(_ placeholder: String, monospaced: Bool, palette: Palette) -> some View {
        let font: Font = monospaced ? .system(size: 14, design: .monospaced) : .custom("Geist-Regular", size: 16)
        return Group {
            if #available(iOS 16, *) { TextEditor(text: $message).scrollContentBackground(.hidden) }
            else { TextEditor(text: $message) }
        }
        .font(font)
        .accessibilityLabel(Text(placeholder))
        .frame(height: 64)
        .overlay(Group {
            if message.isEmpty {
                Text(placeholder).font(font).foregroundColor(palette.mutedForeground)
                    .padding(.top, 8)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
        }, alignment: .topLeading)
    }
}

private struct HoverCardScreenshotFixture: View {
    @Environment(\.colorScheme) private var scheme
    let isOpen: Bool

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        let theme = Theme(preset: .nova, light: light)
        let palette = theme.palette(for: scheme)
        return Button("Hover Here") {}
            .font(.custom("Geist-Medium", size: 14))
            .foregroundColor(palette.foreground)
            .buttonStyle(PlainButtonStyle())
            .frame(width: 96, height: 44)
            .modifier(HoverCard(isPresented: .constant(isOpen)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("@nextjs").font(.custom("Geist-Medium", size: 14))
                        .accessibilityAddTraits(.isHeader)
                    Text("The React Framework – created and maintained by @vercel.")
                        .font(.custom("Geist-Regular", size: 14))
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Joined December 2021")
                        .font(.custom("Geist-Regular", size: 12))
                        .foregroundColor(palette.mutedForeground)
                        .padding(.top, 4)
                }
                .multilineTextAlignment(.leading)
            })
            .shadcnTheme(theme)
            .padding(.leading, 24)
            .padding(.top, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(palette.background)
            .ignoresSafeArea()
    }
}

private struct PaginationScreenshotFixture: View {
    enum Example: String, CaseIterable { case `default`, simple, rtl }

    @Environment(\.colorScheme) private var scheme
    @State private var page = 2
    let example: Example

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        let theme = Theme(preset: .nova, light: light)
        let controls: PaginationControls = switch example {
        case .default: .labels(previous: "Previous", next: "Next")
        case .simple: .none
        case .rtl: .labels(previous: "السابق", next: "التالي")
        }

        return Pagination(pageCount: example == .simple ? 5 : 10, page: $page,
                                    controls: controls, window: example == .simple ? .standard : .compact)
            .font(.custom("Geist-Medium", size: 14))
            .environment(\.layoutDirection, example == .rtl ? .rightToLeft : .leftToRight)
            .environment(\.locale, Locale(identifier: example == .rtl ? "ar@numbers=arab" : "en_US"))
            .shadcnTheme(theme)
            .padding(.top, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(theme.palette(for: scheme).background)
            .ignoresSafeArea()
    }
}

private struct ScrollAreaScreenshotFixture: View {
    enum Example: String, CaseIterable { case `default`, horizontal = "horizontal-demo", rtl }

    @Environment(\.colorScheme) private var scheme
    let example: Example

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        let theme = Theme(preset: .nova, light: light)
        let palette = theme.palette(for: scheme)
        return Group {
            if example == .horizontal {
                artwork(palette: palette)
                    .frame(width: 384, height: 458)
            } else {
                tags(palette: palette)
                    .frame(width: 192, height: 288)
                    .environment(\.layoutDirection, example == .rtl ? .rightToLeft : .leftToRight)
            }
        }
        .foregroundColor(palette.foreground)
        .shadcnTheme(theme)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.background)
        .ignoresSafeArea()
    }

    private func tags(palette: Palette) -> some View {
        ScrollArea(showsBorder: true) {
            VStack(alignment: .leading, spacing: 0) {
                Text(example == .rtl ? "العلامات" : "Tags")
                    .font(.custom("Geist-Medium", size: 14))
                    .frame(height: 14)
                    .padding(.bottom, 16)
                    .accessibilityAddTraits(.isHeader)
                ForEach((1...50).reversed(), id: \.self) { tag in
                    Text("v1.2.0-beta.\(tag)")
                        .font(.custom("Geist-Regular", size: 14))
                        .frame(height: 20)
                    Rectangle().fill(palette.border)
                        .frame(height: 1)
                        .padding(.vertical, 8)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
    }

    private func artwork(palette: Palette) -> some View {
        let artists = ["Ornella Binni", "Tom Byrom", "Vladimir Malyavko"]
        return ScrollArea(.horizontal, showsBorder: true) {
            HStack(spacing: 16) {
                ForEach(artists.indices, id: \.self) { index in
                    let artist = artists[index]
                    VStack(alignment: .leading, spacing: 8) {
                        if let photo = UIImage(named: "scroll_area_art_\(index).jpg") {
                            Image(uiImage: photo)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 300, height: 400)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .accessibilityLabel(Text("Photo by \(artist)"))
                        }
                        (Text("Photo by ").foregroundColor(palette.mutedForeground)
                            + Text(artist).font(.custom("Geist-Medium", size: 12)))
                            .font(.custom("Geist-Regular", size: 12))
                            .frame(height: 16)
                    }
                    .frame(width: 300, alignment: .leading)
                }
            }
            .padding(16)
        }
    }
}

private struct AspectRatioScreenshotFixture: View {
    enum Example: String, CaseIterable {
        case `default`, square, portrait

        var ratio: CGFloat {
            switch self {
            case .default: 16 / 9
            case .square: 1
            case .portrait: 9 / 16
            }
        }

        var width: CGFloat {
            switch self {
            case .default: 384
            case .square: 192
            case .portrait: 160
            }
        }
    }

    @Environment(\.colorScheme) private var scheme
    let example: Example

    var body: some View {
        let side = max(example.width, example.width / example.ratio)
        let brightness = scheme == .dark ? 0.2 : 1.0
        let theme = Theme(preset: .nova)
        return AspectRatio(example.ratio) {
            LinearGradient(
                gradient: Gradient(colors: [Color(white: 214.0 / 255 * brightness), Color(white: 195.0 / 255 * brightness)]),
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .frame(width: side, height: side)
            .accessibilityLabel(Text("Photo"))
        }
        .clipShape(RoundedRectangle(cornerRadius: theme.cornerRadius))
        .frame(width: example.width)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette(for: scheme).background)
        .ignoresSafeArea()
    }
}

private struct ItemScreenshotFixture: View {
    enum Example: String, CaseIterable { case `default`, variant, size }

    @Environment(\.colorScheme) private var scheme
    let example: Example

    var body: some View {
        let theme = Theme(preset: .nova)

        return VStack(spacing: 24) {
            switch example {
            case .default:
                Item("Basic Item", description: "A simple item with title and description.", variant: .outline) {
                    EmptyView()
                } actions: {
                    Button("Action") {}
                        .buttonStyle(Shadcn.ButtonStyle(.outline, size: .small))
                }
                Button {} label: {
                    Item("Your profile has been verified.", variant: .outline, size: .small) {
                        Image(systemName: "checkmark.seal").font(.system(size: 20)).frame(width: 20, height: 20)
                            .accessibilityHidden(true)
                    } actions: {
                        Image(systemName: "chevron.forward").font(.system(size: 11)).frame(width: 16)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(PlainButtonStyle())
            case .variant:
                item("Default Variant", "Transparent background with no border.", variant: .standard)
                item("Outline Variant", "Outlined style with a visible border.", variant: .outline)
                item("Muted Variant", "Muted background for secondary content.", variant: .muted)
            case .size:
                item("Default Size", "The standard size for most use cases.", variant: .outline)
                item("Small Size", "A compact size for dense layouts.", variant: .outline, size: .small)
                item("Extra Small Size", "The most compact size available.", variant: .outline, size: .extraSmall)
            }
        }
        .foregroundColor(theme.palette(for: scheme).foreground)
        .shadcnTheme(theme)
        .frame(width: 448)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette(for: scheme).background)
        .ignoresSafeArea()
    }

    private func item(
        _ title: String, _ description: String, variant: ItemVariant, size: ItemSize = .regular
    ) -> some View {
        Item(title, description: description, variant: variant, size: size) {
            Image(systemName: "tray").font(.system(size: 16)).frame(width: 16, height: 16)
                .accessibilityHidden(true)
        } actions: {
            EmptyView()
        }
    }
}

private struct AvatarScreenshotFixture: View {
    enum Example: String, CaseIterable {
        case `default`, size, badgeIcon = "badge-icon", groupCount = "group-count"
    }

    @Environment(\.colorScheme) private var scheme
    let example: Example

    var body: some View {
        var light = Palette.neutralLight
        light.primary = .black
        let theme = Theme(preset: .nova, light: light)
        let onlineColor = scheme == .dark
            ? Color(.sRGB, red: 1 / 255, green: 102 / 255, blue: 48 / 255, opacity: 1)
            : Color(.sRGB, red: 0, green: 166 / 255, blue: 62 / 255, opacity: 1)
        let online = Avatar.Badge("Online", color: onlineColor)

        return Group {
            switch example {
            case .default:
                HStack(spacing: 24) {
                    Avatar("@shadcn", size: .regular, fallback: "CN")
                    Avatar("@evilrabbit", size: .regular, fallback: "ER", badge: online)
                    avatarGroup
                }
            case .size:
                HStack(spacing: 8) {
                    Avatar("@shadcn", size: .small, fallback: "CN")
                    Avatar("@shadcn", size: .regular, fallback: "CN")
                    Avatar("@shadcn", size: .large, fallback: "CN")
                }
            case .badgeIcon:
                Avatar("@pranathip", size: .regular, fallback: "PP", badge: .init("Add", symbol: "plus"))
            case .groupCount:
                avatarGroup
            }
        }
        .shadcnTheme(theme)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette(for: scheme).background)
        .ignoresSafeArea()
    }

    private var avatarGroup: some View {
        AvatarGroup {
            Avatar("@shadcn", size: .regular, fallback: "CN")
            Avatar("@maxleiter", size: .regular, fallback: "LR")
            Avatar("@evilrabbit", size: .regular, fallback: "ER")
            AvatarGroupCount(3)
        }
    }
}

private struct BreadcrumbScreenshotFixture: View {
    enum Example: String, CaseIterable { case `default`, ellipsis, separator }

    @Environment(\.colorScheme) private var scheme
    let example: Example

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        let theme = Theme(preset: .nova, light: light)
        let separator = example == .separator
        return Breadcrumb(entries, separatorSymbol: separator ? "circle.fill" : "chevron.forward",
                                    separatorSize: separator ? 4 : nil)
            .shadcnTheme(theme)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.palette(for: scheme).background)
            .ignoresSafeArea()
    }

    private var entries: [Breadcrumb.Entry] {
        var entries: [Breadcrumb.Entry] = [.init(id: "home", title: "Home", action: {})]
        switch example {
        case .default:
            entries.append(.ellipsis(id: "more", title: "Toggle menu", items: [
                .init(id: "docs", title: "Documentation", action: {}),
                .init(id: "themes", title: "Themes", action: {}),
                .init(id: "github", title: "GitHub", action: {}),
            ]))
        case .ellipsis:
            entries.append(.ellipsis(id: "more", title: "More"))
        case .separator:
            break
        }
        entries.append(.init(id: "components", title: "Components", action: {}))
        entries.append(.init(id: "current", title: "Breadcrumb"))
        return entries
    }
}

private struct EmptyScreenshotFixture: View {
    @Environment(\.colorScheme) private var scheme
    let outlined: Bool

    var body: some View {
        let theme = Theme(preset: .nova)
        let palette = theme.palette(for: scheme)

        return Shadcn.Empty(
            outlined ? "Cloud Storage Empty" : "No Projects Yet",
            message: outlined
                ? "Upload files to your cloud storage to access them anywhere."
                : "You haven't created any projects yet. Get started by creating your first project.",
            symbol: outlined ? "cloud" : "folder",
            variant: outlined ? .outline : .standard
        ) {
            if outlined {
                Button("Upload Files") {}
                    .buttonStyle(Shadcn.ButtonStyle(.outline, size: .small))
            } else {
                VStack(spacing: 16) {
                    HStack(spacing: 8) {
                        Button("Create Project") {}
                            .buttonStyle(Shadcn.ButtonStyle(.primary, size: .regular))
                        Button("Import Project") {}
                            .buttonStyle(Shadcn.ButtonStyle(.outline, size: .regular))
                    }
                    Button {} label: {
                        HStack(spacing: 4) {
                            Text("Learn More")
                            Image(systemName: "arrow.up.right").accessibilityHidden(true)
                        }
                        .foregroundColor(palette.mutedForeground)
                    }
                    .buttonStyle(Shadcn.ButtonStyle(.link, size: .small))
                }
            }
        }
        .font(.custom("Geist-Medium", size: 14))
        .shadcnTheme(theme)
        .frame(width: 672)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.background)
        .ignoresSafeArea()
    }
}

private struct CollapsibleScreenshotFixture: View {
    @Environment(\.colorScheme) private var scheme
    @State var expanded: Bool

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        let theme = Theme(preset: .nova, light: light)
        let palette = theme.palette(for: scheme)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Order #4189").font(.custom("Geist-Medium", size: 14))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                CollapsibleTrigger(isExpanded: $expanded) { _ in
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 12))
                }
                .accessibilityLabel(Text("Toggle details"))
                .buttonStyle(Shadcn.ButtonStyle(.ghost, size: .icon))
            }
            .padding(.leading, 16)
            .padding(.trailing, 10)

            HStack {
                Text("Status").foregroundColor(palette.mutedForeground)
                Spacer()
                Text("Shipped").font(.custom("Geist-Medium", size: 14))
            }
            .padding(.horizontal, 16)
            .frame(height: 38)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(palette.border))

            CollapsibleContent(isExpanded: expanded) {
                VStack(spacing: 8) {
                    detail("Shipping address", value: "100 Market St, San Francisco", palette: palette)
                    detail("Items", value: "2x Studio Headphones", palette: palette)
                }
            }
        }
        .font(.custom("Geist-Regular", size: 14))
        .foregroundColor(palette.foreground)
        .shadcnTheme(theme)
        .frame(width: 350)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.background)
        .ignoresSafeArea()
    }

    private func detail(_ title: String, value: String, palette: Palette) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.custom("Geist-Medium", size: 14))
            Text(value).foregroundColor(palette.mutedForeground)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 58)
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(palette.border))
    }
}

private struct AccordionScreenshotFixture: View {
    enum Example: String, CaseIterable {
        case shipping = "default-initial"
        case returns = "default-returns-open"
        case disabled = "disabled-initial"
        case multiple = "multiple-initial"
        case rtl = "rtl-initial"
    }

    let example: Example
    @Environment(\.colorScheme) private var scheme

    private var headings: [String] {
        switch example {
        case .shipping, .returns:
            return ["What are your shipping options?", "What is your return policy?", "How can I contact customer support?"]
        case .disabled:
            return ["Can I access my account history?", "Premium feature information", "How do I update my email address?"]
        case .multiple:
            return ["Notification Settings", "Privacy & Security", "Billing & Subscription"]
        case .rtl:
            return ["كيف يمكنني إعادة تعيين كلمة المرور؟", "هل يمكنني تغيير خطة الاشتراك الخاصة بي؟", "ما هي طرق الدفع التي تقبلونها؟"]
        }
    }

    private var expanded: Set<Int> {
        switch example {
        case .shipping, .multiple, .rtl: return [0]
        case .returns: return [1]
        case .disabled: return []
        }
    }

    private var answer: String {
        switch example {
        case .shipping:
            return "We offer standard (5-7 days), express (2-3 days), and overnight shipping. Free shipping on international orders."
        case .returns:
            return "Returns accepted within 30 days. Items must be unused and in original packaging. Refunds processed within 5-7 business days."
        case .disabled:
            return ""
        case .multiple:
            return "Manage how you receive notifications. You can enable email alerts for updates or push notifications for mobile devices."
        case .rtl:
            return "انقر على 'نسيت كلمة المرور' في صفحة تسجيل الدخول، أدخل عنوان بريدك الإلكتروني، وسنرسل لك رابطًا لإعادة تعيين كلمة المرور. سينتهي صلاحية الرابط خلال 24 ساعة."
        }
    }

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        let theme = Theme(preset: .nova, light: light)
        return Accordion(
            headings.enumerated().map { index, title in
                Choice(title, value: index, isEnabled: example != .disabled || index != 1)
            },
            expanded: .constant(expanded),
            allowsMultiple: example == .multiple
        ) { _ in
            Text(answer)
                .font(example == .rtl ? .system(size: 14) : .custom("Geist-Regular", size: 14))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .environment(\.layoutDirection, example == .rtl ? .rightToLeft : .leftToRight)
        .shadcnTheme(theme)
        .frame(width: example == .disabled ? 672 : example == .rtl ? 448 : 512)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette(for: scheme).background)
        .ignoresSafeArea()
    }
}

private struct AlertScreenshotFixture: View {
    let destructive: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        let theme = Theme(preset: .nova, light: light)
        return Shadcn.Alert(
            destructive ? "Payment failed" : "Account updated successfully",
            message: destructive
                ? "Your payment could not be processed. Please check your payment method and try again."
                : "Your profile information has been saved. Changes will be reflected immediately.",
            symbol: destructive ? "exclamationmark.circle" : "checkmark.circle",
            variant: destructive ? .destructive : .standard
        )
        .font(.custom("Geist-Regular", size: 14))
        .shadcnTheme(theme)
        .frame(width: 448)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette(for: scheme).background)
        .ignoresSafeArea()
    }
}

private struct CardScreenshotFixture: View {
    let small: Bool
    @Environment(\.colorScheme) private var scheme
    @State private var email = ""
    @State private var password = ""

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        light.primary = .black
        let theme = Theme(preset: .nova, light: light)
        let palette = theme.palette(for: scheme)
        return Group {
            if small {
                Card(size: .small) {
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            heading("Scheduled reports", size: 14)
                            subtitle("Weekly snapshots. No more manual exports.", palette: palette)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            feature("Choose a schedule (daily, or weekly).", palette: palette)
                            feature("Send to channels or specific teammates.", palette: palette)
                            feature("Include charts, tables, and key metrics.", palette: palette)
                        }
                        .padding(.vertical, 8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } footer: {
                    VStack(spacing: 8) {
                        fullWidthButton("Set up scheduled reports", variant: .primary, size: .small)
                        fullWidthButton("See what's new", variant: .outline, size: .small)
                    }
                }
                .frame(width: 320)
            } else {
                Card {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 4) {
                            heading("Login to your account", size: 16)
                            subtitle("Enter your email below to login to your account", palette: palette)
                        }
                        .padding(.trailing, 62)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(
                            Button("Sign Up") {}
                                .buttonStyle(PlainButtonStyle())
                                .font(.custom("Geist-Medium", size: 14))
                                .frame(minHeight: 44, alignment: .topTrailing),
                            alignment: .topTrailing
                        )
                        VStack(alignment: .leading, spacing: 8) {
                            Shadcn.Label("Email").font(.custom("Geist-Medium", size: 14))
                            Input("Email", text: $email, placeholder: "m@example.com")
                                .font(.custom("Geist-Regular", size: 16))
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Shadcn.Label("Password").font(.custom("Geist-Medium", size: 14))
                                Spacer()
                                Button("Forgot your password?") {}
                                    .buttonStyle(PlainButtonStyle())
                            }
                            Input("Password", text: $password, placeholder: "", secure: true)
                                .font(.custom("Geist-Regular", size: 16))
                        }
                        .padding(.top, 8)
                    }
                } footer: {
                    VStack(spacing: 8) {
                        fullWidthButton("Login", variant: .primary, size: .regular)
                        fullWidthButton("Login with Google", variant: .outline, size: .regular)
                    }
                }
                .frame(width: 384)
            }
        }
        .font(.custom("Geist-Regular", size: 14))
        .shadcnTheme(theme)
        .padding(.leading, small ? 41 : 12)
        .padding(.top, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.background)
        .ignoresSafeArea()
    }

    private func heading(_ title: String, size: CGFloat) -> some View {
        Text(title).font(.custom("Geist-Medium", size: size)).frame(minHeight: 20)
    }

    private func subtitle(_ text: String, palette: Palette) -> some View {
        Text(text).foregroundColor(palette.mutedForeground).frame(minHeight: 20)
    }

    private func feature(_ text: String, palette: Palette) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .medium))
                .frame(width: 16, height: 16)
                .foregroundColor(palette.mutedForeground)
                .accessibilityHidden(true)
            Text(text).frame(minHeight: 20, alignment: .topLeading)
        }
    }

    private func fullWidthButton(
        _ title: String, variant: Shadcn.ButtonStyle.Variant, size: Shadcn.ButtonStyle.Size
    ) -> some View {
        Button {} label: {
            Text(title).frame(maxWidth: .infinity)
        }
        .buttonStyle(Shadcn.ButtonStyle(variant, size: size))
        .font(.custom("Geist-Medium", size: size == .small ? 12.8 : 14))
    }
}

private struct LabelFieldScreenshotFixture: View {
    enum Example { case label, input, textarea, fieldset, horizontalSwitch }

    let example: Example
    @Environment(\.colorScheme) private var scheme
    @State private var accepted = false
    @State private var username = ""
    @State private var password = ""
    @State private var feedback = ""
    @State private var street = ""
    @State private var city = ""
    @State private var postalCode = ""
    @State private var requiresSecondFactor = false

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        let theme = Theme(preset: .nova, light: light)

        return Group {
            switch example {
            case .label:
                Toggle(isOn: $accepted) {
                    Shadcn.Label("Accept terms and conditions")
                }
                .toggleStyle(CheckboxStyle())
                .font(.custom("Geist-Medium", size: 14))
            case .input:
                VStack(alignment: .leading, spacing: 20) {
                    Field("Username", description: "Choose a unique username for your account.") {
                        Input("Username", text: $username, placeholder: "Max Leiter")
                            .font(editorFont)
                    }
                    Field("Password", description: "Must be at least 8 characters long.",
                                    descriptionPlacement: .beforeContent) {
                        Input("Password", text: $password, placeholder: "••••••••", secure: true)
                            .font(editorFont)
                    }
                }
                .font(.custom("Geist-Regular", size: 14))
                .frame(width: 320)
            case .textarea:
                Field("Feedback", description: "Share your thoughts about our service.") {
                    Textarea("Feedback", text: $feedback, placeholder: "Your feedback helps us improve...")
                        .font(editorFont)
                        .frame(height: 64)
                }
                .font(.custom("Geist-Regular", size: 14))
                .frame(width: 320)
            case .fieldset:
                FieldSet("Address Information", description: "We need your address to deliver your order.") {
                    FieldGroup {
                        addressField("Street Address", text: $street, placeholder: "123 Main St")
                        HStack(alignment: .top, spacing: 16) {
                            addressField("City", text: $city, placeholder: "New York")
                            addressField("Postal Code", text: $postalCode, placeholder: "90502")
                        }
                    }
                }
                .font(.custom("Geist-Medium", size: 16))
                .frame(width: 384)
            case .horizontalSwitch:
                Field("Multi-factor authentication", orientation: .horizontal) {
                    Toggle(isOn: $requiresSecondFactor) { EmptyView() }
                        .toggleStyle(SwitchStyle())
                        .accessibilityLabel(Text("Multi-factor authentication"))
                }
                .font(.custom("Geist-Regular", size: 14))
            }
        }
        .shadcnTheme(theme)
        .padding(.leading, 24)
        .padding(.top, example == .label ? 10 : 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette(for: scheme).background)
        .ignoresSafeArea()
    }

    private var editorFont: Font { .custom("Geist-Regular", size: 16) }

    private func addressField(_ title: String, text: Binding<String>, placeholder: String) -> some View {
        Field(title) {
            Input(title, text: text, placeholder: placeholder)
                .font(editorFont)
        }
        .font(.custom("Geist-Regular", size: 14))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ButtonGroupScreenshotFixture: View {
    let vertical: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        let theme = Theme(preset: .nova, light: light)

        return Group {
            if vertical {
                ButtonGroup(.vertical) {
                    iconButton("Increase", plus: true, size: .icon)
                    iconButton("Decrease", plus: false, size: .icon)
                }
                .padding(.top, 24)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    sizeRow("Small", size: .small, iconSize: .iconSmall)
                    sizeRow("Default", size: .regular, iconSize: .icon).padding(.top, 18)
                    sizeRow("Large", size: .large, iconSize: .iconLarge).padding(.top, 22)
                }
                .padding(.top, 16)
            }
        }
        .shadcnTheme(theme)
        .padding(.leading, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette(for: scheme).background)
        .ignoresSafeArea()
    }

    private func sizeRow(_ label: String, size: Shadcn.ButtonStyle.Size, iconSize: Shadcn.ButtonStyle.Size) -> some View {
        ButtonGroup {
            Button(label) {}.buttonStyle(Shadcn.ButtonStyle(.outline, size: size))
            Button("Button") {}.buttonStyle(Shadcn.ButtonStyle(.outline, size: size))
            Button("Group") {}.buttonStyle(Shadcn.ButtonStyle(.outline, size: size))
            iconButton("Add", plus: true, size: iconSize)
        }
        .font(.custom("Geist-Medium", size: size == .small ? 12.8 : 14))
    }

    private func iconButton(_ title: String, plus: Bool, size: Shadcn.ButtonStyle.Size) -> some View {
        let side: CGFloat = size == .iconSmall ? 14 : 16
        return Button {} label: {
            Path { path in
                let start = side * 5 / 24
                let end = side - start
                path.move(to: CGPoint(x: start, y: side / 2))
                path.addLine(to: CGPoint(x: end, y: side / 2))
                if plus {
                    path.move(to: CGPoint(x: side / 2, y: start))
                    path.addLine(to: CGPoint(x: side / 2, y: end))
                }
            }
            .stroke(style: StrokeStyle(lineWidth: side / 12, lineCap: .round))
            .frame(width: side, height: side)
        }
        .buttonStyle(Shadcn.ButtonStyle(.outline, size: size))
        .accessibilityLabel(Text(title))
    }
}

private struct ToggleScreenshotFixture: View {
    let grouped: Bool
    let vertical: Bool
    @State private var isOn: Bool
    @State private var selection: Set<ToggleScreenshotIcon>
    @Environment(\.colorScheme) private var scheme

    init(grouped: Bool, selected: Bool, vertical: Bool = false) {
        self.grouped = grouped
        self.vertical = vertical
        _isOn = State(initialValue: selected)
        _selection = State(initialValue: vertical ? [.bold, .italic] : selected ? [.bold] : [])
    }

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        let theme = Theme(preset: .nova, light: light)
        let icons: [Choice<ToggleScreenshotIcon>] = [
            Choice("Bold", value: .bold),
            Choice("Italic", value: .italic),
            Choice("Underline", value: .underline),
        ]
        return Group {
            if grouped {
                ToggleGroup(icons, selection: $selection, orientation: vertical ? .vertical : .horizontal,
                                      variant: vertical ? .plain : .outline, allowsMultiple: true) { choice in
                    choice.value.stroke(style: StrokeStyle(lineWidth: 4.0 / 3, lineCap: .round, lineJoin: .round))
                        .frame(width: 16, height: 16)
                        .accessibilityHidden(true)
                }
                .frame(height: vertical ? nil : 44)
            } else {
                Shadcn.Toggle(isOn: $isOn, variant: .outline, size: .small) {
                    HStack(spacing: 4) {
                        ToggleScreenshotIcon.bookmark
                            .fill(isOn ? theme.palette(for: scheme).foreground : .clear)
                            .overlay(ToggleScreenshotIcon.bookmark.stroke(
                                style: StrokeStyle(lineWidth: 7.0 / 6, lineCap: .round, lineJoin: .round)
                            ))
                            .frame(width: 14, height: 14)
                            .accessibilityHidden(true)
                        Text("Bookmark")
                    }
                }
                .font(.custom("Geist-Medium", size: 12.8))
            }
        }
        .shadcnTheme(theme)
        .padding(.leading, grouped && !vertical ? 21 : 24)
        .padding(.top, grouped && !vertical ? 18 : 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette(for: scheme).background)
        .ignoresSafeArea()
    }
}

// Reference glyphs are drawn on Lucide's 24-point grid.
private enum ToggleScreenshotIcon: Shape, Hashable {
    case bookmark, bold, italic, underline

    func path(in rect: CGRect) -> Path {
        let path = Path { path in
            func move(_ x: CGFloat, _ y: CGFloat) { path.move(to: CGPoint(x: x, y: y)) }
            func line(_ x: CGFloat, _ y: CGFloat) { path.addLine(to: CGPoint(x: x, y: y)) }
            func curve(_ x: CGFloat, _ y: CGFloat, _ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) {
                path.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: a, y: b), control2: CGPoint(x: c, y: d))
            }
            switch self {
            case .bookmark:
                move(7, 3)
                line(17, 3)
                curve(19, 5, 18.1, 3, 19, 3.9)
                line(19, 20)
                curve(17.5, 20.87, 19, 20.8, 18.2, 21.3)
                line(13, 18.29)
                curve(11, 18.29, 12.4, 17.94, 11.6, 17.94)
                line(6.5, 20.87)
                curve(5, 20, 5.8, 21.3, 5, 20.8)
                line(5, 5)
                curve(7, 3, 5, 3.9, 5.9, 3)
                path.closeSubpath()
            case .bold:
                move(6, 12)
                line(14, 12)
                curve(18, 16, 16.21, 12, 18, 13.79)
                curve(14, 20, 18, 18.21, 16.21, 20)
                line(6, 20)
                line(6, 4)
                line(13, 4)
                curve(17, 8, 15.21, 4, 17, 5.79)
                curve(13, 12, 17, 10.21, 15.21, 12)
            case .italic:
                move(19, 4)
                line(10, 4)
                move(14, 20)
                line(5, 20)
                move(15, 4)
                line(9, 20)
            case .underline:
                move(6, 4)
                line(6, 10)
                curve(12, 16, 6, 13.31, 8.69, 16)
                curve(18, 10, 15.31, 16, 18, 13.31)
                line(18, 4)
                move(4, 20)
                line(20, 20)
            }
        }
        return path.applying(CGAffineTransform(
            a: rect.width / 24, b: 0, c: 0, d: rect.height / 24, tx: rect.minX, ty: rect.minY
        ))
    }
}

private struct SliderTouchFixture: View {
    let rightToLeft: Bool
    let disabled: Bool
    @State private var value = 20.0
    @State private var writes = 0

    var body: some View {
        VStack(spacing: 0) {
            Text("Slider binding: \(Int(value)), writes: \(writes)").padding(12)
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear.frame(height: 120)
                    Shadcn.Slider("Volume", value: Binding(get: { value }, set: {
                        value = $0
                        writes += 1
                    }), in: 0...100, step: 2)
                    .frame(width: 320)
                    .disabled(disabled)
                    Text("Scroll witness").frame(height: 64)
                    Color.clear.frame(height: 900)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .shadcnTheme(Theme(preset: .nova))
        .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
    }
}

private struct SliderScreenshotFixture: View {
    enum Example: String, CaseIterable {
        case initial = "default-initial"
        case increased = "default-increased"
        case disabled = "disabled-initial"
        case rtl = "rtl-initial"
    }

    let example: Example
    @State private var value: Double
    @Environment(\.colorScheme) private var scheme

    init(example: Example) {
        self.example = example
        switch example {
        case .initial, .rtl: _value = State(initialValue: 75)
        case .increased: _value = State(initialValue: 76)
        case .disabled: _value = State(initialValue: 50)
        }
    }

    var body: some View {
        let theme = Theme(preset: .nova)
        return Shadcn.Slider("Value", value: $value, in: 0...100)
            .disabled(example == .disabled)
            .environment(\.layoutDirection, example == .rtl ? .rightToLeft : .leftToRight)
            .shadcnTheme(theme)
            .frame(width: 320)
            .padding(.top, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(theme.palette(for: scheme).background)
            .ignoresSafeArea()
    }
}

private struct InputOtpInteractionFixture: View {
    @State private var code = ""

    var body: some View {
        VStack(spacing: 16) {
            InputOTP(code: $code, groupBreaks: [3], pattern: .alphanumeric)
            Text("Accepted: \(code.isEmpty ? "empty" : code)")
        }
        .padding(24)
        .shadcnTheme(Theme(preset: .nova))
    }
}

private struct NumericInputOtpInteractionFixture: View {
    @State private var code = ""

    var body: some View {
        var light = Palette.neutralLight
        light.ring = Color(red: 1, green: 0, blue: 1)
        return VStack(spacing: 16) {
            InputOTP(code: $code, groupBreaks: [3])
            Text("Accepted: \(code.isEmpty ? "empty" : code)")
        }
        .padding(24)
        .shadcnTheme(Theme(preset: .nova, light: light))
        .environment(\.colorScheme, .light)
    }
}

private struct InputOtpScreenshotFixture: View {
    enum Example: String, CaseIterable {
        case complete = "default-initial"
        case fourDigits = "four-digits-initial"
        case disabled = "disabled-initial"
        case alphanumeric = "alphanumeric-initial"
    }

    let example: Example
    @State private var code: String
    @Environment(\.colorScheme) private var scheme

    init(example: Example) {
        self.example = example
        _code = State(initialValue: example == .fourDigits || example == .alphanumeric ? "" : "123456")
    }

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        let theme = Theme(preset: .nova, light: light)
        let disabled = example == .disabled
        return InputOTP(
            code: $code,
            length: example == .fourDigits ? 4 : 6,
            groupBreaks: disabled || example == .alphanumeric ? [3] : [],
            pattern: example == .alphanumeric ? .alphanumeric : .digits
        )
        .disabled(disabled)
        .font(.custom("Geist-Regular", size: 14))
        .shadcnTheme(theme)
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette(for: scheme).background)
        .ignoresSafeArea()
    }
}

private struct ContextMenuInteractionFixture: View {
    @State private var result = "No action"

    var body: some View {
        VStack {
            Text("Long press here")
                .modifier(Shadcn.ContextMenu(triggerStyle: .outline) {
                    Button("Back") { result = "Back selected" }
                    Button("Forward") { result = "Forward selected" }
                        .disabled(true)
                    Button("Reload") { result = "Reload selected" }
                    Menu("More Tools") {
                        Button("Save Page") { result = "Save Page selected" }
                    }
                })
                .accessibilityIdentifier("context-menu-trigger")
            Spacer()
            Text(result)
                .accessibilityIdentifier("context-menu-result")
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .shadcnTheme(Theme(preset: .nova))
    }
}

private struct CommandInteractionFixture: View {
    @State private var result = "No action"

    var body: some View {
        VStack(spacing: 14) {
            Command(sections: [
                .init(id: "suggestions", title: "Suggestions", actions: [
                    .init("Calendar", value: "Calendar"),
                    .init("Calculator", value: "Calculator", isEnabled: false),
                ]),
                .init(id: "settings", title: "Settings", actions: [
                    .init("Profile", value: "Profile"), .init("Billing", value: "Billing"),
                ]),
            ]) { result = $0 }
            Text(result).accessibilityIdentifier("command-result")
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .shadcnTheme(Theme(preset: .nova))
    }
}

private struct CommandDialogInteractionFixture: View {
    @State private var presented = false
    @State private var result = "No action"

    var body: some View {
        VStack(spacing: 16) {
            Button("Open command palette") { presented = true }
                .keyboardShortcut("j")
            Text(result).accessibilityIdentifier("command-dialog-result")
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(CommandDialog(isPresented: $presented, sections: [
            .init(id: "suggestions", title: "Suggestions", actions: [.init("Calendar", value: "Calendar")]),
            .init(id: "settings", title: "Settings", actions: [.init("Billing", value: "Billing")]),
        ]) { result = $0 })
        .shadcnTheme(Theme(preset: .nova))
    }
}

private struct CommandDialogScreenshotFixture: View {
    @State private var presented: Bool
    @Environment(\.colorScheme) private var scheme

    init(open: Bool) { _presented = State(initialValue: open) }

    var body: some View {
        let theme = Theme(preset: .nova)
        let palette = theme.palette(for: scheme)
        return Button {
            presented = true
        } label: {
            HStack(spacing: 4) {
                Text("Press").font(.system(size: 14))
                Text("⌘ J").font(.system(size: 10, weight: .medium, design: .monospaced))
                    .padding(.horizontal, 6)
                    .frame(height: 20)
                    .background(RoundedRectangle(cornerRadius: 4).fill(palette.secondary))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(palette.border))
            }
            .foregroundColor(palette.mutedForeground)
            .accessibilityLabel(Text("Open command palette"))
        }
        .buttonStyle(PlainButtonStyle())
        .keyboardShortcut("j")
        .padding(24)
        .frame(width: 720, height: 520, alignment: .topLeading)
        .background(palette.background)
        .modifier(CommandDialog(isPresented: $presented, sections: [
            .init(id: "suggestions", title: "Suggestions", actions: [
                .init("Calendar", value: "calendar"), .init("Search Emoji", value: "emoji"),
                .init("Calculator", value: "calculator"),
            ]),
            .init(id: "settings", title: "Settings", actions: [
                .init("Profile", value: "profile"), .init("Billing", value: "billing"),
                .init("Settings", value: "settings"),
            ]),
        ], searchPrompt: "Type a command or search...", emptyMessage: "No results found.",
           actionAppearance: [
                "calendar": .init(systemImage: "calendar"),
                "emoji": .init(systemImage: "face.smiling"),
                "calculator": .init(systemImage: "plus.forwardslash.minus"),
                "profile": .init(systemImage: "person", shortcutLabel: "⌘P"),
                "billing": .init(systemImage: "creditcard", shortcutLabel: "⌘B"),
                "settings": .init(systemImage: "gearshape", shortcutLabel: "⌘S"),
           ], focusSearchOnOpen: false) { _ in })
        .shadcnTheme(theme)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.background)
        .ignoresSafeArea()
    }
}

private struct CommandShortcutsScreenshotFixture: View {
    @State private var presented = true
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = Theme(preset: .nova)
        let palette = theme.palette(for: scheme)
        return Button("Open Menu") { presented = true }
            .buttonStyle(Shadcn.ButtonStyle(.outline))
            .padding(.top, 18)
            .padding(.horizontal, 24)
            .frame(width: 720, height: 520, alignment: .topLeading)
            .background(palette.background)
            .modifier(CommandDialog(isPresented: $presented, sections: [
                .init(id: "settings", title: "Settings", actions: [
                    .init("Profile", value: "profile"), .init("Billing", value: "billing"),
                    .init("Settings", value: "settings"),
                ]),
            ], searchPrompt: "Type a command or search...", actionAppearance: [
                "profile": .init(systemImage: "person", shortcutLabel: "⌘P", shortcut: KeyboardShortcut("p")),
                "billing": .init(systemImage: "creditcard", shortcutLabel: "⌘B", shortcut: KeyboardShortcut("b")),
                "settings": .init(systemImage: "gearshape", shortcutLabel: "⌘S", shortcut: KeyboardShortcut("s")),
            ], focusSearchOnOpen: false) { _ in })
            .shadcnTheme(theme)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(palette.background)
            .ignoresSafeArea()
    }
}

private struct CommandStatesInteractionFixture: View {
    @State private var loading = true
    @State private var result = "No action"

    var body: some View {
        VStack(spacing: 14) {
            Button("Finish loading") { loading = false }
            Command(sections: loading ? [] : [
                .init(id: "settings", title: "Settings", actions: [.init("Profile", value: "Profile")]),
            ], query: nil, actionAppearance: [
                "Profile": .init(shortcutLabel: "⌘P", shortcut: KeyboardShortcut("p")),
            ]) { result = $0 }
            .loading(loading ? "Loading commands" : nil)
            .footer {
                Button("Command help") { result = "Help selected" }
            }
            Text(result).accessibilityIdentifier("command-state-result")
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .shadcnTheme(Theme(preset: .nova))
    }
}

private struct CommandScreenshotFixture: View {
    let query: String
    var loading = false
    var showsFooter = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = Theme(preset: .nova)
        let sections: [Command<String>.Section] = [
            .init(id: "suggestions", title: "Suggestions", actions: [
                .init("Calendar", value: "calendar"), .init("Search Emoji", value: "emoji"),
                .init("Calculator", value: "calculator", isEnabled: false),
            ]),
            .init(id: "settings", title: "Settings", actions: [
                .init("Profile", value: "profile"), .init("Billing", value: "billing"),
                .init("Settings", value: "settings"),
            ]),
        ]
        let command = Command(sections: sections, query: .constant(query),
                                 searchPrompt: "Type a command or search...", emptyMessage: "No results found.",
                                 actionAppearance: [
                                    "calendar": .init(systemImage: "calendar"),
                                    "emoji": .init(systemImage: "face.smiling"),
                                    "calculator": .init(systemImage: "plus.forwardslash.minus"),
                                    "profile": .init(systemImage: "person", shortcutLabel: "⌘P"),
                                    "billing": .init(systemImage: "creditcard", shortcutLabel: "⌘B"),
                                    "settings": .init(systemImage: "gearshape", shortcutLabel: "⌘S"),
                                 ]) { _ in }
            .loading(loading ? "Loading commands" : nil)
        return Group {
            if showsFooter {
                command.footer {
                    HStack {
                        Text("Command palette").font(.caption)
                        Spacer()
                        Text("↑ ↓  Navigate   ↵  Select").font(.system(.caption, design: .monospaced))
                    }
                }
            } else {
                command
            }
        }
            .shadcnTheme(theme)
            .frame(width: 384)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.palette(for: scheme).background)
            .ignoresSafeArea()
    }
}

private struct ContextMenuScreenshotFixture: View {
    let rtl: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        let theme = Theme(preset: .nova, light: light)
        return Text(rtl ? "انقر بزر الماوس الأيمن هنا" : "Right click here")
            .modifier(Shadcn.ContextMenu(triggerStyle: .outline) {
                Button(rtl ? "رجوع" : "Back") {}
                Button(rtl ? "تقدم" : "Forward") {}.disabled(true)
                Button(rtl ? "إعادة تحميل" : "Reload") {}
                Menu(rtl ? "المزيد من الأدوات" : "More Tools") {
                    Button(rtl ? "حفظ الصفحة..." : "Save Page...") {}
                }
            })
            .font(.custom("Geist-Regular", size: 14))
            .shadcnTheme(theme)
            .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.palette(for: scheme).background)
            .ignoresSafeArea()
    }
}

private struct DropdownMenuInteractionFixture: View {
    @State private var result = "No action"

    var body: some View {
        VStack(spacing: 24) {
            DropdownMenu {
                Section(header: Text("My Account")) {
                    Button("Profile") { result = "Profile selected" }
                    Button("API") { result = "API selected" }
                        .disabled(true)
                    Button("Settings") { result = "Settings selected" }
                }
                Menu("Invite users") {
                    Button("Email") { result = "Email selected" }
                }
            } trigger: {
                Text("Open actions")
            }
            Spacer()
            Text(result)
                .accessibilityIdentifier("dropdown-result")
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .shadcnTheme(Theme(preset: .nova))
    }
}

private struct DropdownMenuScreenshotFixture: View {
    let rtl: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        let theme = Theme(preset: .nova, light: light)
        return DropdownMenu {
            Section(header: Text(rtl ? "الحساب" : "My Account")) {
                Button(rtl ? "الملف الشخصي" : "Profile") {}
                Button(rtl ? "الفوترة" : "Billing") {}
                Button(rtl ? "الإعدادات" : "Settings") {}
            }
            Divider()
            Button(rtl ? "الفريق" : "Team") {}
            Menu(rtl ? "دعوة المستخدمين" : "Invite users") {
                Button(rtl ? "البريد الإلكتروني" : "Email") {}
                Button(rtl ? "رسالة" : "Message") {}
            }
            Button("API") {}.disabled(true)
        } trigger: {
            Text(rtl ? "افتح القائمة" : "Open")
        }
        .font(.custom("Geist-Medium", size: 14))
        .shadcnTheme(theme)
        .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
        .padding(.leading, 24)
        .padding(.top, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette(for: scheme).background)
        .ignoresSafeArea()
    }
}

@available(iOS 16, *)
@MainActor
private enum TextareaPlaceholderProbe {
    static func verify(in root: UIViewController) async throws {
        let appearances: [(DynamicTypeSize, Font?)] = [
            (.large, nil),
            (.accessibility1, nil),
            (.large, .system(size: 23, weight: .semibold, design: .monospaced)),
        ]
        for (category, override) in appearances {
            let placeholder = try await renderInk(in: root, value: "", category: category, font: override)
            let entered = try await renderInk(in: root, value: "Hg", category: category, font: override)
            guard abs(placeholder.minX - entered.minX) <= 1, abs(placeholder.minY - entered.minY) <= 1,
                  abs(placeholder.width - entered.width) <= 1, abs(placeholder.height - entered.height) <= 1 else {
                throw failure("Textarea placeholder \(placeholder) does not match entered text \(entered) at \(category)")
            }
        }
    }

    private static func renderInk(
        in root: UIViewController, value: String, category: DynamicTypeSize, font: Font?
    ) async throws -> CGRect {
        var palette = Palette.neutralLight
        palette.foreground = .red
        palette.mutedForeground = .red
        let content = Textarea("Message", text: .constant(value), placeholder: "Hg")
            .shadcnTheme(Theme(preset: .nova, light: palette))
            .font(font)
            .dynamicTypeSize(category)
            .environment(\.colorScheme, .light)
            .frame(width: 230, height: 90)
            .background(Color.white)
        let host = UIHostingController(rootView: content)
        let bounds = CGRect(x: 0, y: 0, width: 230, height: 90)
        root.addChild(host)
        host.view.frame = bounds
        root.view.addSubview(host.view)
        host.didMove(toParent: root)
        defer {
            host.willMove(toParent: nil)
            host.view.removeFromSuperview()
            host.removeFromParent()
        }
        root.view.layoutIfNeeded()
        try await Task.sleep(nanoseconds: 32_000_000)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = true
        format.preferredRange = .standard
        var rendered = false
        let screenshot = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            rendered = host.view.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
        guard rendered, let bitmap = screenshot.cgImage, let ink = inkBounds(in: bitmap) else {
            throw failure("Could not render Textarea ink for \(value.isEmpty ? "placeholder" : "entered text")")
        }
        return ink
    }

    private static func inkBounds(in bitmap: CGImage) -> CGRect? {
        let width = bitmap.width
        let height = bitmap.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let copied = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(bitmap, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard copied else { return nil }
        var ink = CGRect.null
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let red = Int(pixels[offset])
                let green = Int(pixels[offset + 1])
                let blue = Int(pixels[offset + 2])
                if red - max(green, blue) >= 60 {
                    ink = ink.union(CGRect(x: CGFloat(x), y: CGFloat(y), width: 1, height: 1))
                }
            }
        }
        return ink.isNull ? nil : ink
    }

    private static func failure(_ message: String) -> CocoaError {
        CocoaError(.validationMissingMandatoryProperty, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

private struct TextFieldScreenshotFixture: View {
    enum Example { case input, basicInput, rtlInput, textarea, textareaField, textareaDisabled, textareaInvalid, textareaRTL }

    let example: Example
    @State private var value = ""
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = Theme(preset: .nova)
        let palette = theme.palette(for: scheme)
        return VStack(alignment: .leading, spacing: 0) {
            switch example {
            case .input, .rtlInput:
                let rtl = example == .rtlInput
                let label = rtl ? "مفتاح API" : "API Key"
                fieldLabel(label)
                Input(label, text: $value, placeholder: "sk-...", secure: true)
                    .font(fieldFont)
                    .padding(.top, 2)
                description(rtl ? "مفتاح API الخاص بك مشفر ومخزن بأمان."
                    : "Your API key is encrypted and stored securely.", palette: palette)
                    .padding(.top, 3)
            case .basicInput:
                Input("Text", text: $value, placeholder: "Enter text")
                    .font(fieldFont)
            case .textarea:
                Textarea("Message", text: $value, placeholder: "Type your message here.")
                    .font(fieldFont)
                    .frame(height: 64)
            case .textareaField:
                fieldLabel("Message")
                description("Enter your message below.", palette: palette)
                    .padding(.top, 5)
                Textarea("Message", text: $value, placeholder: "Type your message here.")
                    .font(fieldFont)
                    .frame(height: 64)
                    .padding(.top, 8)
            case .textareaDisabled, .textareaInvalid, .textareaRTL:
                let rtl = example == .textareaRTL
                let disabled = example == .textareaDisabled
                let invalid = example == .textareaInvalid
                let title = rtl ? "التعليقات" : "Message"
                fieldLabel(title)
                    .foregroundColor(invalid ? palette.destructive : palette.foreground)
                    .opacity(disabled ? 0.5 : 1)
                Textarea(title, text: $value,
                                   placeholder: rtl ? "تعليقاتك تساعدنا على التحسين..." : "Type your message here.",
                                   invalid: invalid)
                    .font(fieldFont)
                    .frame(height: 64)
                    .disabled(disabled)
                    .padding(.top, 8)
                if rtl || invalid {
                    description(rtl ? "شاركنا أفكارك حول خدمتنا." : "Please enter a valid message.", palette: palette)
                        .padding(.top, 7)
                }
            }
        }
        .font(.custom("Geist-Regular", size: 14))
        .foregroundColor(palette.foreground)
        .shadcnTheme(theme)
        .frame(width: example == .textareaRTL ? 320 : 672, alignment: .leading)
        .environment(\.layoutDirection, example == .rtlInput || example == .textareaRTL ? .rightToLeft : .leftToRight)
        .padding(.leading, 24)
        .padding(.top, example == .basicInput ? 18 : 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.background)
        .ignoresSafeArea()
    }

    private func fieldLabel(_ title: String) -> some View {
        Text(title).font(.custom("Geist-Medium", size: 14)).frame(height: 19)
    }

    private var fieldFont: Font { .custom("Geist-Regular", size: 16) }

    private func description(_ text: String, palette: Palette) -> some View {
        Text(text).foregroundColor(palette.mutedForeground).frame(height: 20)
    }
}

private struct RadioGroupScreenshotFixture: View {
    enum Example: String, CaseIterable {
        case initial = "default-initial"
        case compactSelected = "default-compact"
        case disabled = "disabled-initial"
        case descriptions = "description-initial"
    }

    @Environment(\.colorScheme) private var scheme
    @State private var selection: String?
    let example: Example

    init(example: Example) {
        self.example = example
        switch example {
        case .initial, .descriptions: _selection = State(initialValue: "comfortable")
        case .compactSelected: _selection = State(initialValue: "compact")
        case .disabled: _selection = State(initialValue: "option2")
        }
    }

    var body: some View {
        let theme = Theme(preset: .nova)
        let disabled = example == .disabled
        let choices = disabled ? [
            Choice("Disabled", value: "option1", isEnabled: false),
            Choice("Option 2", value: "option2"),
            Choice("Option 3", value: "option3"),
        ] : [
            Choice("Default", value: "default"),
            Choice("Comfortable", value: "comfortable"),
            Choice("Compact", value: "compact"),
        ]
        let descriptions = example == .descriptions ? [
            "default": "Standard spacing for most use cases.",
            "comfortable": "More space between elements.",
            "compact": "Minimal spacing for dense layouts.",
        ] : [:]
        return RadioGroup(choices, selection: $selection, descriptions: descriptions)
            .font(.custom(disabled ? "Geist-Regular" : "Geist-Medium", size: 14))
            .shadcnTheme(theme)
            .padding(.horizontal, 24)
            .padding(.top, example == .descriptions ? 20 : (disabled ? 12 : 10))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.palette(for: scheme).background)
            .ignoresSafeArea()
    }
}

private struct CheckboxScreenshotFixture: View {
    enum Example: String, CaseIterable {
        case initial = "default-initial"
        case checked = "default-checked"
        case basic = "basic-initial"
        case disabled = "disabled-initial"
    }

    @Environment(\.colorScheme) private var scheme
    @State private var termsAccepted: Bool
    @State private var additionalTerms = true
    @State private var unavailableNotifications = false
    @State private var notifications = false
    let example: Example

    init(example: Example) {
        self.example = example
        _termsAccepted = State(initialValue: example == .checked)
    }

    var body: some View {
        let theme = Theme(preset: .nova)
        let palette = theme.palette(for: scheme)
        let simple = example == .basic || example == .disabled
        return Group {
            if simple {
                if example == .basic {
                    Toggle("Accept terms and conditions", isOn: $termsAccepted)
                } else {
                    Toggle("Enable notifications", isOn: $unavailableNotifications).disabled(true)
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Toggle("Accept terms and conditions", isOn: $termsAccepted)
                    Toggle(isOn: $additionalTerms) {
                        fieldLabel(
                            "Accept terms and conditions",
                            description: "By clicking this checkbox, you agree to the terms.",
                            palette: palette
                        )
                    }
                    .padding(.top, 5)
                    Toggle("Enable notifications", isOn: $unavailableNotifications)
                        .disabled(true)
                        .padding(.top, 7)
                    Toggle(isOn: $notifications) {
                        fieldLabel(
                            "Enable notifications",
                            description: "You can enable or disable notifications at any time.",
                            palette: palette
                        )
                    }
                    .padding(.horizontal, 11)
                    .frame(width: 384, height: 65, alignment: .leading)
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.border))
                    .padding(.top, 8)
                }
            }
        }
        .toggleStyle(CheckboxStyle())
        .font(.custom("Geist-Medium", size: 14))
        .shadcnTheme(theme)
        .padding(.leading, simple ? 89 : 12)
        .padding(.top, simple ? 12 : 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.background)
        .ignoresSafeArea()
    }

    private func fieldLabel(_ title: String, description: String, palette: Palette) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).frame(height: 18)
            Text(description)
                .font(.custom("Geist-Regular", size: 14))
                .foregroundColor(palette.mutedForeground)
                .frame(height: 20)
        }
    }
}

@MainActor
private final class SwitchDisabledAppearanceState: ObservableObject {
    @Published var isDisabled = false
}

private struct SwitchDisabledAppearanceFixture: View {
    @ObservedObject var state: SwitchDisabledAppearanceState

    var body: some View {
        let paint = Color(red: 1, green: 0, blue: 1)
        var palette = Palette.neutralLight
        palette.input = paint
        return VStack(spacing: 0) {
            Toggle(isOn: .constant(false)) { EmptyView() }
                .toggleStyle(SwitchStyle())
                .frame(height: 44)
            Button {} label: {
                Capsule().fill(paint)
                    .frame(width: 32, height: 18.4)
                    .compositingGroup()
                    .frame(minHeight: 44)
            }
            .buttonStyle(PlainButtonStyle())
            .frame(height: 44)
        }
        .disabled(state.isDisabled)
        .frame(width: 128, height: 88)
        .background(Color.white)
        .shadcnTheme(Theme(preset: .nova, light: palette))
        .environment(\.colorScheme, .light)
    }
}

@MainActor
private enum SwitchDisabledAppearanceProbe {
    static func verify(in root: UIViewController) async throws {
        let state = SwitchDisabledAppearanceState()
        let host = UIHostingController(rootView: SwitchDisabledAppearanceFixture(state: state))
        root.addChild(host)
        host.view.frame = CGRect(x: 32, y: 80, width: 128, height: 88)
        root.view.addSubview(host.view)
        host.didMove(toParent: root)
        defer {
            host.willMove(toParent: nil)
            host.view.removeFromSuperview()
            host.removeFromParent()
        }

        let enabled = try await paintLevels(in: host.view)
        guard enabled.allSatisfy({ $0 > 220 }) else {
            throw failure("Both enabled Switch and reference Button must render: \(enabled)")
        }
        state.isDisabled = true
        let disabled = try await paintLevels(in: host.view)
        guard zip(enabled, disabled).allSatisfy({ pair in pair.1 > 20 && pair.0 - pair.1 > 30 }),
              abs(disabled[0] - disabled[1]) <= 10 else {
            throw failure("Switch track should dim once like a native plain Button: \(enabled) → \(disabled)")
        }
        state.isDisabled = false
        let restored = try await paintLevels(in: host.view)
        guard restored == enabled else {
            throw failure("Re-enabling the same Switch and Button must restore the colors: \(enabled) → \(restored)")
        }
    }

    private static func paintLevels(in view: UIView) async throws -> [Int] {
        view.layoutIfNeeded()
        try await Task.sleep(nanoseconds: 64_000_000)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        var rendered = false
        let screenshot = UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { _ in
            rendered = view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
        guard rendered, let bitmap = screenshot.cgImage else {
            throw failure("Could not render the hosted Switch")
        }

        let width = bitmap.width
        let height = bitmap.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let copied = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(bitmap, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            return true
        }
        guard copied else { throw failure("Could not read the Switch and reference Button pixels") }
        var peaks = [0, 0]
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let paint = min(Int(pixels[offset]), Int(pixels[offset + 2])) - Int(pixels[offset + 1])
                let row = y < height / 2 ? 0 : 1
                peaks[row] = max(peaks[row], paint)
            }
        }
        return peaks
    }

    private static func failure(_ message: String) -> CocoaError {
        CocoaError(.validationMissingMandatoryProperty, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

private struct SwitchScreenshotFixture: View {
    enum Example: String, CaseIterable {
        case off = "default-initial"
        case on = "default-on"
        case disabled = "disabled-initial"
    }

    @Environment(\.colorScheme) private var scheme
    @State private var isOn: Bool
    let example: Example

    init(example: Example) {
        self.example = example
        _isOn = State(initialValue: example == .on)
    }

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        light.primary = .black
        let theme = Theme(preset: .nova, light: light)
        let disabled = example == .disabled
        return Toggle(disabled ? "Disabled" : "Airplane Mode", isOn: $isOn)
            .toggleStyle(SwitchStyle())
            .disabled(disabled)
            .font(.custom("Geist-Medium", size: 14))
            .shadcnTheme(theme)
            .padding(.horizontal, 24)
            .padding(.top, 11)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.palette(for: scheme).background)
            .ignoresSafeArea()
    }
}

private struct ChartAxesScreenshotFixture: View {
    let showsLegend: Bool
    let fixedViewport: Bool
    let showsTooltip: Bool
    @Environment(\.colorScheme) private var scheme
    @State private var selection: Int?

    init(showsLegend: Bool, fixedViewport: Bool = true, showsTooltip: Bool = false, initialSelection: Int? = nil) {
        self.showsLegend = showsLegend
        self.fixedViewport = fixedViewport
        self.showsTooltip = showsTooltip
        _selection = State(initialValue: initialSelection)
    }

    var body: some View {
        let theme = Theme(preset: .nova)
        BarChart(labels: ["January", "February", "March", "April", "May", "June"], series: [
            .init("Desktop", values: [186, 305, 237, 73, 209, 214], color: Color(.sRGB, red: 37 / 255, green: 99 / 255, blue: 235 / 255)),
            .init("Mobile", values: [80, 200, 120, 190, 130, 140], color: Color(.sRGB, red: 96 / 255, green: 165 / 255, blue: 250 / 255)),
        ], selection: $selection, axes: BarChart.Axes(preferredUpperBound: 320) { String($0.prefix(3)) },
           showsLegend: showsLegend, showsTooltip: showsTooltip)
            .frame(width: fixedViewport ? 662 : nil, height: fixedViewport ? 364 : 260)
            .padding(.leading, 29)
            .padding(.trailing, fixedViewport ? 0 : 29)
            .padding(.top, fixedViewport ? 29 : 96)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.palette(for: scheme).background)
            .shadcnTheme(theme)
            .ignoresSafeArea()
    }
}

private struct ResizableScreenshotFixture: View {
    enum Example: String, CaseIterable { case `default`, handle, vertical, rtl }
    let example: Example
    @Environment(\.colorScheme) private var scheme
    @State private var primaryFraction: CGFloat
    @State private var nestedFraction: CGFloat = 0.25

    init(example: Example) {
        self.example = example
        _primaryFraction = State(initialValue: example == .handle || example == .vertical ? 0.25 : 0.5)
    }

    var body: some View {
        let theme = Theme(preset: .nova)
        let palette = theme.palette(for: scheme)
        let nested = example == .default || example == .rtl
        return Group {
            if nested {
                ResizablePanelGroup(fraction: $primaryFraction) {
                    label(example == .rtl ? "واحد" : "One")
                } second: {
                    ResizablePanelGroup(.vertical, fraction: $nestedFraction) {
                        label(example == .rtl ? "اثنان" : "Two")
                    } second: {
                        label(example == .rtl ? "ثلاثة" : "Three")
                    }
                }
            } else {
                ResizablePanelGroup(example == .vertical ? .vertical : .horizontal, fraction: $primaryFraction,
                                     showsHandle: example == .handle) {
                    label(example == .vertical ? "Header" : "Sidebar")
                } second: {
                    label("Content")
                }
            }
        }
        .padding(1)
        .frame(width: 384, height: nested ? 202 : 200)
        .foregroundColor(palette.foreground)
        .clipShape(RoundedRectangle(cornerRadius: theme.cornerRadius))
        .overlay(RoundedRectangle(cornerRadius: theme.cornerRadius).strokeBorder(palette.border).allowsHitTesting(false))
        .shadcnTheme(theme)
        .environment(\.layoutDirection, example == .rtl ? .rightToLeft : .leftToRight)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.background)
        .ignoresSafeArea()
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(example == .rtl ? .system(size: 16, weight: .semibold) : .custom("Geist-SemiBold", size: 16))
    }
}
private struct SidebarInitialScreenshotFixture: View {
    @Environment(\.colorScheme) private var scheme
    @State private var isOpen = false

    var body: some View {
        let theme = Theme(preset: .nova)
        Sidebar(isOpen: $isOpen) {
            Text("Projects")
        } content: {
            SidebarTrigger(isOpen: $isOpen) {
                Label("Toggle Sidebar", systemImage: "sidebar.left")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 16, weight: .medium))
            }
            .buttonStyle(Shadcn.ButtonStyle(.ghost, size: .iconSmall))
            .position(x: 50, y: 56)
        }
        .shadcnTheme(theme)
        .background(theme.palette(for: scheme).background)
        .ignoresSafeArea()
    }
}

@MainActor
private struct IOSProgressMotionFixture: View {
    @State private var value = 0.25
    @State private var marker = Color.red
    @State private var pulse = false

    var body: some View {
        var palette = Palette.neutralLight
        palette.primary = .black
        palette.muted = Color(red: 1, green: 0.75, blue: 0.25)
        return ZStack {
            Color.white
            VStack(spacing: 30) {
                marker.frame(width: 20, height: 20)
                Shadcn.Progress(value: value).environment(\.layoutDirection, .leftToRight)
                Shadcn.Progress(value: value).environment(\.layoutDirection, .rightToLeft)
            }
            .frame(width: 200)
            .shadcnTheme(Theme(preset: .nova, light: palette))
        }
        .overlay(Color.gray.frame(width: 16, height: 16).opacity(pulse ? 0.2 : 1), alignment: .bottomTrailing)
        .ignoresSafeArea()
        .preferredColorScheme(.light)
        .onAppear {
            withAnimation(.linear(duration: 0.5).repeatForever(autoreverses: true)) { pulse = true }
            waitForRecording()
        }
    }

    private func waitForRecording() {
        guard let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let start = directory.appendingPathComponent("progress-start")
        if FileManager.default.fileExists(atPath: start.path) {
            transition(to: 0.75, marker: Color(red: 0, green: 1, blue: 0))
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(600)) {
                recordReversal(delays: [52, 76, 100][...])
            }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(40)) {
                waitForRecording()
            }
        }
    }

    private func recordReversal(delays: ArraySlice<Int>) {
        guard let delay = delays.first else {
            marker = .red
            return
        }
        transition(to: 0.25, marker: .blue)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(450)) {
            transition(to: 0.75, marker: .yellow)
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay)) {
                transition(to: 0.25, marker: Color(red: 1, green: 0, blue: 1))
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(450)) {
                    recordReversal(delays: delays.dropFirst())
                }
            }
        }
    }

    private func transition(to value: Double, marker: Color) {
        self.marker = marker
        self.value = value
    }
}

private struct ProgressAccessibilityFixture: View {
    var body: some View {
        VStack(spacing: 24) {
            Shadcn.Progress(value: 0.66, accessibilityLabel: "Download progress")
            Shadcn.Progress("Upload progress", value: 56, total: 100)
            Shadcn.Progress("تقدم الرفع", value: 56, total: 100, valueLabel: "٥٦%")
                .environment(\.layoutDirection, .rightToLeft)
        }
        .padding(24)
        .shadcnTheme(Theme(preset: .nova))
    }
}

private struct ProgressScreenshotFixture: View {
    enum Example: String, CaseIterable { case `default`, label, rtl }

    @Environment(\.colorScheme) private var scheme
    let example: Example

    var body: some View {
        let theme = Theme(preset: .nova)
        let rtl = example == .rtl
        Group {
            if example == .default {
                Shadcn.Progress(value: 0.66)
            } else {
                Shadcn.Progress(rtl ? "تقدم الرفع" : "Upload progress", value: 56, total: 100,
                                valueLabel: rtl ? "٥٦%" : nil)
                    .font(rtl ? .system(size: 14) : .custom("Geist-Regular", size: 14))
                    .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
            }
        }
        .frame(width: 403.2)
        .shadcnTheme(theme)
        .padding([.leading, .top], 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette(for: scheme).background)
        .ignoresSafeArea()
    }
}

private struct StatusInitialScreenshotFixture: View {
    enum Example { case kbd, skeleton, spinner }

    let example: Example
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = Theme(preset: .nova)
        let palette = theme.palette(for: scheme)
        return Group {
            switch example {
            case .kbd:
                VStack(spacing: 16) {
                    KbdGroup {
                        ForEach(["⌘", "⇧", "⌥", "⌃"], id: \.self) { Kbd($0) }
                    }
                    KbdGroup {
                        Kbd("Ctrl")
                        Text("+").font(.system(size: 14)).accessibilityHidden(true)
                        Kbd("B")
                    }
                }
                .frame(maxWidth: .infinity)
            case .skeleton:
                HStack(spacing: 16) {
                    Skeleton(cornerRadius: 24, animates: false).frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 8) {
                        Skeleton(animates: false).frame(width: 250, height: 16)
                        Skeleton(animates: false).frame(width: 200, height: 16)
                    }
                }
            case .spinner:
                HStack(spacing: 10) {
                    Spinner(accessibilityLabel: "Processing payment", animates: false)
                    Text("Processing payment...")
                        .font(.system(size: 14, weight: .medium))
                    Spacer(minLength: 0)
                    Text("$100.00")
                        .font(.system(size: 14).monospacedDigit())
                }
                .padding(.horizontal, 13)
                .frame(width: 320, height: 42)
                .background(RoundedRectangle(cornerRadius: 16).fill(palette.muted.opacity(0.5)))
            }
        }
        .foregroundColor(palette.foreground)
        .shadcnTheme(theme)
        .padding([.leading, .top, .bottom], 24)
        .padding(.trailing, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.background)
        .ignoresSafeArea()
    }
}
