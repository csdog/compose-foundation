import QuartzCore
import SwiftUI
import UIKit

@main
final class IOSNovaModalMotionAudit: NSObject, UIApplicationDelegate {}

@objc(IOSAuditSceneDelegate)
final class IOSNovaModalMotionScene: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?
    private var markers: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .light
        self.window = window

        // Reuse the Sheet diagnostic's screen coordinates, RGB trigger and heartbeat.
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

        let state = NovaModalMotionState { signal.backgroundColor = $0 ? .green : .blue }
        window.rootViewController = UIHostingController(rootView: NovaModalMotionFixture(
            state: state, alert: CommandLine.arguments.contains("--alert")))
        window.makeKeyAndVisible()
        markers.isHidden = false
    }
}

@MainActor
private final class NovaModalMotionState: ObservableObject {
    private struct ReversalEvent: Encodable {
        var name: String
        var seconds: Double
    }

    private struct Trace: Encodable {
        var opened: Double?
        var closed: Double?
        var didDismiss: Double?
        var reduceMotion: Bool
        var uiKitReduceMotion = false
    }

    @Published var presented = false
    private let markTrigger: (Bool) -> Void
    private var trace = Trace(reduceMotion: false)
    private var reversalEvents: [ReversalEvent] = []
    private var awaitingCommands = false

    init(markTrigger: @escaping (Bool) -> Void) {
        self.markTrigger = markTrigger
    }

    func open() {
        guard trace.opened == nil else { return }
        trace.opened = CACurrentMediaTime()
        markTrigger(true)
        presented = true
    }

    func dismissed() {
        if trace.closed != nil { trace.didDismiss = CACurrentMediaTime() }
        if !reversalEvents.isEmpty { recordReversal("dismissed") }
    }

    private func recordReversal(_ name: String) {
        reversalEvents.append(ReversalEvent(name: name, seconds: CACurrentMediaTime()))
    }

    private func reverseClosing(into destination: URL) async throws {
        recordReversal("opened")
        markTrigger(true)
        presented = true
        try await Task.sleep(nanoseconds: 600_000_000)
        recordReversal("interruptedClose")
        markTrigger(false)
        presented = false
        try await Task.sleep(nanoseconds: 50_000_000)
        recordReversal("reopened")
        markTrigger(true)
        presented = true
        try await Task.sleep(nanoseconds: 600_000_000)
        recordReversal("finalClose")
        markTrigger(false)
        presented = false
        try await Task.sleep(nanoseconds: 650_000_000)
        try JSONEncoder().encode(reversalEvents).write(to: destination, options: .atomic)
    }

    func awaitCommands(reduceMotion: Bool) async {
        guard !awaitingCommands else { return }
        awaitingCommands = true
        trace.reduceMotion = reduceMotion
        trace.uiKitReduceMotion = UIAccessibility.isReduceMotionEnabled
        do {
            let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                         appropriateFor: nil, create: true)
            let opens = documents.appendingPathComponent("open-modal").path
            let closes = documents.appendingPathComponent("close-modal").path
            let warm = documents.appendingPathComponent("warm-modal").path
            let warmed = documents.appendingPathComponent("modal-warmed")
            let reverse = documents.appendingPathComponent("reverse-modal").path
            // Screenshot collection can take longer on hosted simulators. The workflow owns the timeout.
            while !Task.isCancelled {
                if FileManager.default.fileExists(atPath: reverse) {
                    try await reverseClosing(into: documents.appendingPathComponent("modal-reversal.json"))
                    return
                }
                if FileManager.default.fileExists(atPath: warm) {
                    try FileManager.default.removeItem(atPath: warm)
                    presented = true
                    try await Task.sleep(nanoseconds: 500_000_000)
                    presented = false
                    try await Task.sleep(nanoseconds: 500_000_000)
                    try Data().write(to: warmed, options: .atomic)
                }
                if FileManager.default.fileExists(atPath: opens) { open() }
                if presented, FileManager.default.fileExists(atPath: closes) {
                    trace.closed = CACurrentMediaTime()
                    markTrigger(false)
                    presented = false
                    try await Task.sleep(nanoseconds: 650_000_000)
                    try JSONEncoder().encode(trace).write(to: documents.appendingPathComponent("modal-trace.json"),
                                                           options: .atomic)
                    return
                }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
        } catch {
            print("Nova modal motion trace: \(error)")
        }
    }
}

private struct NovaModalMotionFixture: View {
    @ObservedObject var state: NovaModalMotionState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let alert: Bool

    var body: some View {
        Group {
            if alert {
                trigger.modifier(FoundationAlertDialog(
                    isPresented: $state.presented, title: "Confirm change", message: "The change can be undone.",
                    size: .regular, onConfirm: {}, media: { swatch }
                ).onDismiss { state.dismissed() })
            } else {
                trigger.modifier(FoundationDialog(
                    isPresented: $state.presented, title: "Edit profile", description: "Make changes to your profile.",
                    presentation: .centered, onDismiss: { state.dismissed() }
                ) { swatch })
            }
        }
        .foundationTheme(FoundationTheme(preset: .nova))
        .onAppear { Task { await state.awaitCommands(reduceMotion: reduceMotion) } }
    }

    private var trigger: some View {
        Button("Open modal") { state.open() }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(20)
            .background(Color(white: 0.78))
    }

    private var swatch: some View {
        Rectangle()
            .fill(Color(red: 1, green: 0, blue: 1))
            .frame(width: 36, height: 24)
            .accessibilityHidden(true)
    }
}
