import CoreText
import SwiftUI
import UIKit

@main
final class IOSAuditApp: NSObject, UIApplicationDelegate {}

@objc(IOSAuditSceneDelegate)
final class IOSAuditSceneDelegate: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?
    private var animationMarker: UIWindow?
    private var comparisonFontsRegistered = false

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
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

        if ProcessInfo.processInfo.arguments.contains("--code-block-copy-interaction") {
            let arguments = ProcessInfo.processInfo.arguments
            window.rootViewController = UIHostingController(rootView: CodeBlockCopyInteractionFixture(
                disabled: arguments.contains("--code-block-copy-disabled"),
                keepsFeedbackDuringContentChange: arguments.contains("--code-block-copy-content-change")
            ))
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

        if ProcessInfo.processInfo.arguments.contains("--carousel-interaction") {
            let rightToLeft = ProcessInfo.processInfo.arguments.contains("--carousel-rtl")
            window.rootViewController = UIHostingController(rootView: CarouselInteractionFixture(rightToLeft: rightToLeft))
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
                showsOverflowNavigation: arguments.contains("--menus-navigation-overflow")
            ))
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--dialog-touch") {
            window.rootViewController = UIHostingController(rootView: DialogTouchAuditFixture(
                centered: ProcessInfo.processInfo.arguments.contains("--centered-dialog-touch")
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

        let commandDialogArguments = ProcessInfo.processInfo.arguments
        let compactCommandDialog = commandDialogArguments.contains("--command-dialog-footer-interaction")
        if compactCommandDialog || commandDialogArguments.contains("--command-dialog-interaction") {
            window.rootViewController = UIHostingController(rootView: CommandDialogInteractionFixture(
                reopenAfterAction: commandDialogArguments.contains("--command-dialog-reopen"),
                focusSearchOnOpen: !commandDialogArguments.contains("--command-dialog-focus-close"),
                compact: compactCommandDialog
            ))
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--command-states-interaction") {
            window.rootViewController = UIHostingController(rootView: CommandStatesInteractionFixture())
            window.makeKeyAndVisible()
            return
        }

        if #available(iOS 17, *), ProcessInfo.processInfo.arguments.contains("--overlay-focus") {
            window.rootViewController = UIHostingController(rootView: OverlayFocusInteractionFixture())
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
            let arguments = ProcessInfo.processInfo.arguments
            let entry: PopoverFocusInteractionFixture.Entry
            if arguments.contains("--popover-stock-trigger") {
                entry = .stock
            } else if arguments.contains("--popover-trigger") {
                entry = .slot
            } else {
                entry = .legacy
            }
            window.rootViewController = UIHostingController(rootView: PopoverFocusInteractionFixture(entry: entry))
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

        Task { @MainActor in
            do {
                if ProcessInfo.processInfo.arguments.contains("--disabled-indicator-compositing") {
                    let output = try prepareOutputDirectory()
                    let result = try await DisabledIndicatorCompositingProbe.run(in: root, output: output)
                    try saveSummary(result)
                    return
                }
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

    private typealias AlertCardComparison = (filename: String, viewport: [Int], content: () -> AnyView)

    private func loadAlertCardComparisons(_ name: String, explicit: Bool) throws -> [AlertCardComparison] {
        guard let manifest = Bundle.main.url(forResource: "parity-plan", withExtension: "json") else { return [] }
        if !explicit && ["geist_regular", "geist_medium"].contains(where: {
            Bundle.main.url(forResource: $0, withExtension: "ttf") == nil
        }) {
            return []
        }
        let cases = try AlertCardScreenshotCase.load(name, from: Data(contentsOf: manifest))
        return try cases.map { item in
            let filename = "\(name)-\(item.variant)-initial"
            if name == "alert", let variant = AlertScreenshotFixture.Example(rawValue: item.variant) {
                return (filename, item.viewport, { AnyView(AlertScreenshotFixture(example: variant)) })
            }
            if name == "card", let variant = CardScreenshotFixture.Example(rawValue: item.variant) {
                return (filename, item.viewport, { AnyView(CardScreenshotFixture(example: variant)) })
            }
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: filename])
        }
    }

    private func captureAlertCardComparison(
        _ item: AlertCardComparison, dark: Bool, root: UIViewController, window: UIWindow, outputDirectory: URL
    ) async throws {
        let scheme: ColorScheme = dark ? .dark : .light
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        let host = UIHostingController(rootView: item.content()
            .environment(\.colorScheme, scheme)
            .environment(\.locale, Locale(identifier: "en_US")))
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
        try await Task.sleep(nanoseconds: 32_000_000)
        var bounds = root.view.bounds
        guard CGFloat(item.viewport[0]) <= bounds.width, CGFloat(item.viewport[1]) <= bounds.height else {
            throw CocoaError(.fileWriteUnknown, userInfo: [
                NSLocalizedDescriptionKey: "Viewport \(item.viewport) does not fit \(bounds.size) for \(item.filename)"
            ])
        }
        bounds.size = CGSize(width: item.viewport[0], height: item.viewport[1])
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        format.opaque = true
        var captureSucceeded = false
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            captureSucceeded = root.view.drawHierarchy(in: root.view.bounds, afterScreenUpdates: true)
        }
        guard captureSucceeded, let data = image.pngData() else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: item.filename])
        }
        let appearance = dark ? "dark" : "light"
        try data.write(to: outputDirectory.appendingPathComponent("\(item.filename)-\(appearance).png"))
    }

    private func saveSummary(_ result: String) throws {
        let outputDirectory = try prepareOutputDirectory()
        try result.write(to: outputDirectory.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
    }

    private typealias PlannedCapture = (filename: String, viewport: [Int], comparison: () -> AnyView)

    private func loadPlannedCaptures(_ name: String, explicit: Bool) throws -> [PlannedCapture] {
        guard ["accordion", "checkbox", "collapsible", "chart", "command", "context-menu", "dropdown-menu", "input", "radio-group", "switch", "table", "textarea", "toast"].contains(name),
              let manifest = Bundle.main.url(forResource: "parity-plan", withExtension: "json") else { return [] }
        if !explicit && name != "toast" {
            // These viewports require the tablet selected by the capture plan.
            if ["chart", "command", "context-menu", "dropdown-menu", "input", "table", "textarea"].contains(name) || ["geist_regular", "geist_medium"].contains(where: {
                Bundle.main.url(forResource: $0, withExtension: "ttf") == nil
            }) {
                return []
            }
        }
        let cases = try PlannedScreenshotCase.load(name, from: Data(contentsOf: manifest))
        return try cases.map { item in
            let invalidCase = CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: "\(name)-\(item.caseName)"])
            switch name {
            case "accordion":
                guard let example = AccordionScreenshotFixture.Example(rawValue: item.caseName) else { throw invalidCase }
                return ("accordion-\(item.caseName)", item.viewport, {
                    AnyView(AccordionScreenshotFixture(example: example))
                })
            case "chart":
                guard item.variant == "example-axis", item.status == "initial" else { throw invalidCase }
                return ("chart-\(item.caseName)", item.viewport, {
                    AnyView(ChartAxesScreenshotFixture())
                })
            case "collapsible":
                guard item.variant == "default", item.status == "initial" || item.status == "open" else { throw invalidCase }
                return ("collapsible-\(item.caseName)", item.viewport, {
                    AnyView(CollapsibleScreenshotFixture(expanded: item.status == "open"))
                })
            case "table":
                guard item.status == "initial", let example = TableScreenshotFixture.Example(rawValue: item.variant)
                else { throw invalidCase }
                return ("table-\(item.caseName)", item.viewport, {
                    AnyView(TableScreenshotFixture(example: example))
                })
            case "command":
                switch (item.variant, item.status) {
                case ("default", "loading"):
                    return ("command-\(item.caseName)", item.viewport, {
                        AnyView(CommandScreenshotFixture(query: "xyz", loading: true, showsFooter: true))
                    })
                case ("footer", "initial"):
                    return ("command-\(item.caseName)", item.viewport, {
                        AnyView(CommandScreenshotFixture(query: "", showsFooter: true))
                    })
                case ("shortcuts", "open"):
                    return ("command-\(item.caseName)", item.viewport, {
                        AnyView(CommandShortcutsScreenshotFixture())
                    })
                default: break
                }
                if item.variant == "dialog" {
                    guard ["initial", "open"].contains(item.status) else { throw invalidCase }
                    return ("command-\(item.caseName)", item.viewport, {
                        AnyView(CommandDialogScreenshotFixture(open: item.status == "open"))
                    })
                }
                guard item.variant == "default" else { throw invalidCase }
                let query: String
                switch item.status {
                case "initial": query = ""
                case "filtered": query = "Calendar"
                case "empty": query = "xyz"
                default: throw invalidCase
                }
                return ("command-\(item.caseName)", item.viewport, {
                    AnyView(CommandScreenshotFixture(query: query))
                })
            case "context-menu":
                guard item.status == "initial", ["default", "rtl"].contains(item.variant) else { throw invalidCase }
                return ("context-menu-\(item.caseName)", item.viewport, {
                    AnyView(ContextMenuScreenshotFixture(rtl: item.variant == "rtl"))
                })
            case "dropdown-menu":
                guard item.status == "initial", ["default", "rtl"].contains(item.variant) else { throw invalidCase }
                return ("dropdown-menu-\(item.caseName)", item.viewport, {
                    AnyView(DropdownMenuScreenshotFixture(rtl: item.variant == "rtl"))
                })
            case "input", "textarea":
                let example: TextFieldScreenshotFixture.Example
                switch (name, item.caseName) {
                case ("input", "default-initial"): example = .input
                case ("input", "basic-initial"): example = .basicInput
                case ("textarea", "default-initial"): example = .textarea
                case ("textarea", "field-initial"): example = .textareaField
                case ("textarea", "rtl-initial"): example = .textareaRTL
                case ("textarea", "invalid-initial"): example = .textareaInvalid
                case ("textarea", "disabled-initial"): example = .textareaDisabled
                default: throw invalidCase
                }
                return ("\(name)-\(item.caseName)", item.viewport, {
                    AnyView(TextFieldScreenshotFixture(example: example))
                })
            case "checkbox":
                guard let example = CheckboxScreenshotFixture.Example(rawValue: item.caseName) else { throw invalidCase }
                return ("checkbox-\(item.caseName)", item.viewport, {
                    AnyView(CheckboxScreenshotFixture(example: example))
                })
            case "radio-group":
                guard let example = RadioGroupScreenshotFixture.Example(rawValue: item.caseName) else { throw invalidCase }
                return ("radio-group-\(item.caseName)", item.viewport, {
                    AnyView(RadioGroupScreenshotFixture(example: example))
                })
            case "switch":
                guard let example = SwitchScreenshotFixture.Example(rawValue: item.caseName) else { throw invalidCase }
                return ("switch-\(item.caseName)", item.viewport, {
                    AnyView(SwitchScreenshotFixture(example: example))
                })
            case "toast":
                guard let example = ToastScreenshotFixture.Example(rawValue: item.caseName) else { throw invalidCase }
                let viewport = CGSize(width: item.viewport[0], height: item.viewport[1])
                return ("toast-\(item.caseName)", item.viewport, {
                    AnyView(ToastScreenshotFixture(example: example, viewport: viewport))
                })
            default:
                throw invalidCase
            }
        }
    }

    private func capturePlannedScreenshot(
        _ item: PlannedCapture, dark: Bool, root: UIViewController, window: UIWindow, outputDirectory: URL
    ) async throws {
        let scheme: ColorScheme = dark ? .dark : .light
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        let host = UIHostingController(rootView: item.comparison()
            .environment(\.colorScheme, scheme)
            .environment(\.locale, Locale(identifier: "en_US")))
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
        try await Task.sleep(nanoseconds: 32_000_000)

        var bounds = root.view.bounds
        guard CGFloat(item.viewport[0]) <= bounds.width, CGFloat(item.viewport[1]) <= bounds.height else {
            throw CocoaError(.fileWriteUnknown, userInfo: [
                NSLocalizedDescriptionKey: "Viewport \(item.viewport) does not fit \(bounds.size) for \(item.filename)"
            ])
        }
        bounds.size = CGSize(width: item.viewport[0], height: item.viewport[1])
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        format.opaque = true
        var captureSucceeded = false
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            captureSucceeded = root.view.drawHierarchy(in: root.view.bounds, afterScreenUpdates: true)
        }
        guard captureSucceeded, let data = image.pngData() else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: item.filename])
        }
        let appearance = dark ? "dark" : "light"
        try data.write(to: outputDirectory.appendingPathComponent("\(item.filename)-\(appearance).png"))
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
        var names = requested.isEmpty ? Set(fixtures.keys) : Set(requested)
        guard names.isSubset(of: fixtures.keys) else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "Unknown audit component"])
        }
        let calendarCases = try names.contains("calendar") ? loadCalendarCases() : []
        if !calendarCases.isEmpty { names.remove("calendar") }
        if #available(iOS 16, *), names.contains("button") {
            try ButtonTypographyProbe.verifyDynamicType()
        }
        if #available(iOS 15, *), names.contains("switch") {
            try await SwitchDisabledAppearanceProbe.verify(in: root)
        }
        if #available(iOS 16, *), names.contains("textarea") {
            try await TextareaPlaceholderProbe.verify(in: root)
        }

        let outputDirectory = try prepareOutputDirectory()
        let hasComparisonPlan = Bundle.main.url(forResource: "parity-plan", withExtension: "json") != nil
        if hasComparisonPlan, !names.isDisjoint(with: ["popover", "progress"]) {
            try registerComparisonFonts()
        }
        let popoverCases = try names.contains("popover") ? loadPopoverCases() : []
        var count = 0
        for name in names.sorted() {
            let plannedCaptures = try loadPlannedCaptures(name, explicit: requested.contains(name))
            if !plannedCaptures.isEmpty {
                if !["chart", "table", "toast"].contains(name), !comparisonFontsRegistered { try registerComparisonFonts() }
                for item in plannedCaptures {
                    for dark in [false, true] {
                        try await capturePlannedScreenshot(item, dark: dark, root: root, window: window,
                                                           outputDirectory: outputDirectory)
                        count += 1
                    }
                }
                continue
            }
            if name == "popover", !popoverCases.isEmpty {
                for item in popoverCases {
                    for dark in [false, true] {
                        try await capturePopover(item, dark: dark, root: root, window: window,
                                                 outputDirectory: outputDirectory)
                        count += 1
                    }
                }
                continue
            } else if name == "alert" || name == "card" {
                let cases = try loadAlertCardComparisons(name, explicit: requested.contains(name))
                if !cases.isEmpty {
                    if !comparisonFontsRegistered { try registerComparisonFonts() }
                    for dark in [false, true] {
                        for item in cases {
                            try await captureAlertCardComparison(item, dark: dark, root: root, window: window,
                                                                 outputDirectory: outputDirectory)
                            count += 1
                        }
                    }
                    continue
                }
            }
            guard let fixture = fixtures[name] else { continue }
            for dark in [false, true] {
                let scheme: ColorScheme = dark ? .dark : .light
                let palette = Theme().palette(for: scheme)
                window.overrideUserInterfaceStyle = dark ? .dark : .light
                let comparisonCases: [(String, AnyView)]
                switch name {
                case "tabs": comparisonCases = [(name, AnyView(TabsInitialScreenshotFixture()))]
                case "button": comparisonCases = [(name, AnyView(ButtonInitialScreenshotFixture()))]
                case "badge": comparisonCases = [(name, AnyView(BadgeInitialScreenshotFixture()))]
                case "separator": comparisonCases = [(name, AnyView(SeparatorInitialScreenshotFixture()))]
                case "kbd": comparisonCases = [(name, AnyView(StatusInitialScreenshotFixture(example: .kbd)))]
                case "skeleton": comparisonCases = [(name, AnyView(StatusInitialScreenshotFixture(example: .skeleton)))]
                case "spinner": comparisonCases = [(name, AnyView(StatusInitialScreenshotFixture(example: .spinner)))]
                case "sidebar": comparisonCases = [(name, AnyView(SidebarInitialScreenshotFixture()))]
                case "progress" where hasComparisonPlan:
                    comparisonCases = ProgressScreenshotFixture.Example.allCases.map { example in
                        ("progress-\(example.rawValue)-initial", AnyView(ProgressScreenshotFixture(example: example)))
                    }
                default:
                    comparisonCases = [(name, AnyView(fixture().padding(16)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(palette.background)))]
                }
                let useComparisonViewport = ["tabs", "button", "badge", "separator", "kbd", "skeleton", "spinner", "sidebar"]
                    .contains(name)
                    || (name == "progress" && hasComparisonPlan)
                for (key, content) in comparisonCases {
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
                    if useComparisonViewport {
                        // Compare the shared viewport at one pixel per layout point.
                        bounds.size.height = min(bounds.height, 520)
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
                    let appearance = dark ? "dark" : "light"
                    try data.write(to: outputDirectory.appendingPathComponent("\(key)-\(appearance).png"))
                    host.willMove(toParent: nil)
                    host.view.removeFromSuperview()
                    host.removeFromParent()
                    count += 1
                }
            }
        }
        for dark in [false, true] {
            for item in calendarCases {
                try await captureCalendarComparison(item, dark: dark, root: root, window: window,
                                                    outputDirectory: outputDirectory)
                count += 1
            }
        }
        window.rootViewController = UIHostingController(rootView: Text("Rendered \(count) audit fixtures"))
        return count
    }

    private func registerComparisonFonts() throws {
        for name in ["geist_regular", "geist_medium"] {
            guard let font = Bundle.main.url(forResource: name, withExtension: "ttf"),
                  CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil) else {
                throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: name])
            }
        }
        comparisonFontsRegistered = true
    }

    private func loadPopoverCases() throws -> [PopoverAuditCase] {
        guard let manifest = Bundle.main.url(forResource: "parity-plan", withExtension: "json") else {
            return []
        }
        struct Plan: Decodable {
            struct Components: Decodable {
                struct Popover: Decodable { let platformCases: [String: [PopoverAuditCase]]? }
                let popover: Popover?
            }
            let components: Components
        }
        let plan = try JSONDecoder().decode(Plan.self, from: Data(contentsOf: manifest))
        guard let cases = plan.components.popover?.platformCases?["swiftui-ios"], !cases.isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return cases
    }

    private func loadCalendarCases() throws -> [CalendarAuditCase] {
        guard let manifest = Bundle.main.url(forResource: "parity-plan", withExtension: "json") else { return [] }
        return try CalendarAuditCase.load(from: Data(contentsOf: manifest))
    }

    private func captureCalendarComparison(
        _ item: CalendarAuditCase, dark: Bool, root: UIViewController, window: UIWindow, outputDirectory: URL
    ) async throws {
        let scheme: ColorScheme = dark ? .dark : .light
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        let host = UIHostingController(rootView: CalendarScreenshotFixture(example: item.variant)
            .environment(\.colorScheme, scheme)
            .environment(\.locale, Locale(identifier: "en_US")))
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
        try await Task.sleep(nanoseconds: 32_000_000)
        let key = "calendar-\(item.variant.rawValue)-\(item.status)"
        var bounds = root.view.bounds
        guard CGFloat(item.viewport[0]) <= bounds.width, CGFloat(item.viewport[1]) <= bounds.height else {
            throw CocoaError(.fileWriteUnknown, userInfo: [
                NSLocalizedDescriptionKey: "Viewport \(item.viewport) does not fit \(bounds.size) for \(key)"
            ])
        }
        bounds.size = CGSize(width: item.viewport[0], height: item.viewport[1])
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        format.opaque = true
        var captureSucceeded = false
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            captureSucceeded = root.view.drawHierarchy(in: root.view.bounds, afterScreenUpdates: true)
        }
        guard captureSucceeded, let data = image.pngData() else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: key])
        }
        let appearance = dark ? "dark" : "light"
        try data.write(to: outputDirectory.appendingPathComponent("\(key)-\(appearance).png"))
    }

    private func capturePopover(
        _ item: PopoverAuditCase, dark: Bool, root: UIViewController, window: UIWindow, outputDirectory: URL
    ) async throws {
        let name = "popover-\(item.variant.rawValue)-\(item.status.rawValue)-\(dark ? "dark" : "light")"
        let scheme: ColorScheme = dark ? .dark : .light
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        let host = UIHostingController(rootView: PopoverScreenshotFixture(item: item)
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
        guard surfaces.count == (item.status.isOpen ? 1 : 0),
              item.viewport.count == 2,
              item.viewport[0] == Int(root.view.bounds.width),
              item.viewport[1] > 0, item.viewport[1] <= Int(root.view.bounds.height) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "Unexpected viewport or panel for \(name)"])
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        format.opaque = true
        let size = CGSize(width: CGFloat(item.viewport[0]), height: CGFloat(item.viewport[1]))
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

private struct ToastScreenshotFixture: View {
    enum Example: String {
        case defaultInitial = "default-initial"
        case defaultVisible = "default-visible"
        case typesInitial = "types-initial"
        case typesSuccess = "types-success"
        case typesError = "types-error"

        var showsTypes: Bool { self != .defaultInitial && self != .defaultVisible }
    }

    private static let successMessage = "Event has been created."
    private static let errorMessage = "The event could not be created."

    @Environment(\.colorScheme) private var scheme
    @StateObject private var toasts: ToastState
    let example: Example
    let viewport: CGSize

    init(example: Example, viewport: CGSize) {
        self.example = example
        self.viewport = viewport
        let toasts = ToastState()
        // Seed the same notifications as the triggers so that captures contain settled states.
        switch example {
        case .defaultVisible: Self.showEvent(in: toasts)
        case .typesSuccess: Self.showType(in: toasts, message: Self.successMessage, variant: .success)
        case .typesError: Self.showType(in: toasts, message: Self.errorMessage, variant: .error)
        case .defaultInitial, .typesInitial: break
        }
        _toasts = StateObject(wrappedValue: toasts)
    }

    var body: some View {
        let theme = Theme(preset: .nova)
        return Group {
            if example.showsTypes {
                HStack(spacing: 8) {
                    typeButton("Default", message: Self.successMessage)
                    typeButton("Success", message: Self.successMessage, variant: .success)
                    typeButton("Info", message: "Arrive 10 minutes before the event.", variant: .info)
                    typeButton("Warning", message: "The event cannot start before 8:00 AM.", variant: .warning)
                    typeButton("Error", message: Self.errorMessage, variant: .error)
                }
            } else {
                Button("Show Toast") { Self.showEvent(in: toasts) }
                    .buttonStyle(Shadcn.ButtonStyle(.outline, size: .regular))
            }
        }
        .padding(.leading, 24)
        .padding(.top, 18)
        .frame(width: viewport.width, height: viewport.height, alignment: .topLeading)
        .modifier(Toaster(state: toasts))
        .shadcnTheme(theme)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette(for: scheme).background)
        .ignoresSafeArea()
    }

    private func typeButton(_ title: String, message: String, variant: ToastVariant? = nil) -> some View {
        Button(title) { Self.showType(in: toasts, message: message, variant: variant) }
            .buttonStyle(Shadcn.ButtonStyle(.outline, size: .regular))
    }

    private static func showType(in toasts: ToastState, message: String, variant: ToastVariant?) {
        toasts.show("", message: message, variant: variant, durationMilliseconds: 0)
    }

    private static func showEvent(in toasts: ToastState) {
        toasts.show("Event created", message: "Sunday, December 3 at 9:00 AM", durationMilliseconds: 0,
                    action: ToastAction("Undo") {})
    }
}

private struct CalendarScreenshotFixture: View {
    enum Example: String, Decodable { case `default`, basic, caption, range, rtl }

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
        let theme = Theme(preset: .nova)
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

private struct CalendarAuditCase: Decodable {
    private struct Manifest: Decodable {
        struct Components: Decodable {
            struct Calendar: Decodable {
                struct PlatformCases: Decodable {
                    let swiftUIiOS: [CalendarAuditCase]?

                    enum CodingKeys: String, CodingKey { case swiftUIiOS = "swiftui-ios" }
                }
                let platformCases: PlatformCases?
            }
            let calendar: Calendar?
        }
        let components: Components
    }

    let variant: CalendarScreenshotFixture.Example
    let status: String
    let viewport: [Int]

    static func load(from data: Data) throws -> [Self] {
        let manifest = try JSONDecoder().decode(Manifest.self, from: data)
        guard let calendar = manifest.components.calendar else { return [] }
        guard let cases = calendar.platformCases?.swiftUIiOS, !cases.isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var seen: Set<String> = []
        for item in cases {
            guard item.status == "initial", item.viewport.count == 2, item.viewport.allSatisfy({ $0 > 0 }),
                  seen.insert(item.variant.rawValue).inserted else {
                throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: "calendar-\(item.variant.rawValue)"])
            }
        }
        return cases
    }
}

private struct MessageScrollerTouchFixture: View {
    @State private var count = 50
    @State private var followsLatest = true
    @State private var streaming = false
    private let messages = Timer.publish(every: 0.020, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            Text(followsLatest ? "Following latest" : "Reading history")
            // The HID driver reads these fixture labels as identifiers, including four-digit counts.
            Text(verbatim: "Message count: \(count)")
            Button("Append four messages") { count += 4 }
                .padding(.vertical, 8)
            Button("Append 900 messages") { count += 900 }
            Button(streaming ? "Stop streaming messages" : "Start streaming messages") {
                streaming.toggle()
            }
            .padding(.vertical, 8)

            Text("Viewport start")
            MessageScroller(revision: count, followsLatest: $followsLatest) {
                ForEach(1...count, id: \.self) { number in
                    Text(verbatim: "Message \(number)")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 32)
                }
            }
            .frame(width: 280, height: 220)
            Text("Viewport end")
        }
        .shadcnTheme(Theme(preset: .nova))
        .onReceive(messages) { _ in
            if streaming { count += 1 }
        }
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

private struct CollapsibleScreenshotFixture: View {
    @Environment(\.colorScheme) private var scheme
    @State var expanded: Bool

    var body: some View {
        let theme = Theme(preset: .nova)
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

private struct SwitchScreenshotFixture: View {
    enum Example: String {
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
        let theme = Theme(preset: .nova)
        let disabled = example == .disabled
        return Switch(isOn: $isOn) {
            Text(disabled ? "Disabled" : "Airplane Mode")
        }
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
        let theme = Theme(preset: .nova)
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

private struct PlannedScreenshotCase: Decodable {
    private struct Plan<Components: Decodable>: Decodable {
        let components: Components
    }

    private struct Component: Decodable {
        struct PlatformCases: Decodable {
            let swiftUIiOS: [PlannedScreenshotCase]?

            enum CodingKeys: String, CodingKey {
                case swiftUIiOS = "swiftui-ios"
            }
        }

        let platformCases: PlatformCases?
    }

    let variant: String
    let status: String
    let viewport: [Int]

    var caseName: String { "\(variant)-\(status)" }

    static func load(_ name: String, from data: Data) throws -> [Self] {
        let cases: [Self]
        switch name {
        case "accordion":
            struct Components: Decodable { let accordion: Component? }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.accordion?.platformCases?.swiftUIiOS ?? []
        case "chart":
            struct Components: Decodable { let chart: Component? }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.chart?.platformCases?.swiftUIiOS ?? []
        case "collapsible":
            struct Components: Decodable { let collapsible: Component? }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.collapsible?.platformCases?.swiftUIiOS ?? []
        case "table":
            struct Components: Decodable { let table: Component? }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.table?.platformCases?.swiftUIiOS ?? []
        case "command":
            struct Components: Decodable { let command: Component? }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.command?.platformCases?.swiftUIiOS ?? []
        case "context-menu":
            struct Components: Decodable {
                let contextMenu: Component?
                enum CodingKeys: String, CodingKey { case contextMenu = "context-menu" }
            }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.contextMenu?.platformCases?.swiftUIiOS ?? []
        case "dropdown-menu":
            struct Components: Decodable {
                let dropdownMenu: Component?
                enum CodingKeys: String, CodingKey { case dropdownMenu = "dropdown-menu" }
            }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.dropdownMenu?.platformCases?.swiftUIiOS ?? []
        case "input":
            struct Components: Decodable { let input: Component? }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.input?.platformCases?.swiftUIiOS ?? []
        case "textarea":
            struct Components: Decodable { let textarea: Component? }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.textarea?.platformCases?.swiftUIiOS ?? []
        case "checkbox":
            struct Components: Decodable { let checkbox: Component? }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.checkbox?.platformCases?.swiftUIiOS ?? []
        case "radio-group":
            struct Components: Decodable {
                let radioGroup: Component?
                enum CodingKeys: String, CodingKey { case radioGroup = "radio-group" }
            }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.radioGroup?.platformCases?.swiftUIiOS ?? []
        case "switch":
            struct Components: Decodable {
                let switchComponent: Component?

                enum CodingKeys: String, CodingKey {
                    case switchComponent = "switch"
                }
            }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.switchComponent?.platformCases?.swiftUIiOS ?? []
        case "toast":
            struct Components: Decodable { let toast: Component? }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.toast?.platformCases?.swiftUIiOS ?? []
        default:
            return []
        }
        var seen: Set<String> = []
        for item in cases {
            guard item.viewport.count == 2, item.viewport.allSatisfy({ $0 > 0 }),
                  seen.insert(item.caseName).inserted else {
                throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: "\(name)-\(item.caseName)"])
            }
        }
        return cases
    }
}

private struct TableScreenshotFixture: View {
    enum Example: String { case `default`, footer }

    private struct Invoice: Identifiable {
        let id: String
        let status: String
        let method: String
        let amount: String
    }

    @Environment(\.colorScheme) private var scheme
    let example: Example

    private let invoices = [
        Invoice(id: "INV001", status: "Paid", method: "Credit Card", amount: "$250.00"),
        Invoice(id: "INV002", status: "Pending", method: "PayPal", amount: "$150.00"),
        Invoice(id: "INV003", status: "Unpaid", method: "Bank Transfer", amount: "$350.00"),
        Invoice(id: "INV004", status: "Paid", method: "Credit Card", amount: "$450.00"),
        Invoice(id: "INV005", status: "Paid", method: "PayPal", amount: "$550.00"),
        Invoice(id: "INV006", status: "Pending", method: "Bank Transfer", amount: "$200.00"),
        Invoice(id: "INV007", status: "Unpaid", method: "Credit Card", amount: "$300.00"),
    ]

    var body: some View {
        let theme = Theme(preset: .nova)
        return Shadcn.Table(
            columns: [
                .init(id: "invoice", title: "Invoice", width: 84, value: \.id),
                .init(id: "status", title: "Status", width: 134, value: \.status),
                .init(id: "method", title: "Method", width: 204, value: \.method),
                .init(id: "amount", title: "Amount", width: 186, alignment: .trailing, value: \.amount),
            ],
            rows: example == .footer ? Array(invoices.prefix(3)) : invoices,
            caption: "A list of your recent invoices.",
            footer: Invoice(id: "Total", status: "", method: "", amount: "$2,500.00")
        )
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 672)
        .shadcnTheme(theme)
        .padding([.leading, .top], 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette(for: scheme).background)
        .ignoresSafeArea()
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

private struct AlertScreenshotFixture: View {
    enum Example: String, Decodable { case basic, destructive }

    let example: Example
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = Theme(preset: .nova)
        let destructive = example == .destructive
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
    enum Example: String, Decodable { case `default`, small }

    let example: Example
    @Environment(\.colorScheme) private var scheme
    @ScaledMetric(relativeTo: .subheadline) private var scaledFieldHeight: CGFloat = 32
    @State private var email = ""
    @State private var password = ""

    var body: some View {
        let theme = Theme(preset: .nova)
        let palette = theme.palette(for: scheme)
        let small = example == .small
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
                            Input("m@example.com", text: $email)
                                .accessibilityLabel(Text("Email"))
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Shadcn.Label("Password").font(.custom("Geist-Medium", size: 14))
                                Spacer()
                                Button("Forgot your password?") {}
                                    .buttonStyle(PlainButtonStyle())
                            }
                            passwordField(theme: theme, palette: palette)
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

    private func passwordField(theme: Theme, palette: Palette) -> some View {
        // Match the adjacent Input's resting chrome for the native secure editor.
        let fieldHeight = theme.preset.map { preset in
            let height = preset.metrics.inputHeight
            return max(height, scaledFieldHeight * height / 32)
        }
        let shape = RoundedRectangle(cornerRadius: min(theme.cornerRadius, 22))
        return SecureField("", text: $password)
            .textFieldStyle(.plain)
            .font(theme.font(.body))
            .foregroundColor(palette.foreground)
            .padding(.horizontal, theme.preset?.metrics.inputPadding ?? 12)
            .padding(.vertical, fieldHeight == nil ? 6 : 0)
            .frame(minHeight: max(44, fieldHeight ?? 0))
            .contentShape(Rectangle())
            .background(shape.fill(palette.card).frame(height: fieldHeight))
            .overlay(shape.strokeBorder(palette.input).frame(height: fieldHeight).allowsHitTesting(false))
            .accessibilityLabel(Text("Password"))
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

private struct AlertCardScreenshotCase: Decodable {
    enum Status: String, Decodable { case initial }

    private struct Manifest<Components: Decodable>: Decodable {
        let components: Components
    }

    private struct Component: Decodable {
        struct PlatformCases: Decodable {
            let swiftUIiOS: [AlertCardScreenshotCase]?

            enum CodingKeys: String, CodingKey { case swiftUIiOS = "swiftui-ios" }
        }
        let platformCases: PlatformCases?
    }

    let variant: String
    let status: Status
    let viewport: [Int]

    static func load(_ name: String, from data: Data) throws -> [Self] {
        let cases: [Self]
        switch name {
        case "alert":
            struct Components: Decodable { let alert: Component? }
            let manifest = try JSONDecoder().decode(Manifest<Components>.self, from: data)
            cases = manifest.components.alert?.platformCases?.swiftUIiOS ?? []
        case "card":
            struct Components: Decodable { let card: Component? }
            let manifest = try JSONDecoder().decode(Manifest<Components>.self, from: data)
            cases = manifest.components.card?.platformCases?.swiftUIiOS ?? []
        default:
            return []
        }
        var seen: Set<String> = []
        for item in cases {
            guard item.viewport.count == 2, item.viewport.allSatisfy({ $0 > 0 }),
                  seen.insert(item.variant).inserted else {
                throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: "\(name)-\(item.variant)-\(item.status.rawValue)"])
            }
        }
        return cases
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
            guard abs(placeholder.bounds.minX - entered.bounds.minX) <= 1,
                  abs(placeholder.bounds.minY - entered.bounds.minY) <= 1,
                  abs(placeholder.bounds.width - entered.bounds.width) <= 1,
                  abs(placeholder.bounds.height - entered.bounds.height) <= 1 else {
                throw failure("Textarea placeholder \(placeholder.bounds) does not match entered text \(entered.bounds) at \(category)")
            }
            guard abs(placeholder.contrast - entered.contrast) <= 12 else {
                throw failure("Textarea placeholder contrast \(placeholder.contrast) differs from its token reference \(entered.contrast) at \(category)")
            }
        }
    }

    private struct Ink {
        let bounds: CGRect
        let contrast: Int
    }

    private static func renderInk(
        in root: UIViewController, value: String, category: DynamicTypeSize, font: Font?
    ) async throws -> Ink {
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
        guard rendered, let bitmap = screenshot.cgImage, let ink = measureInk(in: bitmap) else {
            throw failure("Could not render Textarea ink for \(value.isEmpty ? "placeholder" : "entered text")")
        }
        return ink
    }

    private static func measureInk(in bitmap: CGImage) -> Ink? {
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
        var contrast = 0
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let red = Int(pixels[offset])
                let green = Int(pixels[offset + 1])
                let blue = Int(pixels[offset + 2])
                let difference = red - max(green, blue)
                if difference >= 60 {
                    contrast = max(contrast, difference)
                    ink = ink.union(CGRect(x: CGFloat(x), y: CGFloat(y), width: 1, height: 1))
                }
            }
        }
        return ink.isNull ? nil : Ink(bounds: ink, contrast: contrast)
    }

    private static func failure(_ message: String) -> CocoaError {
        CocoaError(.validationMissingMandatoryProperty, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

private struct ContextMenuInteractionFixture: View {
    @State private var result = "No action"

    var body: some View {
        VStack {
            Text("Long press here")
                .modifier(Shadcn.ContextMenu(triggerStyle: .outline) {
                    SwiftUI.Button("Back") { result = "Back selected" }
                    SwiftUI.Button("Forward") { result = "Forward selected" }
                        .disabled(true)
                    SwiftUI.Button("Reload") { result = "Reload selected" }
                    Menu("More Tools") {
                        SwiftUI.Button("Save Page") { result = "Save Page selected" }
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
    let reopenAfterAction: Bool
    let focusSearchOnOpen: Bool
    let compact: Bool
    @State private var presented = false
    @State private var result = "No action"
    @State private var actionCount = 0
    @State private var dismissalCount = 0
    @State private var reopenDelayMilliseconds = 0
    @State private var dismissalsBeforeFinalClose = -1

    private var presentation: Binding<Bool> {
        Binding(get: { presented }, set: { value, transaction in
            if !value && presented && reopenDelayMilliseconds > 0 {
                dismissalsBeforeFinalClose = dismissalCount
            }
            $presented.transaction(transaction).wrappedValue = value
        })
    }

    var body: some View {
        let entries: [Choice<String>] = compact ? (1...30).map {
            Choice("Command \($0)", value: "Command \($0)")
        } : [.init("Calendar", value: "Calendar")]
        let dialog = CommandDialog(isPresented: presentation, sections: [
            .init(id: "suggestions", title: "Suggestions", actions: entries),
            .init(id: "settings", title: "Settings", actions: [.init("Billing", value: "Billing")]),
        ], focusSearchOnOpen: focusSearchOnOpen, onDismiss: { dismissalCount += 1 }) { selection in
            result = selection
            actionCount += 1
            if reopenAfterAction && actionCount == 1 {
                let start = ProcessInfo.processInfo.systemUptime
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(48)) {
                    reopenDelayMilliseconds = Int((ProcessInfo.processInfo.systemUptime - start) * 1_000)
                    presented = true
                }
            }
        }
        return VStack(spacing: 16) {
            SwiftUI.Button("Open command palette") { presented = true }
                .keyboardShortcut("j")
                .accessibilityValue("\(actionCount),\(dismissalsBeforeFinalClose),\(dismissalCount),\(reopenDelayMilliseconds)")
            if !reopenAfterAction {
                Text(result).accessibilityIdentifier("command-dialog-result")
            }
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: compact ? 320 : .infinity)
        .modifier(compact ? dialog.footer {
            SwiftUI.Button(result == "Help selected" ? result : "Command Dialog help") {
                result = "Help selected"
            }
        } : dialog)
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
        return SwiftUI.Button {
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
        return SwiftUI.Button("Open Menu") { presented = true }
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
            SwiftUI.Button("Finish loading") { loading = false }
            Command(sections: loading ? [] : [
                .init(id: "settings", title: "Settings", actions: [.init("Profile", value: "Profile")]),
            ], query: nil, actionAppearance: [
                "Profile": .init(shortcutLabel: "⌘P", shortcut: KeyboardShortcut("p")),
            ]) { result = $0 }
            .loading(loading ? "Loading commands" : nil)
            .footer {
                SwiftUI.Button("Command help") { result = "Help selected" }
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
        let theme = Theme(preset: .nova)
        return Text(rtl ? "انقر بزر الماوس الأيمن هنا" : "Right click here")
            .modifier(Shadcn.ContextMenu(triggerStyle: .outline) {
                SwiftUI.Button(rtl ? "رجوع" : "Back") {}
                SwiftUI.Button(rtl ? "تقدم" : "Forward") {}.disabled(true)
                SwiftUI.Button(rtl ? "إعادة تحميل" : "Reload") {}
                Menu(rtl ? "المزيد من الأدوات" : "More Tools") {
                    SwiftUI.Button(rtl ? "حفظ الصفحة..." : "Save Page...") {}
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
                    SwiftUI.Button("Profile") { result = "Profile selected" }
                    SwiftUI.Button("API") { result = "API selected" }
                        .disabled(true)
                    SwiftUI.Button("Settings") { result = "Settings selected" }
                }
                Menu("Invite users") {
                    SwiftUI.Button("Email") { result = "Email selected" }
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
        let theme = Theme(preset: .nova)
        return DropdownMenu {
            Section(header: Text(rtl ? "الحساب" : "My Account")) {
                SwiftUI.Button(rtl ? "الملف الشخصي" : "Profile") {}
                SwiftUI.Button(rtl ? "الفوترة" : "Billing") {}
                SwiftUI.Button(rtl ? "الإعدادات" : "Settings") {}
            }
            Divider()
            SwiftUI.Button(rtl ? "الفريق" : "Team") {}
            Menu(rtl ? "دعوة المستخدمين" : "Invite users") {
                SwiftUI.Button(rtl ? "البريد الإلكتروني" : "Email") {}
                SwiftUI.Button(rtl ? "رسالة" : "Message") {}
            }
            SwiftUI.Button("API") {}.disabled(true)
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

private struct TextFieldScreenshotFixture: View {
    enum Example { case input, basicInput, textarea, textareaField, textareaDisabled, textareaInvalid, textareaRTL }

    let example: Example
    @State private var value = ""
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = Theme(preset: .nova)
        let palette = theme.palette(for: scheme)
        let inputHeight = theme.preset?.metrics.inputHeight ?? 32
        let inputShape = RoundedRectangle(cornerRadius: min(theme.cornerRadius, 22))
        let secureFieldFill = scheme == .dark ? palette.novaDarkOutlineFill : Color.clear
        return VStack(alignment: .leading, spacing: 0) {
            switch example {
            case .input:
                fieldLabel("API Key")
                SecureField("sk-...", text: $value)
                    .textFieldStyle(.plain)
                    .foregroundColor(palette.foreground)
                    .padding(.horizontal, theme.preset?.metrics.inputPadding ?? 12)
                    .frame(minHeight: 44)
                    .background(
                        inputShape.fill(secureFieldFill)
                            .overlay(inputShape.strokeBorder(palette.input))
                            .frame(height: inputHeight)
                    )
                    .accessibilityLabel(Text("API Key"))
                    .font(fieldFont)
                    .padding(.top, 2)
                description("Your API key is encrypted and stored securely.", palette: palette)
                    .padding(.top, 3)
            case .basicInput:
                Input("Enter text", text: $value)
                    .accessibilityLabel(Text("Text"))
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
        .environment(\.layoutDirection, example == .textareaRTL ? .rightToLeft : .leftToRight)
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
    }

    @Environment(\.colorScheme) private var scheme
    @State private var selection: String?
    let example: Example

    init(example: Example) {
        self.example = example
        switch example {
        case .initial: _selection = State(initialValue: "comfortable")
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
        return RadioGroup(choices, selection: $selection)
            .font(.custom(disabled ? "Geist-Regular" : "Geist-Medium", size: 14))
            .shadcnTheme(theme)
            .padding(.horizontal, 24)
            .padding(.top, disabled ? 12 : 10)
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

@available(iOS 15, *)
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

@MainActor
private final class DisabledIndicatorCompositingState: ObservableObject {
    enum Phase: String, CaseIterable {
        case enabled, individuallyDisabled, ancestorDisabled, restored
    }

    @Published var phase = Phase.enabled
}

private struct DisabledIndicatorCompositingFixture: View {
    @ObservedObject var state: DisabledIndicatorCompositingState
    static let rowHeight = 44
    static let swatchWidth = 44
    static let width = swatchWidth * 3
    static let height = rowHeight * 4

    private let fill = Color(.sRGB, red: 0, green: 0, blue: 1)
    private let mark = Color(.sRGB, red: 1, green: 0, blue: 0)
    private let backdrop = Color(.sRGB, red: 0, green: 1, blue: 0)

    var body: some View {
        var palette = Palette.neutralLight
        palette.primary = fill
        palette.primaryForeground = mark
        let individual = state.phase == .individuallyDisabled
        let disabled = individual || state.phase == .ancestorDisabled
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                productRow { Checkbox(isOn: .constant(true)) { Text("Checked") }.disabled(individual) }
                productRow { TriStateCheckbox(state: .constant(.mixed)) { Text("Mixed") }.disabled(individual) }
                productRow {
                    RadioGroup([Choice("Selected", value: 1, isEnabled: !individual)], selection: .constant(1))
                }
            }
            .disabled(state.phase == .ancestorDisabled)
            HStack(spacing: 0) {
                // The swatches measure one native fade on an opaque fill, a flattened indicator,
                // and two separate native fades on overlapping sibling layers.
                referenceButton(disabled) { paint(fill) }
                referenceButton(disabled) {
                    paint(fill)
                        .overlay(mark.frame(width: 8, height: 8))
                        .compositingGroup()
                }
                ZStack {
                    referenceButton(disabled) { paint(fill) }
                    referenceButton(disabled) { mark.frame(width: 8, height: 8) }
                }
            }
        }
        .frame(width: CGFloat(Self.width), height: CGFloat(Self.height), alignment: .topLeading)
        .background(backdrop)
        .shadcnTheme(Theme(preset: .nova, light: palette))
        .environment(\.colorScheme, .light)
    }

    private func productRow<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content().frame(width: CGFloat(Self.width), height: CGFloat(Self.rowHeight), alignment: .leading)
    }

    private func referenceButton<Content: View>(_ disabled: Bool, @ViewBuilder content: () -> Content) -> some View {
        Button(action: {}, label: content)
            .buttonStyle(PlainButtonStyle())
            .disabled(disabled)
            .frame(width: CGFloat(Self.swatchWidth), height: CGFloat(Self.rowHeight))
    }

    private func paint(_ color: Color) -> some View {
        color.frame(width: 16, height: 16)
    }
}

@MainActor
private enum DisabledIndicatorCompositingProbe {
    private typealias Fixture = DisabledIndicatorCompositingFixture
    private typealias Phase = DisabledIndicatorCompositingState.Phase
    private static let scale = 3
    private static let tolerance = 8
    private static let fill = RGB(red: 0, green: 0, blue: 255)
    private static let mark = RGB(red: 255, green: 0, blue: 0)
    private static let backdrop = RGB(red: 0, green: 255, blue: 0)
    private static let cases = ["checkbox checked", "checkbox mixed", "radio selected"]

    static func run(in root: UIViewController, output: URL) async throws -> String {
        let diagnostic = output.appendingPathComponent("disabled-indicator-compositing", isDirectory: true)
        try FileManager.default.createDirectory(at: diagnostic, withIntermediateDirectories: true)
        let state = DisabledIndicatorCompositingState()
        let host = UIHostingController(rootView: Fixture(state: state))
        root.addChild(host)
        host.view.frame = CGRect(x: 32, y: 80, width: CGFloat(Fixture.width), height: CGFloat(Fixture.height))
        root.view.addSubview(host.view)
        host.didMove(toParent: root)
        defer {
            host.willMove(toParent: nil)
            host.view.removeFromSuperview()
            host.removeFromParent()
        }

        var frames: [Phase: [RGB]] = [:]
        for phase in Phase.allCases {
            state.phase = phase
            try await Task.sleep(nanoseconds: 250_000_000)
            host.view.layoutIfNeeded()
            frames[phase] = try capture(in: host.view, at: diagnostic.appendingPathComponent("\(phase.rawValue).png"))
        }
        return try diagnose(frames)
    }

    private static func diagnose(_ frames: [Phase: [RGB]]) throws -> String {
        guard let enabled = frames[.enabled], let restored = frames[.restored] else {
            throw failure("The enabled and restored indicator captures are required")
        }
        // Select interior pixels from the enabled paint so glyph geometry and antialiasing
        // do not count as evidence for either disabled compositing path.
        let masks = cases.indices.map { row in
            let indices = region(x: 0..<16, y: (row * Fixture.rowHeight)..<((row + 1) * Fixture.rowHeight))
            return (mark: indices.filter { enabled[$0].distance(to: mark) <= 4 },
                    fill: indices.filter { enabled[$0].distance(to: fill) <= 4 })
        }
        guard masks.allSatisfy({ $0.mark.count >= 3 && $0.fill.count >= 3 }),
              masks.allSatisfy({ ($0.mark + $0.fill).allSatisfy { restored[$0].distance(to: enabled[$0]) <= tolerance } }),
              [enabled, restored].allSatisfy({ frame in
                  zip(references(in: frame), [fill, mark, mark]).allSatisfy { sample in
                      sample.0.distance(to: sample.1) <= 4
                  }
              }) else {
            throw failure("Enabled and restored captures must show opaque marks and fills at the same coordinates")
        }

        var report: [String] = []
        var confirmedLayering = false
        var inconclusive = false
        for phase in [Phase.individuallyDisabled, .ancestorDisabled] {
            guard let frame = frames[phase] else { throw failure("Missing \(phase.rawValue) capture") }
            let swatches = references(in: frame)
            let (nativeFill, grouped, layered) = (swatches[0], swatches[1], swatches[2])
            report.append("\(phase.rawValue) references: fill \(nativeFill), grouped \(grouped), layered \(layered)")
            guard nativeFill.distance(to: fill) > tolerance,
                  nativeFill.distance(to: backdrop) > tolerance,
                  grouped.distance(to: mark) > tolerance,
                  grouped.distance(to: backdrop) > tolerance,
                  grouped.distance(to: layered) > tolerance * 2 else {
                inconclusive = true
                report.append("  INCONCLUSIVE: native reference dimming is absent or the two models overlap")
                continue
            }
            for (index, name) in cases.enumerated() {
                let observedMark = RGB.mean(masks[index].mark.map { frame[$0] })
                let fillSamples = masks[index].fill.map { frame[$0] }
                let matchingFill = fillSamples.filter { $0.distance(to: nativeFill) <= tolerance }.count
                let result: String
                // The enabled fill and border share a color, so the mask also includes
                // their overlap. Calibrate against the majority of the fill samples.
                if matchingFill <= fillSamples.count / 2 {
                    inconclusive = true
                    result = "INCONCLUSIVE: product fill differs from calibrated fill"
                } else if observedMark.distance(to: grouped) <= tolerance {
                    result = "GROUPED"
                } else if observedMark.distance(to: layered) <= tolerance {
                    confirmedLayering = true
                    result = "LAYERED"
                } else {
                    inconclusive = true
                    result = "INCONCLUSIVE: mark matches neither reference"
                }
                report.append("  \(name): \(result), matching fill \(matchingFill)/\(fillSamples.count), mark \(observedMark)")
            }
        }
        let result = confirmedLayering ? "FAIL per-layer dimming reproduced"
            : inconclusive ? "INCONCLUSIVE disabled indicator compositing" : "PASS grouped disabled indicator compositing"
        return ([result] + report).joined(separator: "\n")
    }

    private static func region(x: Range<Int>, y: Range<Int>) -> [Int] {
        (y.lowerBound * scale..<y.upperBound * scale).flatMap { row in
            (x.lowerBound * scale..<x.upperBound * scale).map { row * Fixture.width * scale + $0 }
        }
    }

    private static func references(in frame: [RGB]) -> [RGB] {
        (0..<3).map { column in
            let x = column * Fixture.swatchWidth + Fixture.swatchWidth / 2
            let y = 3 * Fixture.rowHeight + Fixture.rowHeight / 2
            return RGB.mean(region(x: (x - 1)..<(x + 1), y: (y - 1)..<(y + 1)).map { frame[$0] })
        }
    }

    private static func capture(in view: UIView, at path: URL) throws -> [RGB] {
        let format = UIGraphicsImageRendererFormat()
        format.scale = CGFloat(scale)
        format.opaque = true
        format.preferredRange = .standard
        var rendered = false
        let image = UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { _ in
            rendered = view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
        guard rendered, let bitmap = image.cgImage, let data = image.pngData(),
              bitmap.width == Fixture.width * scale, bitmap.height == Fixture.height * scale else {
            throw failure("Could not capture the hosted indicators and references")
        }
        try data.write(to: path, options: .atomic)
        let width = bitmap.width
        let height = bitmap.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let copied = pixels.withUnsafeMutableBytes { buffer in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue
                                              | CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(bitmap, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            return true
        }
        guard copied else { throw failure("Could not read the captured sRGB pixels") }
        return stride(from: 0, to: pixels.count, by: 4).map {
            RGB(red: Int(pixels[$0]), green: Int(pixels[$0 + 1]), blue: Int(pixels[$0 + 2]))
        }
    }

    private struct RGB: Equatable, CustomStringConvertible {
        let red: Int
        let green: Int
        let blue: Int

        var description: String { "(\(red), \(green), \(blue))" }

        func distance(to other: RGB) -> Int {
            max(abs(red - other.red), abs(green - other.green), abs(blue - other.blue))
        }

        static func mean(_ colors: [Self]) -> Self {
            Self(red: colors.map(\.red).reduce(0, +) / colors.count,
                 green: colors.map(\.green).reduce(0, +) / colors.count,
                 blue: colors.map(\.blue).reduce(0, +) / colors.count)
        }
    }

    private static func failure(_ message: String) -> CocoaError {
        CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: message])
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
                    HStack(spacing: 4) {
                        ForEach(["⌘", "⇧", "⌥", "⌃"], id: \.self) { Kbd($0) }
                    }
                    HStack(spacing: 4) {
                        Kbd("Ctrl")
                        Text("+").font(.system(size: 14, design: .monospaced))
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
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.background)
        .ignoresSafeArea()
    }
}

private struct ChartAxesScreenshotFixture: View {
    @Environment(\.colorScheme) private var scheme
    @State private var selection: Int?

    var body: some View {
        let theme = Theme(preset: .nova)
        Shadcn.Chart(labels: ["January", "February", "March", "April", "May", "June"], series: [
            .init("Desktop", values: [186, 305, 237, 73, 209, 214], color: Color(.sRGB, red: 37 / 255, green: 99 / 255, blue: 235 / 255)),
            .init("Mobile", values: [80, 200, 120, 190, 130, 140], color: Color(.sRGB, red: 96 / 255, green: 165 / 255, blue: 250 / 255)),
        ], selection: $selection, axes: Shadcn.Chart.Axes(preferredUpperBound: 320) { String($0.prefix(3)) })
            .frame(width: 662, height: 364)
            .padding(.leading, 29)
            .padding(.top, 29)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.palette(for: scheme).background)
            .shadcnTheme(theme)
            .ignoresSafeArea()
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
