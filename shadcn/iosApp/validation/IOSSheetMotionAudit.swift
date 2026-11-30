import SwiftUI
import UIKit

@main
final class IOSSheetMotionAudit: NSObject, UIApplicationDelegate {}

@objc(IOSAuditSceneDelegate)
final class IOSSheetMotionScene: NSObject, UIWindowSceneDelegate {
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

        let state = SheetMotionState { signal.backgroundColor = .green }
        window.rootViewController = UIHostingController(rootView: SheetMotionFixture(state: state))
        window.makeKeyAndVisible()
        marker.isHidden = false
    }
}

@MainActor
private final class SheetMotionState: ObservableObject {
    @Published var presented = false
    private var watching = false
    private let markTrigger: () -> Void

    init(markTrigger: @escaping () -> Void) {
        self.markTrigger = markTrigger
    }

    func open() {
        guard !presented else { return }
        markTrigger()
        presented = true
    }

    func waitForRecorder() {
        guard !watching else { return }
        watching = true
        let files = FileManager.default
        guard let documents = files.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let trigger = documents.appendingPathComponent("open-sheet").path
        Task { @MainActor in
            for _ in 0..<1_200 {
                if files.fileExists(atPath: trigger) {
                    open()
                    return
                }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
    }
}

private struct SheetMotionFixture: View {
    @ObservedObject var state: SheetMotionState

    var body: some View {
        Button("Edit profile", action: state.open)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(FoundationSheet(isPresented: $state.presented, title: "Profile") {
                Text("Update your profile details.")
            })
            .onAppear(perform: state.waitForRecorder)
    }
}
