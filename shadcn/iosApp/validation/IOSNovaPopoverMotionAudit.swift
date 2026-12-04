import QuartzCore
import SwiftUI
import UIKit

@main
final class IOSNovaPopoverMotionAudit: NSObject, UIApplicationDelegate {}

@objc(IOSAuditSceneDelegate)
final class IOSNovaPopoverMotionScene: NSObject, UIWindowSceneDelegate {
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
        // The Popover's production window is one level above the main window.
        markers.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue + 1)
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

        let state = NovaPopoverMotionState(window: window,
                                            reversesFirstClose: CommandLine.arguments.contains("--popover-reversal")) {
            signal.backgroundColor = $0 ? .green : .blue
        }
        window.rootViewController = UIHostingController(rootView: NovaPopoverMotionFixture(state: state))
        window.makeKeyAndVisible()
        markers.isHidden = false
    }
}

@MainActor
private final class NovaPopoverMotionState: ObservableObject {
    private enum WarmupError: Error { case missingOverlay, failedDismissal }

    private struct Trace: Encodable {
        var warmupCompleted: Double?
        var opened: Double?
        var closed: Double?
        var didDismiss: Double?
        var interruptedClose: Double?
        var reopened: Double?
        var firstOverlay: String?
        var reopenedOverlay: String?
        var dismissals = 0
        var returnedKey = false
        var reduceMotion: Bool
    }

    @Published var presented = false
    private weak var origin: UIWindow?
    private let reversesFirstClose: Bool
    private let markTrigger: (Bool) -> Void
    private var trace = Trace(reduceMotion: false)
    private var awaitingCommands = false

    init(window: UIWindow, reversesFirstClose: Bool, markTrigger: @escaping (Bool) -> Void) {
        self.origin = window
        self.reversesFirstClose = reversesFirstClose
        self.markTrigger = markTrigger
    }

    func open() {
        guard trace.opened == nil else { return }
        trace.opened = CACurrentMediaTime()
        markTrigger(true)
        presented = true
    }

    func dismissed() {
        trace.didDismiss = CACurrentMediaTime()
        trace.dismissals += 1
        trace.returnedKey = origin?.isKeyWindow == true
    }

    private var keyOverlay: String? {
        guard let origin, let key = origin.windowScene?.windows.first(where: \.isKeyWindow),
              key !== origin else { return nil }
        return String(describing: ObjectIdentifier(key))
    }

    private func warmUp(reduceMotion: Bool) async throws {
        presented = true
        for _ in 0..<40 where keyOverlay == nil {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        guard keyOverlay != nil else { throw WarmupError.missingOverlay }
        try await Task.sleep(nanoseconds: 300_000_000)
        presented = false
        for _ in 0..<40 where !trace.returnedKey {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        guard trace.dismissals == 1, trace.returnedKey, keyOverlay == nil else { throw WarmupError.failedDismissal }
        trace = Trace(warmupCompleted: CACurrentMediaTime(), reduceMotion: reduceMotion)
    }

    func awaitCommands(reduceMotion: Bool) async {
        guard !awaitingCommands else { return }
        awaitingCommands = true
        trace.reduceMotion = reduceMotion
        do {
            let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                         appropriateFor: nil, create: true)
            if CommandLine.arguments.contains("--popover-warmed") {
                try await warmUp(reduceMotion: reduceMotion)
                try Data("ready\n".utf8).write(to: documents.appendingPathComponent("popover-warm-ready"), options: .atomic)
            }
            let opens = documents.appendingPathComponent("open-popover").path
            let closes = documents.appendingPathComponent("close-popover").path
            let ready = documents.appendingPathComponent("popover-open-ready")
            var wroteOpenWitness = false
            while !Task.isCancelled {
                if FileManager.default.fileExists(atPath: opens) { open() }
                if !wroteOpenWitness, presented, let overlay = keyOverlay {
                    // Let the recorder observe the transition without taking a simulator screenshot.
                    try Data(overlay.utf8).write(to: ready, options: .atomic)
                    wroteOpenWitness = true
                }
                if presented, FileManager.default.fileExists(atPath: closes) {
                    trace.firstOverlay = keyOverlay
                    if reversesFirstClose {
                        trace.interruptedClose = CACurrentMediaTime()
                        markTrigger(false)
                        presented = false
                        try await Task.sleep(nanoseconds: 50_000_000)
                        trace.reopened = CACurrentMediaTime()
                        markTrigger(true)
                        presented = true
                        try await Task.sleep(nanoseconds: 350_000_000)
                        trace.reopenedOverlay = keyOverlay
                    }
                    trace.closed = CACurrentMediaTime()
                    markTrigger(false)
                    presented = false
                    try await Task.sleep(nanoseconds: 650_000_000)
                    try JSONEncoder().encode(trace).write(to: documents.appendingPathComponent("popover-trace.json"),
                                                           options: .atomic)
                    return
                }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
        } catch {
            print("Nova Popover motion trace: \(error)")
        }
    }
}

private struct NovaPopoverMotionFixture: View {
    @ObservedObject var state: NovaPopoverMotionState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button("Open popover") { state.open() }
            .padding(.vertical, 8)
            .modifier(Popover(isPresented: $state.presented, onDismiss: { state.dismissed() }) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Dimensions").font(.headline)
                    Text("Set the size of the layer.").font(.subheadline)
                    Rectangle()
                        .fill(Color(red: 1, green: 0, blue: 1))
                        .frame(width: 48, height: 24)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                }
                .frame(width: 260, alignment: .leading)
            })
            .offset(y: -64)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(white: 0.78))
            .shadcnTheme(Theme(preset: .nova))
            .onAppear { Task { await state.awaitCommands(reduceMotion: reduceMotion) } }
    }
}
