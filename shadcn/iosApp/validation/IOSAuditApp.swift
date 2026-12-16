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
        guard ["accordion", "alert-dialog", "chart", "collapsible", "dialog", "drawer", "input", "sheet", "switch", "table", "toast", "tooltip"].contains(name),
              let manifest = Bundle.main.url(forResource: "parity-plan", withExtension: "json") else { return [] }
        if !explicit && !["alert-dialog", "toast", "tooltip"].contains(name) {
            // These comparison viewports require the tablet selected by the capture plan.
            if ["chart", "dialog", "drawer", "input", "sheet", "table"].contains(name) || ["geist_regular", "geist_medium"].contains(where: {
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
            case "input":
                guard item.caseName == "rtl-initial" else { throw invalidCase }
                return ("input-\(item.caseName)", item.viewport, {
                    AnyView(ArabicSecureInputScreenshotFixture())
                })
            case "sheet":
                let fixture: () -> AnyView
                switch item.caseName {
                case "default-initial", "default-open", "rtl-initial", "rtl-open":
                    fixture = {
                        AnyView(SheetScreenshotFixture(isOpen: item.status == "open", rightToLeft: item.variant == "rtl"))
                    }
                case "side-initial":
                    fixture = { AnyView(SheetSidesScreenshotFixture(open: nil)) }
                case "side-open":
                    fixture = { AnyView(SheetSidesScreenshotFixture(open: .top)) }
                case "side-bottom-open":
                    fixture = { AnyView(SheetSidesScreenshotFixture(open: .bottom)) }
                case "side-left-open":
                    fixture = { AnyView(SheetSidesScreenshotFixture(open: .left)) }
                default:
                    throw invalidCase
                }
                return ("sheet-\(item.caseName)", item.viewport, fixture)
            case "dialog":
                guard item.variant == "default", item.status == "initial" || item.status == "open" else {
                    throw invalidCase
                }
                return ("dialog-\(item.caseName)", item.viewport, {
                    AnyView(DialogScreenshotFixture(isOpen: item.status == "open"))
                })
            case "drawer":
                guard item.variant == "default", item.status == "initial" || item.status == "open" else {
                    throw invalidCase
                }
                return ("drawer-\(item.caseName)", item.viewport, {
                    AnyView(DrawerScreenshotFixture(isOpen: item.status == "open"))
                })
            case "alert-dialog":
                switch (item.variant, item.status) {
                case ("rtl", "initial"):
                    return ("alert-dialog-\(item.caseName)", item.viewport, {
                        AnyView(AlertDialogRTLScreenshotFixture(initialPanel: nil))
                    })
                case ("rtl", "open"), ("rtl-small", "open"):
                    let size: AlertDialog.Size = item.variant == "rtl" ? .regular : .small
                    return ("alert-dialog-\(item.caseName)", item.viewport, {
                        AnyView(AlertDialogRTLScreenshotFixture(initialPanel: size))
                    })
                default:
                    break
                }
                guard let example = AlertDialogScreenshotFixture.Example(rawValue: item.variant),
                      item.status == "initial" || item.status == "open" else { throw invalidCase }
                return ("alert-dialog-\(item.caseName)", item.viewport, {
                    AnyView(AlertDialogScreenshotFixture(example: example, isOpen: item.status == "open"))
                })
            case "tooltip":
                guard item.variant == "default", item.status == "initial" || item.status == "open" else { throw invalidCase }
                return ("tooltip-\(item.caseName)", item.viewport, {
                    AnyView(TooltipScreenshotFixture(isOpen: item.status == "open"))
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
                if !["alert-dialog", "chart", "drawer", "table", "toast", "tooltip"].contains(name), !comparisonFontsRegistered { try registerComparisonFonts() }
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
                let useComparisonViewport = ["tabs", "button", "badge", "separator", "sidebar"].contains(name)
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
        case "input":
            struct Components: Decodable { let input: Component? }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.input?.platformCases?.swiftUIiOS ?? []
        case "sheet":
            struct Components: Decodable { let sheet: Component? }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.sheet?.platformCases?.swiftUIiOS ?? []
        case "dialog":
            struct Components: Decodable { let dialog: Component? }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.dialog?.platformCases?.swiftUIiOS ?? []
        case "drawer":
            struct Components: Decodable { let drawer: Component? }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.drawer?.platformCases?.swiftUIiOS ?? []
        case "alert-dialog":
            struct Components: Decodable {
                let alertDialog: Component?
                enum CodingKeys: String, CodingKey { case alertDialog = "alert-dialog" }
            }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.alertDialog?.platformCases?.swiftUIiOS ?? []
        case "tooltip":
            struct Components: Decodable { let tooltip: Component? }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.tooltip?.platformCases?.swiftUIiOS ?? []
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
        let theme = Theme(preset: .nova)
        let palette = theme.palette(for: scheme)

        return SheetTrigger(isPresented: $isOpen) { Text(rightToLeft ? "فتح" : "Open") }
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
        let theme = Theme(preset: .nova)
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

private struct ArabicSecureInputScreenshotFixture: View {
    @Environment(\.colorScheme) private var scheme
    @State private var value = ""

    var body: some View {
        let theme = Theme(preset: .nova)
        let palette = theme.palette(for: scheme)
        let label = "مفتاح API"
        let shape = RoundedRectangle(cornerRadius: min(theme.cornerRadius, 22))

        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.custom("Geist-Medium", size: 14)).frame(height: 19)
            secureEditor
                .textFieldStyle(.plain)
                .padding(.horizontal, theme.preset?.metrics.inputPadding ?? 12)
                .frame(minHeight: 44)
                .background(
                    shape.fill(palette.card)
                        .overlay(shape.strokeBorder(palette.input))
                        .frame(height: theme.preset?.metrics.inputHeight ?? 32)
                )
                .accessibilityLabel(Text(label))
                .font(.custom("Geist-Regular", size: 16))
                .padding(.top, 2)
            Text("مفتاح API الخاص بك مشفر ومخزن بأمان.")
                .foregroundColor(palette.mutedForeground)
                .frame(height: 20)
                .padding(.top, 3)
        }
        .font(.custom("Geist-Regular", size: 14))
        .foregroundColor(palette.foreground)
        .frame(width: 672, alignment: .leading)
        .padding(.leading, 24)
        .padding(.top, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.background)
        .environment(\.layoutDirection, .rightToLeft)
        .environment(\.locale, Locale(identifier: "ar"))
        .shadcnTheme(theme)
        .ignoresSafeArea()
    }

    @ViewBuilder
    private var secureEditor: some View {
        let field = SecureField("sk-...", text: $value)
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            field.multilineTextAlignment(strategy: .layoutBased)
        } else {
            field
        }
        #else
        field
        #endif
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
        let theme = Theme(preset: .nova)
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
        let theme = Theme(preset: .rhea)
        let palette = theme.palette(for: scheme)
        return DrawerTrigger("Open Drawer", isPresented: $isOpen, variant: .secondary)
            .padding(.top, 18)
            .padding(.horizontal, 24)
            .frame(width: 720, height: 520, alignment: .topLeading)
            .background(palette.background)
            .modifier(Drawer(
                isPresented: $isOpen, title: "Pick a delivery time",
                description: "We'll prepare your order as soon as possible.", closeTitle: "Cancel"
            ) {
                DrawerClose {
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
        let theme = Theme(preset: .nova)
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
