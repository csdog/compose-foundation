import QuartzCore
import SwiftUI
import UIKit

@main
final class IOSShimmerMotionAudit: NSObject, UIApplicationDelegate {}

@objc(IOSAuditSceneDelegate)
final class IOSShimmerMotionScene: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?
    private var heartbeatWindow: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        self.window = window
        window.overrideUserInterfaceStyle = .light
        let rightToLeft = CommandLine.arguments.contains("--shimmer-rtl")
        window.rootViewController = UIHostingController(rootView: ShimmerMotionTabs(
            direction: rightToLeft ? .rightToLeft : .leftToRight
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
        heartbeatWindow = marker
        marker.isHidden = false
    }
}

private struct ShimmerMotionTabs: View {
    @State private var tab = 0
    let direction: LayoutDirection

    var body: some View {
        TabView(selection: $tab) {
            ShimmerMotionPage(direction: direction)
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

    private func awaitStart() async {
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
