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
        guard ["accordion", "chart", "aspect-ratio", "avatar", "breadcrumb", "collapsible", "empty",
               "hover-card", "input-group", "item", "pagination", "scroll-area", "switch", "table", "toast", "tooltip"].contains(name),
              let manifest = Bundle.main.url(forResource: "parity-plan", withExtension: "json") else { return [] }
        if !explicit && !["toast", "tooltip"].contains(name) {
            // These cases require the simulator selected by the capture plan.
            if ["chart", "aspect-ratio", "avatar", "empty", "input-group", "item", "pagination", "scroll-area", "table"].contains(name) || ["geist_regular", "geist_medium"].contains(where: {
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
            case "aspect-ratio":
                guard item.status == "initial", let example = AspectRatioScreenshotFixture.Example(rawValue: item.variant)
                else { throw invalidCase }
                return ("aspect-ratio-\(item.caseName)", item.viewport, {
                    AnyView(AspectRatioScreenshotFixture(example: example))
                })
            case "avatar":
                guard item.status == "initial", let example = AvatarScreenshotFixture.Example(rawValue: item.variant)
                else { throw invalidCase }
                return ("avatar-\(item.caseName)", item.viewport, {
                    AnyView(AvatarScreenshotFixture(example: example))
                })
            case "breadcrumb":
                guard item.status == "initial", let example = BreadcrumbScreenshotFixture.Example(rawValue: item.variant)
                else { throw invalidCase }
                return ("breadcrumb-\(item.caseName)", item.viewport, {
                    AnyView(BreadcrumbScreenshotFixture(example: example))
                })
            case "item":
                guard item.status == "initial", let example = ItemScreenshotFixture.Example(rawValue: item.variant)
                else { throw invalidCase }
                return ("item-\(item.caseName)", item.viewport, {
                    AnyView(ItemScreenshotFixture(example: example))
                })
            case "pagination":
                guard item.status == "initial", let example = PaginationScreenshotFixture.Example(rawValue: item.variant)
                else { throw invalidCase }
                return ("pagination-\(item.caseName)", item.viewport, {
                    AnyView(PaginationScreenshotFixture(example: example))
                })
            case "scroll-area":
                guard item.status == "initial", let example = ScrollAreaScreenshotFixture.Example(rawValue: item.variant)
                else { throw invalidCase }
                return ("scroll-area-\(item.caseName)", item.viewport, {
                    AnyView(ScrollAreaScreenshotFixture(example: example))
                })
            case "input-group":
                guard item.status == "initial",
                      let example = InputGroupScreenshotFixture.Example(rawValue: item.variant) else { throw invalidCase }
                return ("input-group-\(item.caseName)", item.viewport, {
                    AnyView(InputGroupScreenshotFixture(example: example))
                })
            case "hover-card":
                guard item.variant == "default", item.status == "initial" || item.status == "open" else {
                    throw invalidCase
                }
                return ("hover-card-\(item.caseName)", item.viewport, {
                    AnyView(HoverCardScreenshotFixture(isOpen: item.status == "open"))
                })
            case "empty":
                guard item.status == "initial", ["default", "outline"].contains(item.variant) else { throw invalidCase }
                return ("empty-\(item.caseName)", item.viewport, {
                    AnyView(EmptyScreenshotFixture(outlined: item.variant == "outline"))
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
        let capturesHoverCard = item.filename.hasPrefix("hover-card-")
        try await Task.sleep(nanoseconds: capturesHoverCard ? 200_000_000 : 32_000_000)
        let surfaces = capturesHoverCard ? popoverWindows(relativeTo: window) : []
        let expectsPopover = capturesHoverCard && item.filename.hasSuffix("-open")
        guard surfaces.count == (expectsPopover ? 1 : 0) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [
                NSLocalizedDescriptionKey: "Unexpected overlay window count for \(item.filename): \(surfaces.count)"
            ])
        }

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
            captureSucceeded = drawPopoverWindows(surfaces, in: bounds) && captureSucceeded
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
                if !["chart", "table", "toast", "tooltip"].contains(name), !comparisonFontsRegistered { try registerComparisonFonts() }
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

        let surfaces = popoverWindows(relativeTo: window)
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
            rendered = drawPopoverWindows(surfaces, in: CGRect(origin: .zero, size: size)) && rendered
        }
        guard rendered, let data = image.pngData() else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: name])
        }
        try data.write(to: outputDirectory.appendingPathComponent(name + ".png"))
    }

    private func popoverWindows(relativeTo window: UIWindow) -> [UIWindow] {
        window.windowScene?.windows.filter {
            $0 !== window && !$0.isHidden && $0.windowLevel.rawValue == window.windowLevel.rawValue + 1
        } ?? []
    }

    private func drawPopoverWindows(_ surfaces: [UIWindow], in viewport: CGRect) -> Bool {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        format.opaque = false
        var drawn = true
        for surface in surfaces {
            let overlay = UIGraphicsImageRenderer(bounds: viewport, format: format).image { _ in
                drawn = surface.drawHierarchy(in: surface.bounds, afterScreenUpdates: true) && drawn
            }
            overlay.draw(at: viewport.origin)
        }
        return drawn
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

private struct AvatarScreenshotFixture: View {
    enum Example: String, CaseIterable {
        case `default`, size, badgeIcon = "badge-icon", groupCount = "group-count"
    }

    @Environment(\.colorScheme) private var scheme
    let example: Example

    var body: some View {
        let theme = Theme(preset: .nova)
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

private struct InputGroupScreenshotFixture: View {
    enum Example: String, CaseIterable { case `default`, blockStart = "block-start", blockEnd = "block-end" }

    @Environment(\.colorScheme) private var scheme
    @State private var input = ""
    @State private var message = ""
    let example: Example

    var body: some View {
        let theme = Theme(preset: .nova)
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
        let theme = Theme(preset: .nova)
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

private struct BreadcrumbScreenshotFixture: View {
    enum Example: String, CaseIterable { case `default`, ellipsis, separator }

    @Environment(\.colorScheme) private var scheme
    let example: Example

    var body: some View {
        let theme = Theme(preset: .nova)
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

private struct PaginationScreenshotFixture: View {
    enum Example: String, CaseIterable { case `default`, simple, rtl }

    @Environment(\.colorScheme) private var scheme
    @State private var page = 2
    let example: Example

    var body: some View {
        let theme = Theme(preset: .nova)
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
        let theme = Theme(preset: .nova)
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
        .font(.custom("Geist-Regular", size: 14))
        .shadcnTheme(theme)
        .frame(width: 672)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.background)
        .ignoresSafeArea()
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
        case "aspect-ratio":
            struct Components: Decodable {
                let aspectRatio: Component?
                enum CodingKeys: String, CodingKey { case aspectRatio = "aspect-ratio" }
            }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.aspectRatio?.platformCases?.swiftUIiOS ?? []
        case "avatar":
            struct Components: Decodable {
                let avatar: Component?
            }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.avatar?.platformCases?.swiftUIiOS ?? []
        case "breadcrumb":
            struct Components: Decodable {
                let breadcrumb: Component?
            }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.breadcrumb?.platformCases?.swiftUIiOS ?? []
        case "item":
            struct Components: Decodable {
                let item: Component?
            }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.item?.platformCases?.swiftUIiOS ?? []
        case "pagination":
            struct Components: Decodable {
                let pagination: Component?
            }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.pagination?.platformCases?.swiftUIiOS ?? []
        case "scroll-area":
            struct Components: Decodable {
                let scrollArea: Component?
                enum CodingKeys: String, CodingKey { case scrollArea = "scroll-area" }
            }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.scrollArea?.platformCases?.swiftUIiOS ?? []
        case "input-group":
            struct Components: Decodable {
                let inputGroup: Component?
                enum CodingKeys: String, CodingKey { case inputGroup = "input-group" }
            }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.inputGroup?.platformCases?.swiftUIiOS ?? []
        case "hover-card":
            struct Components: Decodable {
                let hoverCard: Component?
                enum CodingKeys: String, CodingKey { case hoverCard = "hover-card" }
            }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.hoverCard?.platformCases?.swiftUIiOS ?? []
        case "empty":
            struct Components: Decodable { let empty: Component? }
            let plan = try JSONDecoder().decode(Plan<Components>.self, from: data)
            cases = plan.components.empty?.platformCases?.swiftUIiOS ?? []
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

    @ViewBuilder
    var body: some View {
        let theme = Theme(preset: .nova)
        if example == .default || example == .footer {
            StandardTableScreenshotFixture(example: example == .footer ? .footer : .default)
        } else {
            Group {
                if example == .actions {
                    products
                } else {
                    invoiceTable
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .shadcnTheme(theme)
            .frame(width: 672)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.palette(for: scheme).background)
            .ignoresSafeArea()
        }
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

private struct StandardTableScreenshotFixture: View {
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
