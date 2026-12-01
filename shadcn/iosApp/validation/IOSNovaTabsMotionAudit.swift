import QuartzCore
import SwiftUI
import UIKit

@main
final class IOSNovaTabsMotionAudit: NSObject, UIApplicationDelegate {}

@objc(IOSAuditSceneDelegate)
final class IOSNovaTabsMotionScene: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?
    private var markerWindow: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = TabsAuditWindow(windowScene: scene)
        self.window = window
        let overlay = UIWindow(windowScene: scene)
        overlay.rootViewController = UIViewController()
        overlay.rootViewController?.view.backgroundColor = .clear
        overlay.windowLevel = .alert
        overlay.isUserInteractionEnabled = false
        markerWindow = overlay

        let marker = UIView(frame: CGRect(x: 0, y: 64, width: 16, height: 16))
        marker.backgroundColor = .red
        let heartbeat = UIView(frame: CGRect(x: 20, y: 64, width: 16, height: 16))
        heartbeat.backgroundColor = .blue
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 0.2
        pulse.toValue = 1
        pulse.duration = 0.5
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        heartbeat.layer.add(pulse, forKey: "recordingHeartbeat")
        overlay.rootViewController?.view.addSubview(marker)
        overlay.rootViewController?.view.addSubview(heartbeat)

        let state = TabsMotionState { marker.backgroundColor = $0 ? .green : .blue }
        window.audit = state
        let variant: TabsListVariant = ProcessInfo.processInfo.arguments.contains("--line-tabs") ? .line : .default
        window.rootViewController = UIHostingController(rootView: TabsMotionFixture(state: state, variant: variant))
        window.makeKeyAndVisible()
        overlay.isHidden = false
    }
}

private final class TabsAuditWindow: UIWindow {
    weak var audit: TabsMotionState?

    override func sendEvent(_ event: UIEvent) {
        if event.type == .touches, let touch = event.touches(for: self)?.first, touch.phase == .ended {
            audit?.touchEnded()
        }
        super.sendEvent(event)
    }
}

@MainActor
private final class TabsMotionState: ObservableObject {
    enum Tab: String {
        case overview = "Overview"
        case analytics = "Analytics"
    }

    private struct Event: Encodable {
        let kind: String
        let tab: String
        let seconds: Double
    }

    private struct Trace: Encodable {
        let reduceMotion: Bool
        let swiftUIReduceMotion: Bool?
        let events: [Event]
    }

    @Published var selection: Tab = .overview {
        didSet {
            guard oldValue != selection else { return }
            record("selection", selection)
            markSelection(selection == .analytics)
        }
    }
    private let markSelection: (Bool) -> Void
    private var events: [Event] = []
    var swiftUIReduceMotion: Bool?

    init(markSelection: @escaping (Bool) -> Void) {
        self.markSelection = markSelection
    }

    func touchEnded() {
        record("touchEnded", selection)
    }

    func panelAppeared(_ tab: Tab) {
        record("panelAppeared", tab)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            do {
                let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                             appropriateFor: nil, create: true)
                let trace = Trace(reduceMotion: UIAccessibility.isReduceMotionEnabled,
                                  swiftUIReduceMotion: swiftUIReduceMotion, events: events)
                try JSONEncoder().encode(trace).write(to: documents.appendingPathComponent("tabs-trace.json"),
                                                       options: .atomic)
            } catch {
                print("Tabs motion trace: \(error)")
            }
        }
    }

    private func record(_ kind: String, _ tab: Tab) {
        events.append(Event(kind: kind, tab: tab.rawValue, seconds: CACurrentMediaTime()))
    }
}

private struct TabsMotionFixture: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var state: TabsMotionState
    let variant: TabsListVariant
    private let theme = FoundationTheme(preset: .nova)

    var body: some View {
        FoundationTabs([
            FoundationChoice("Overview", value: TabsMotionState.Tab.overview),
            FoundationChoice("Analytics", value: TabsMotionState.Tab.analytics),
        ], selection: $state.selection, variant: variant, activationMode: .manual) { tab in
            VStack(alignment: .leading, spacing: 8) {
                Text("\(tab.rawValue) panel")
                Rectangle()
                    .fill(tab == .overview ? Color(red: 0, green: 1, blue: 1) : Color(red: 1, green: 1, blue: 0))
                    .frame(width: 48, height: 24)
                    .accessibilityHidden(true)
            }
            .onAppear { state.panelAppeared(tab) }
            .id(tab)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.palette(for: colorScheme).background)
        .foundationTheme(theme)
        .onAppear { state.swiftUIReduceMotion = reduceMotion }
        .onChange(of: reduceMotion) { state.swiftUIReduceMotion = $0 }
    }
}
