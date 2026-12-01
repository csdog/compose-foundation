import SwiftUI
import UIKit

@main
final class IOSVoiceOverCaptionControl: NSObject, UIApplicationDelegate {}

@objc(IOSAuditSceneDelegate)
final class VoiceOverCaptionScene: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: VoiceOverCaptionControl())
        window.makeKeyAndVisible()
        self.window = window
    }
}

private struct VoiceOverCaptionControl: View {
    @State private var activations: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Button("Amber button") { activate("amber") }
            Button("Cobalt button") { activate("cobalt") }
            Spacer()
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.white)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                save(UIAccessibility.isVoiceOverRunning ? "enabled" : "disabled", to: "voiceover-status.txt")
            }
        }
    }

    private func activate(_ label: String) {
        activations.append(label)
        save(activations.joined(separator: "\n"), to: "voiceover-activations.txt")
    }

    private func save(_ value: String, to name: String) {
        do {
            let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                        appropriateFor: nil, create: true)
            try value.write(to: documents.appendingPathComponent(name), atomically: true, encoding: .utf8)
        } catch {
            print("VoiceOver control could not record \(name): \(error)")
        }
    }
}
