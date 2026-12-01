import QuartzCore
import SwiftUI
import UIKit

@main
final class IOSNovaAlertDialogReversalAudit: NSObject, UIApplicationDelegate {}

@objc(IOSAuditSceneDelegate)
final class AlertDialogReversalScene: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?
    private var markers: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .light
        self.window = window

        let markers = UIWindow(windowScene: scene)
        markers.rootViewController = UIViewController()
        markers.rootViewController?.view.backgroundColor = .clear
        markers.windowLevel = .alert
        markers.isUserInteractionEnabled = false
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
        markers.rootViewController?.view.addSubview(signal)
        markers.rootViewController?.view.addSubview(heartbeat)
        self.markers = markers

        let audit = AlertDialogReversalState { signal.backgroundColor = $0 }
        window.rootViewController = UIHostingController(rootView: AlertDialogReversalFixture(audit: audit))
        window.makeKeyAndVisible()
        markers.isHidden = false
    }
}

@MainActor
private final class AlertDialogReversalState: ObservableObject {
    private struct Event: Encodable {
        let name: String
        let time: CFTimeInterval
        let presented: Bool
    }

    @Published var presented = false
    private let mark: (UIColor) -> Void
    private var events: [Event] = []
    private var started = false
    private var recording = false

    init(mark: @escaping (UIColor) -> Void) { self.mark = mark }

    func record(_ event: String) {
        guard recording else { return }
        events.append(Event(name: event, time: CACurrentMediaTime(), presented: presented))
    }

    func run(reduceMotion: Bool) async {
        guard !started else { return }
        started = true
        do {
            let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                        appropriateFor: nil, create: true)
            presented = true
            try await Task.sleep(nanoseconds: 500_000_000)
            presented = false
            try await Task.sleep(nanoseconds: 500_000_000)
            try Data().write(to: documents.appendingPathComponent("warmed"), options: .atomic)

            try await waitFor("open", in: documents)
            recording = true
            setPresentation(true, marker: .green, event: "open")
            try await waitFor("reverse", in: documents)
            setPresentation(false, marker: .blue, event: "first-close")
            try await Task.sleep(nanoseconds: 65_000_000)
            setPresentation(true, marker: .cyan, event: "reopen")
            try await waitFor("close", in: documents)
            setPresentation(false, marker: .yellow, event: "final-close")
            try await Task.sleep(nanoseconds: 650_000_000)
            let trace = Trace(events: events, reduceMotion: reduceMotion || UIAccessibility.isReduceMotionEnabled)
            try JSONEncoder().encode(trace).write(to: documents.appendingPathComponent("trace.json"), options: .atomic)
        } catch {
            print("Alert Dialog reversal audit: \(error)")
        }
    }

    private struct Trace: Encodable {
        let events: [Event]
        let reduceMotion: Bool
    }

    private func setPresentation(_ presented: Bool, marker: UIColor, event: String) {
        self.presented = presented
        record(event)
        mark(marker)
    }

    private func waitFor(_ command: String, in directory: URL) async throws {
        let path = directory.appendingPathComponent(command).path
        while !FileManager.default.fileExists(atPath: path) {
            try await Task.sleep(nanoseconds: 35_000_000)
        }
    }
}

private struct AlertDialogReversalFixture: View {
    @ObservedObject var audit: AlertDialogReversalState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button("Open alert") { audit.presented = true }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(20)
            .background(Color(white: 0.78))
            .modifier(FoundationAlertDialog(
                isPresented: $audit.presented, title: "Confirm change", message: "The change can be undone.",
                size: .regular, onConfirm: { audit.record("confirm") }, media: {
                    Rectangle()
                        .fill(Color(red: 1, green: 0, blue: 1))
                        .frame(width: 36, height: 24)
                        .accessibilityHidden(true)
                        .onAppear { audit.record("media-appeared") }
                        .onDisappear { audit.record("media-disappeared") }
                }
            ).onDismiss { audit.record("dismissed") })
            .foundationTheme(FoundationTheme(preset: .nova))
            .onAppear { Task { await audit.run(reduceMotion: reduceMotion) } }
    }
}
