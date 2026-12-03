import QuartzCore
import SwiftUI
import UIKit

@main
final class IOSStandardSheetOpeningAudit: NSObject, UIApplicationDelegate {}

@objc(IOSAuditSceneDelegate)
final class IOSStandardSheetOpeningScene: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?
    private var marker: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        self.window = window
        window.overrideUserInterfaceStyle = .light

        let marker = UIWindow(windowScene: scene)
        marker.rootViewController = UIViewController()
        marker.rootViewController?.view.backgroundColor = .clear
        marker.windowLevel = .alert
        marker.isUserInteractionEnabled = false
        let signal = UIView(frame: CGRect(x: 0, y: 64, width: 16, height: 16))
        signal.backgroundColor = .red
        let heartbeat = UIView(frame: CGRect(x: 20, y: 64, width: 16, height: 16))
        heartbeat.backgroundColor = .blue
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 0.2
        pulse.toValue = 1
        pulse.duration = 0.5
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        heartbeat.layer.add(pulse, forKey: "recordingHeartbeat")
        marker.rootViewController?.view.addSubview(signal)
        marker.rootViewController?.view.addSubview(heartbeat)
        self.marker = marker

        let edge: Edge = CommandLine.arguments.contains("--sheet-motion-bottom") ? .bottom : .top
        window.rootViewController = UIHostingController(rootView: StandardSheetOpeningFixture(
            edge: edge, markOpen: { signal.backgroundColor = .green }
        ))
        window.makeKeyAndVisible()
        marker.isHidden = false
    }
}

private struct StandardSheetOpeningFixture: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var presented = false
    let edge: Edge
    let markOpen: () -> Void

    var body: some View {
        var palette = Palette.neutralLight
        // Give the diagnostic only an isolated, high-contrast panel boundary for video sampling.
        palette.card = Color(red: 1, green: 0.85, blue: 0.24)
        return Button("Open Sheet", action: open)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(white: 0.82))
            .modifier(Sheet(isPresented: $presented, title: "Profile", side: edge) {
                Text("Update your profile").frame(height: 30)
            })
            .shadcnTheme(Theme(preset: .vega, light: palette))
            .onAppear {
                Task { @MainActor in await waitForOpen() }
            }
    }

    private func waitForOpen() async {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return
        }
        if reduceMotion || UIAccessibility.isReduceMotionEnabled {
            try? Data().write(to: documents.appendingPathComponent("reduce-motion-enabled"), options: .atomic)
            return
        }
        let command = documents.appendingPathComponent("open-sheet").path
        for _ in 0..<1_200 {
            if FileManager.default.fileExists(atPath: command) {
                open()
                return
            }
            do { try await Task.sleep(nanoseconds: 50_000_000) }
            catch { return }
        }
    }

    private func open() {
        guard !presented, !reduceMotion, !UIAccessibility.isReduceMotionEnabled else { return }
        markOpen()
        presented = true
    }
}
