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

        let state = DrawerMotionState(bindingMarker: binding, touchMarker: touch,
                                      reverseFirstClose: CommandLine.arguments.contains("--drawer-motion-reversal"))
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
        var marker: String? = nil
    }

    private struct Appearance: Encodable {
        let colorScheme: String
        let swiftUIReduceMotion: Bool
        let uiKitReduceMotion: Bool
    }

    @Published var presented = false {
        didSet {
            guard presented != oldValue else { return }
            let (color, marker): (UIColor, String)
            if didScheduleReopen {
                (color, marker) = presented ? (.cyan, "cyan") : (.magenta, "magenta")
            } else {
                (color, marker) = presented ? (.green, "green") : (.blue, "blue")
            }
            events.append(Event(seconds: CACurrentMediaTime(), kind: presented ? "openBinding" : "closeBinding",
                                marker: marker))
            bindingMarker.backgroundColor = color
            if !presented && reverseFirstClose {
                reverseFirstClose = false
                didScheduleReopen = true
                // Schedule from the actual close binding change, independent of idb latency.
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 75_000_000)
                    if let self, !self.presented { self.presented = true }
                }
            }
        }
    }
    private let bindingMarker: UIView
    private let touchMarker: UIView
    private var reverseFirstClose: Bool
    private var didScheduleReopen = false
    private var events: [Event] = []

    init(bindingMarker: UIView, touchMarker: UIView, reverseFirstClose: Bool) {
        self.bindingMarker = bindingMarker
        self.touchMarker = touchMarker
        self.reverseFirstClose = reverseFirstClose
    }

    func recordAppearance(colorScheme: ColorScheme, reduceMotion: Bool) {
        save(Appearance(colorScheme: colorScheme == .dark ? "dark" : "light",
                        swiftUIReduceMotion: reduceMotion, uiKitReduceMotion: UIAccessibility.isReduceMotionEnabled),
             as: "drawer-appearance.json")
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
                save(events, as: "drawer-touch-trace.json")
            }
        }
    }

    func dismissed() {
        events.append(Event(seconds: CACurrentMediaTime(), kind: "onDismiss"))
        save(events, as: "drawer-touch-trace.json")
        #if DRAWER_RELEASE_MODEL_TRACE
        save(DrawerReleaseModelTrace.shared.snapshot(), as: "drawer-release-model.json")
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 100_000_000)
            save(DrawerReleaseModelTrace.shared.snapshot(), as: "drawer-release-model.json")
        }
        #endif
    }

    private func save<Value: Encodable>(_ value: Value, as filename: String) {
        do {
            let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                         appropriateFor: nil, create: true)
            try JSONEncoder().encode(value).write(to: documents.appendingPathComponent(filename), options: .atomic)
        } catch {
            print("Could not save Drawer audit data: \(error)")
        }
    }
}

#if DRAWER_RELEASE_MODEL_TRACE
// Only the scratch copy of FoundationDrawer built by the XCTest probe calls this.
// GeometryEffect evaluation may happen off the main actor. Protect the small
// in-memory buffer without changing SwiftUI state or doing I/O during evaluation.
final class DrawerReleaseModelTrace: @unchecked Sendable {
    struct Selection: Encodable {
        let seconds: Double
        let velocityPtPerSecond: Double
        let heightPt: Double
        let releasedOffsetPt: Double
        let durationSeconds: Double
    }

    struct Animation: Encodable {
        let seconds: Double
        let durationSeconds: Double
    }

    struct Sample: Encodable {
        let seconds: Double
        let progress: Double
        let heightPt: Double
        let releasedOffsetPt: Double
    }

    struct Snapshot: Encodable {
        var selections: [Selection] = []
        var animations: [Animation] = []
        var samples: [Sample] = []
    }

    static let shared = DrawerReleaseModelTrace()
    private let lock = NSLock()
    private var trace = Snapshot()

    func select(velocity: CGFloat, height: CGFloat, offset: CGFloat, duration: Double) {
        lock.withLock {
            trace.selections.append(Selection(seconds: CACurrentMediaTime(), velocityPtPerSecond: Double(velocity),
                                               heightPt: Double(height), releasedOffsetPt: Double(offset),
                                               durationSeconds: duration))
        }
    }

    func configure(duration: Double) {
        lock.withLock {
            guard !trace.selections.isEmpty else { return }
            trace.animations.append(Animation(seconds: CACurrentMediaTime(), durationSeconds: duration))
        }
    }

    func evaluate(progress: CGFloat, height: CGFloat, offset: CGFloat) {
        lock.withLock {
            guard !trace.selections.isEmpty, trace.samples.count < 512 else { return }
            trace.samples.append(Sample(seconds: CACurrentMediaTime(), progress: Double(progress),
                                        heightPt: Double(height), releasedOffsetPt: Double(offset)))
        }
    }

    func snapshot() -> Snapshot {
        lock.withLock { trace }
    }
}
#endif

private struct DrawerMotionFixture: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var state: DrawerMotionState

    var body: some View {
        Button("Open audit drawer") { state.presented = true }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(white: 0.82))
            .modifier(FoundationDrawer(
                isPresented: $state.presented,
                title: "Audit drawer",
                description: "No snap points",
                closeTitle: "Close audit drawer",
                onDismiss: { state.dismissed() }
            ) {
                // Follow the panel's SwiftUI render tree during insertion and release.
                Rectangle()
                    .fill(Color(red: 1, green: 0, blue: 1))
                    .frame(width: 44, height: 18)
                    .frame(maxWidth: .infinity, minHeight: 110)
                    .accessibilityHidden(true)
            })
            .foundationTheme(FoundationTheme(preset: .nova))
            .onAppear { state.recordAppearance(colorScheme: colorScheme, reduceMotion: reduceMotion) }
            .onChange(of: colorScheme) { state.recordAppearance(colorScheme: $0, reduceMotion: reduceMotion) }
            .onChange(of: reduceMotion) { state.recordAppearance(colorScheme: colorScheme, reduceMotion: $0) }
    }
}
