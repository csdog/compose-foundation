import CoreText
import SwiftUI
import UIKit

@main
final class IOSAuditApp: NSObject, UIApplicationDelegate {}

@objc(IOSAuditSceneDelegate)
final class IOSAuditSceneDelegate: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?
    private var animationMarker: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        self.window = window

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

        if ProcessInfo.processInfo.arguments.contains("--combobox-interaction") {
            window.rootViewController = UIHostingController(rootView: ComboboxInteractionFixture())
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--choice-groups-interaction") {
            window.rootViewController = UIHostingController(rootView: ChoiceGroupsInteractionFixture())
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--calendar-navigation") {
            window.rootViewController = UIHostingController(rootView: ScrollView { CalendarNavigationFixture() })
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--carousel-interaction") {
            let rightToLeft = ProcessInfo.processInfo.arguments.contains("--carousel-rtl")
            window.rootViewController = UIHostingController(rootView: CarouselInteractionFixture(rightToLeft: rightToLeft))
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--numeric-otp-interaction") {
            window.rootViewController = UIHostingController(rootView: NumericInputOtpInteractionFixture())
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--theme-presets") {
            window.rootViewController = UIHostingController(rootView: ThemePresetsInteractionFixture())
            window.makeKeyAndVisible()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--menus-interaction") {
            window.rootViewController = UIHostingController(rootView: MenuGroupsInteractionFixture())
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

    private func saveSummary(_ result: String) throws {
        let outputDirectory = try prepareOutputDirectory()
        try result.write(to: outputDirectory.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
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
            "tabs": { AnyView(TabsInitialScreenshotFixture()) },
            "button": { AnyView(ButtonInitialScreenshotFixture()) },
            "badge": { AnyView(BadgeInitialScreenshotFixture()) },
            "separator": { AnyView(SeparatorInitialScreenshotFixture()) },
            "kbd": { AnyView(StatusInitialScreenshotFixture(example: .kbd)) },
            "skeleton": { AnyView(StatusInitialScreenshotFixture(example: .skeleton)) },
            "spinner": { AnyView(StatusInitialScreenshotFixture(example: .spinner)) },
            "progress": { AnyView(StatusInitialScreenshotFixture(example: .progress)) },
        ]
        typealias Capture = (filename: String, content: (() -> AnyView)?)
        let variantFixtures: [String: [Capture]] = [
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
            ],
            "input-otp": InputOtpScreenshotFixture.Example.allCases.map { example in
                ("input-otp-\(example.rawValue)", { AnyView(InputOtpScreenshotFixture(example: example)) })
            },
            "textarea": [
                ("textarea-default-initial", { AnyView(TextFieldScreenshotFixture(example: .textarea)) }),
                ("textarea-field-initial", { AnyView(TextFieldScreenshotFixture(example: .textareaField)) }),
            ],
        ]
        let popoverCases = try names.contains("popover") ? loadPopoverCases() : []
        let useVariantFixtures = !names.isDisjoint(with: variantFixtures.keys)
            && Bundle.main.url(forResource: "geist_medium", withExtension: "ttf") != nil
        if useVariantFixtures || !popoverCases.isEmpty {
            try registerParityFonts()
        }
        let viewports = useVariantFixtures ? try loadComparisonViewports() : [:]
        var count = 0
        for name in names.sorted() {
            if name == "popover", !popoverCases.isEmpty {
                for item in popoverCases {
                    for dark in [false, true] {
                        try await capturePopover(item, dark: dark, root: root, window: window,
                                                 outputDirectory: outputDirectory)
                        count += 1
                    }
                }
                continue
            }
            guard let fixture = fixtures[name] else { continue }
            let captures: [Capture]
            if useVariantFixtures, let variants = variantFixtures[name] {
                captures = variants
            } else {
                captures = [(name, comparisonFixtures[name])]
            }
            for (filename, comparisonFixture) in captures {
                for dark in [false, true] {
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
                    let appearance = dark ? "dark" : "light"
                    try data.write(to: outputDirectory.appendingPathComponent("\(filename)-\(appearance).png"))
                    host.willMove(toParent: nil)
                    host.view.removeFromSuperview()
                    host.removeFromParent()
                    count += 1
                }
            }
        }
        window.rootViewController = UIHostingController(rootView: Text("Rendered \(count) audit fixtures"))
        return count
    }

    private func registerParityFonts() throws {
        for name in ["geist_regular", "geist_medium"] {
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
    }

    let example: Example
    @State private var code: String
    @Environment(\.colorScheme) private var scheme

    init(example: Example) {
        self.example = example
        _code = State(initialValue: example == .fourDigits ? "" : "123456")
    }

    var body: some View {
        var light = Palette.neutralLight
        light.foreground = .black
        let theme = Theme(preset: .nova, light: light)
        let disabled = example == .disabled
        return InputOTP(
            code: $code,
            length: example == .fourDigits ? 4 : 6,
            groupBreaks: disabled ? [3] : []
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
    enum Example { case input, basicInput, textarea, textareaField }

    let example: Example
    @State private var value = ""
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = Theme(preset: .nova)
        let palette = theme.palette(for: scheme)
        return VStack(alignment: .leading, spacing: 0) {
            switch example {
            case .input:
                fieldLabel("API Key")
                Input("API Key", text: $value, placeholder: "sk-...", secure: true)
                    .font(fieldFont)
                    .padding(.top, 2)
                description("Your API key is encrypted and stored securely.", palette: palette)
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
            }
        }
        .font(.custom("Geist-Regular", size: 14))
        .foregroundColor(palette.foreground)
        .shadcnTheme(theme)
        .frame(width: 672, alignment: .leading)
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

private struct StatusInitialScreenshotFixture: View {
    enum Example { case kbd, skeleton, spinner, progress }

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
                        Text("+").font(.system(size: 14))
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
            case .progress:
                Shadcn.Progress(value: 0.66)
                    .frame(width: 403.2)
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
        .padding(.trailing, example == .progress ? 0 : 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.background)
        .ignoresSafeArea()
    }
}
