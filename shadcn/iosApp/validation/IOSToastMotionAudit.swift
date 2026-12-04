import QuartzCore
import SwiftUI
import UIKit

@main
final class IOSToastMotionAudit: NSObject, UIApplicationDelegate {}

@objc(IOSAuditSceneDelegate)
final class IOSToastMotionAuditScene: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?
    private var markers: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .light
        self.window = window

        let markers = UIWindow(windowScene: scene)
        let markerController = UIViewController()
        markers.rootViewController = markerController
        markers.isUserInteractionEnabled = false
        markers.windowLevel = .statusBar
        let signal = UIView(frame: CGRect(x: 0, y: 64, width: 16, height: 16))
        signal.backgroundColor = .red
        let heartbeat = UIView(frame: CGRect(x: 20, y: 64, width: 16, height: 16))
        heartbeat.backgroundColor = .white
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 0.1
        pulse.toValue = 1
        pulse.duration = 0.25
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        heartbeat.layer.add(pulse, forKey: "heartbeat")
        markerController.view.addSubview(signal)
        markerController.view.addSubview(heartbeat)
        self.markers = markers

        let arguments = CommandLine.arguments
        let top = arguments.contains("--queue-top") || arguments.contains("--stack-top-single")
            || arguments.contains("--stack-top-middle")
        let stackMiddle = arguments.contains("--stack-middle") || arguments.contains("--stack-fade-middle")
            || arguments.contains("--stack-top-middle") || arguments.contains("--stack-reduced-middle")
        let tagSingle = arguments.contains("--stack-fade-single") || arguments.contains("--stack-top-single")
        let queued = stackMiddle || tagSingle || arguments.contains("--queue") || arguments.contains("--queue-top")
            || arguments.contains("--queue-center")
        let alignment: Alignment = if arguments.contains("--queue-center") { .center }
            else if top { .topTrailing }
            else { .bottomTrailing }
        let captureID = arguments.first { $0.hasPrefix("--capture-id=") }
            .map { String($0.dropFirst("--capture-id=".count)) } ?? "single"
        window.rootViewController = UIHostingController(rootView: ToastMotionFixture(
            queued: queued, stackMiddle: stackMiddle, tagSingle: tagSingle, alignment: alignment,
            expectsReducedMotion: arguments.contains("--reduced") || arguments.contains("--stack-reduced-middle"),
            captureID: captureID, signal: signal
        ))
        window.makeKeyAndVisible()
        markers.isHidden = false
    }
}

private struct ToastMotionFixture: View {
    @State private var isPresented = false
    @State private var hasStarted = false
    @StateObject private var queue = ToastState()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let queued: Bool
    let stackMiddle: Bool
    let tagSingle: Bool
    let alignment: Alignment
    let expectsReducedMotion: Bool
    let captureID: String
    let signal: UIView

    private var theme: Theme {
        var palette = Palette.neutralLight
        palette.card = Color(red: 1, green: 0, blue: 1)
        #if !TOAST_STACK_MOTION_AUDIT
        if stackMiddle || tagSingle { palette.destructive = Color(red: 0, green: 1, blue: 1) }
        #endif
        return Theme(preset: .nova, light: palette)
    }

    private var viewport: some View {
        Rectangle().fill(Color(white: 0.35))
            .frame(width: 350, height: 250)
    }

    var body: some View {
        Group {
            if queued {
                viewport.modifier(Toaster(state: queue, alignment: alignment))
            } else {
                viewport.modifier(Toast(
                    isPresented: $isPresented, title: "Recorded toast", autoDismiss: false
                ))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.12))
        .ignoresSafeArea()
        .shadcnTheme(theme)
        #if TOAST_STACK_MOTION_AUDIT
        .environment(\.toastStackMotionMarker, stackMiddle || tagSingle)
        #endif
        .onAppear { Task { await record() } }
    }

    @MainActor
    private func record() async {
        guard !hasStarted else { return }
        hasStarted = true
        do {
            let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                         appropriateFor: nil, create: true)
            let prefix = "toast-\(captureID)"
            let start = documents.appendingPathComponent("\(prefix)-start").path
            let result = documents.appendingPathComponent("\(prefix)-result")
            try Data("ready\n".utf8).write(to: documents.appendingPathComponent("\(prefix)-ready"), options: .atomic)
            while !FileManager.default.fileExists(atPath: start) {
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            try Data("started\n".utf8).write(to: documents.appendingPathComponent("\(prefix)-started"), options: .atomic)
            let systemReduceMotion = UIAccessibility.isReduceMotionEnabled
            let settings = ["swiftUI": reduceMotion, "uiKit": systemReduceMotion]
            try JSONEncoder().encode(settings)
                .write(to: documents.appendingPathComponent("\(prefix)-motion-setting"), options: .atomic)
            guard reduceMotion == expectsReducedMotion, systemReduceMotion == expectsReducedMotion else {
                try Data("Unexpected Reduce Motion: SwiftUI=\(reduceMotion), UIKit=\(systemReduceMotion)".utf8)
                    .write(to: result, options: .atomic)
                return
            }
            let opened = CACurrentMediaTime()
            signal.backgroundColor = .green
            let dismissTarget: UUID?
            if stackMiddle {
                queue.show("First", durationMilliseconds: 0)
                dismissTarget = queue.show("Middle", message: "Recorded target", variant: .error, durationMilliseconds: 0)
                queue.show("Last", durationMilliseconds: 0)
            } else if tagSingle {
                dismissTarget = queue.show("Toast", message: "Recorded target", variant: .error, durationMilliseconds: 0)
            } else if queued {
                queue.show("Recorded toast", durationMilliseconds: 0)
                dismissTarget = nil
            } else {
                isPresented = true
                dismissTarget = nil
            }
            try await Task.sleep(nanoseconds: 1_000_000_000)

            let elapsedMilliseconds = (CACurrentMediaTime() - opened) * 1000
            signal.backgroundColor = .blue
            if let dismissTarget {
                queue.dismiss(dismissTarget)
            } else if queued {
                queue.dismissAll()
            } else {
                isPresented = false
            }
            try Data("\(elapsedMilliseconds)\n".utf8)
                .write(to: documents.appendingPathComponent("\(prefix)-native-ms"), options: .atomic)
            try await Task.sleep(nanoseconds: 1_000_000_000)
            guard UIAccessibility.isReduceMotionEnabled == expectsReducedMotion else {
                try Data("System Reduce Motion changed during the recording\n".utf8).write(to: result, options: .atomic)
                return
            }
            try Data("complete\n".utf8).write(to: result, options: .atomic)
        } catch {
            FileHandle.standardError.write(Data("Toast motion audit: \(error)\n".utf8))
        }
    }
}
