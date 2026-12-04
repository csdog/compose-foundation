import QuartzCore
import SwiftUI
import UIKit

@main
final class IOSShimmerMotionAudit: NSObject, UIApplicationDelegate {}

@objc(IOSAuditSceneDelegate)
final class IOSShimmerMotionScene: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?
    private var heartbeatWindow: UIWindow?
    private var frameClock: ShimmerFrameClock?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        self.window = window
        window.overrideUserInterfaceStyle = .light
        let rightToLeft = CommandLine.arguments.contains("--shimmer-rtl")
        window.rootViewController = UIHostingController(rootView: ShimmerMotionTabs(
            direction: rightToLeft ? .rightToLeft : .leftToRight,
            onActivation: { [weak self] in self?.frameClock?.start() }
        ))
        window.makeKeyAndVisible()

        // Reuse the recording heartbeat outside the region measured by the report.
        let marker = UIWindow(windowScene: scene)
        marker.rootViewController = UIViewController()
        marker.rootViewController?.view.backgroundColor = .clear
        marker.windowLevel = .alert
        marker.isUserInteractionEnabled = false
        let heartbeat = UIView(frame: CGRect(x: 20, y: 64, width: 16, height: 16))
        heartbeat.backgroundColor = .blue
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 0.2
        pulse.toValue = 1
        pulse.duration = 0.5
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        heartbeat.layer.add(pulse, forKey: "recordingHeartbeat")
        marker.rootViewController?.view.addSubview(heartbeat)
        if CommandLine.arguments.contains("--shimmer-frame-clock"), let view = marker.rootViewController?.view {
            frameClock = ShimmerFrameClock(in: view)
        }
        heartbeatWindow = marker
        marker.isHidden = false
    }
}

@MainActor
private final class ShimmerFrameClock: NSObject {
    private struct Sample: Encodable {
        let timestampMS: Double
        let targetMS: Double
        let callbackMS: Double
        let markerX: Double?
    }

    private let marker = CALayer()
    private let fromX = 24.0
    private let toX = 344.0
    private let duration = 4.0
    private var epoch: CFTimeInterval?
    private var samples: [Sample] = []

    init(in view: UIView) {
        super.init()
        marker.bounds = CGRect(x: 0, y: 0, width: 12, height: 8)
        marker.position = CGPoint(x: fromX, y: 110)
        marker.backgroundColor = UIColor.magenta.cgColor
        view.layer.addSublayer(marker)
        samples.reserveCapacity(600)
    }

    func start() {
        guard epoch == nil else { return }
        let animation = CABasicAnimation(keyPath: "position.x")
        animation.fromValue = fromX
        animation.toValue = toX
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        let start = CACurrentMediaTime()
        epoch = start
        animation.beginTime = marker.convertTime(start, from: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        marker.position.x = toX
        marker.add(animation, forKey: "motionAuditClock")
        CATransaction.commit()

        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let epoch else { link.invalidate(); return }
        let elapsed = CACurrentMediaTime() - epoch
        samples.append(Sample(
            timestampMS: (link.timestamp - epoch) * 1000,
            targetMS: (link.targetTimestamp - epoch) * 1000,
            callbackMS: elapsed * 1000,
            markerX: marker.presentation().map { Double($0.position.x) }
        ))
        guard elapsed >= 3.4 || samples.count >= 600 else { return }
        link.invalidate()
        // Write once, after the measured first sweep. Sampling makes no per-frame view changes.
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let data = try? JSONEncoder().encode(samples) else { return }
        try? data.write(to: documents.appendingPathComponent("shimmer-frame-clock.json"), options: .atomic)
    }
}

private struct ShimmerMotionTabs: View {
    @State private var tab = 0
    let direction: LayoutDirection
    let onActivation: @MainActor () -> Void

    var body: some View {
        TabView(selection: $tab) {
            ShimmerMotionPage(direction: direction, onActivation: onActivation)
                .tabItem { Text("Review") }
                .tag(0)
            Text("Other page")
                .tabItem { Text("Other") }
                .tag(1)
        }
    }
}

private struct ShimmerMotionPage: View {
    @State private var active = false
    let direction: LayoutDirection
    let onActivation: @MainActor () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Text(active ? "Shimmer active" : "Shimmer ready")
                .padding(.bottom, 24)
            ShimmerMotionStrip(active: active)
                .environment(\.layoutDirection, direction)
            Color(red: 0, green: 1, blue: 1)
                .frame(height: 4)
                .overlay(
                    Color(red: active ? 0 : 1, green: active ? 1 : 0, blue: 0).frame(width: 12),
                    alignment: .leading
                )
            Color.gray.frame(height: 20)
        }
        .frame(width: 180)
        .onAppear {
            Task { @MainActor in await awaitStart() }
        }
    }

    @MainActor private func awaitStart() async {
        guard !active,
              let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return
        }
        let command = documents.appendingPathComponent("start-shimmer")
        // Allow the host to qualify the first foreground AX tree and start recording.
        let deadline = CACurrentMediaTime() + 90
        while CACurrentMediaTime() < deadline {
            if FileManager.default.fileExists(atPath: command.path) {
                do { try FileManager.default.removeItem(at: command) }
                catch { return }
                onActivation()
                active = true
                return
            }
            do { try await Task.sleep(nanoseconds: 50_000_000) }
            catch { return }
        }
    }
}

private struct ShimmerMotionStrip: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var direction
    let active: Bool

    var body: some View {
        Color.gray.frame(height: 48)
            .modifier(Shimmer(active: active))
            .onAppear(perform: recordSettings)
    }

    private func recordSettings() {
        let settings: [String: Any] = [
            "layout": direction == .rightToLeft ? "rtl" : "ltr",
            "swiftUIReduceMotion": reduceMotion,
            "uiKitReduceMotion": UIAccessibility.isReduceMotionEnabled,
        ]
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let data = try? JSONSerialization.data(withJSONObject: settings) else { return }
        try? data.write(to: documents.appendingPathComponent("shimmer-settings.json"), options: .atomic)
    }
}
