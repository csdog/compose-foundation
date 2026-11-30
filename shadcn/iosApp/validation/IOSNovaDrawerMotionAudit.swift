import QuartzCore
import SwiftUI
import UIKit

@main
final class IOSNovaDrawerMotionAudit: NSObject, UIApplicationDelegate {}

@objc(IOSAuditSceneDelegate)
final class IOSNovaDrawerMotionScene: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?
    private var markers: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = DrawerTouchAuditWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .light
        self.window = window

        let markers = UIWindow(windowScene: scene)
        markers.rootViewController = UIViewController()
        markers.rootViewController?.view.backgroundColor = .clear
        markers.windowLevel = .alert
        markers.isUserInteractionEnabled = false
        self.markers = markers

        let binding = UIView(frame: CGRect(x: 0, y: 64, width: 16, height: 16))
        binding.backgroundColor = .red
        let touch = UIView(frame: CGRect(x: 20, y: 64, width: 16, height: 16))
        touch.backgroundColor = .yellow
        let heartbeat = UIView(frame: CGRect(x: 40, y: 64, width: 16, height: 16))
        heartbeat.backgroundColor = .blue
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 0.2
        pulse.toValue = 1
        pulse.duration = 0.5
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        heartbeat.layer.add(pulse, forKey: "drawerMotionHeartbeat")
        for marker in [binding, touch, heartbeat] {
            markers.rootViewController?.view.addSubview(marker)
        }

        let state = DrawerMotionState(bindingMarker: binding, touchMarker: touch)
        window.audit = state
        window.rootViewController = UIHostingController(rootView: DrawerMotionFixture(state: state))
        window.makeKeyAndVisible()
        markers.isHidden = false
    }
}

private final class DrawerTouchAuditWindow: UIWindow {
    weak var audit: DrawerMotionState?

    override func sendEvent(_ event: UIEvent) {
        if event.type == .touches, let touch = event.touches(for: self)?.first {
            audit?.recordTouch(touch, in: self)
        }
        super.sendEvent(event)
    }
}

@MainActor
private final class DrawerMotionState: ObservableObject {
    private struct Event: Encodable {
        var seconds: Double
        var kind: String
        var x: Double? = nil
        var y: Double? = nil
        var touchSeconds: Double? = nil
    }

    @Published private(set) var presented = false
    private let bindingMarker: UIView
    private let touchMarker: UIView
    private var events: [Event] = []

    init(bindingMarker: UIView, touchMarker: UIView) {
        self.bindingMarker = bindingMarker
        self.touchMarker = touchMarker
    }

    func setPresented(_ value: Bool) {
        guard presented != value else { return }
        events.append(Event(seconds: CACurrentMediaTime(), kind: value ? "openBinding" : "closeBinding"))
        bindingMarker.backgroundColor = value ? .green : .blue
        presented = value
    }

    func recordTouch(_ touch: UITouch, in window: UIWindow) {
        let kind: String
        switch touch.phase {
        case .began: kind = "touchBegan"; touchMarker.backgroundColor = .cyan
        case .moved: kind = "touchMoved"
        case .ended: kind = "touchEnded"; touchMarker.backgroundColor = .yellow
        case .cancelled: kind = "touchCancelled"; touchMarker.backgroundColor = .yellow
        default: return
        }
        let point = touch.location(in: window)
        events.append(Event(seconds: CACurrentMediaTime(), kind: kind, x: Double(point.x), y: Double(point.y),
                            touchSeconds: touch.timestamp))
        if kind == "touchEnded" || kind == "touchCancelled" {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 380_000_000)
                saveTrace()
            }
        }
    }

    func dismissed() {
        events.append(Event(seconds: CACurrentMediaTime(), kind: "onDismiss"))
        saveTrace()
    }

    private func saveTrace() {
        do {
            let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                         appropriateFor: nil, create: true)
            try JSONEncoder().encode(events).write(to: documents.appendingPathComponent("drawer-touch-trace.json"),
                                                   options: .atomic)
        } catch {
            print("Could not save Drawer touch trace: \(error)")
        }
    }
}

private struct DrawerMotionFixture: View {
    @ObservedObject var state: DrawerMotionState

    var body: some View {
        Button("Open audit drawer") { state.setPresented(true) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(white: 0.82))
            .modifier(FoundationDrawer(
                isPresented: Binding(get: { state.presented }, set: state.setPresented),
                title: "Audit drawer",
                description: "No snap points",
                closeTitle: "Close audit drawer",
                onDismiss: state.dismissed
            ) {
                // Follow the panel's SwiftUI render tree during insertion and release.
                Rectangle()
                    .fill(Color(red: 1, green: 0, blue: 1))
                    .frame(width: 44, height: 18)
                    .frame(maxWidth: .infinity, minHeight: 110)
                    .accessibilityHidden(true)
            })
            .foundationTheme(FoundationTheme(preset: .nova))
    }
}
