import QuartzCore
import SwiftUI
import UIKit

@main
@MainActor
struct IOSPopoverKeyReleaseAudit {
    static func main() {
        UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv,
                          NSStringFromClass(KeyReleaseApplication.self),
                          NSStringFromClass(KeyReleaseAppDelegate.self))
    }
}

@objc(PopoverKeyReleaseAppDelegate)
private final class KeyReleaseAppDelegate: NSObject, UIApplicationDelegate {}

@objc(PopoverKeyReleaseApplication)
private final class KeyReleaseApplication: UIApplication {
    weak var audit: KeyReleaseState?
    private var pressEventNumber = 0

    override func sendEvent(_ event: UIEvent) {
        guard let presses = event as? UIPressesEvent else {
            super.sendEvent(event)
            return
        }
        pressEventNumber += 1
        let closes = presses.allPresses.reduce(into: false) { closes, press in
            guard let code = press.key?.keyCode.rawValue else { return }
            let phase: String
            switch press.phase {
            case .began: phase = "down"
            case .ended: phase = "up"
            case .changed: phase = "changed"
            case .stationary: phase = "stationary"
            case .cancelled: phase = "cancelled"
            @unknown default: phase = "unknown"
            }
            audit?.record("native", phase, code: code, pressEvent: pressEventNumber)
            if code == 6 && phase == "down" { closes = true } // USB C
        }
        super.sendEvent(event)
        if closes { audit?.startTrial() }
    }
}

@objc(IOSAuditSceneDelegate)
private final class KeyReleaseScene: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene, #available(iOS 17, *) else { return }
        let window = UIWindow(windowScene: scene)
        let audit = KeyReleaseState(window: window, reversesClose: CommandLine.arguments.contains("--key-release-reversal"))
        (UIApplication.shared as? KeyReleaseApplication)?.audit = audit
        window.rootViewController = UIHostingController(rootView: KeyReleaseRoot(audit: audit))
        self.window = window
        window.makeKeyAndVisible()
    }
}

@MainActor
private final class KeyReleaseState: ObservableObject {
    private struct Event: Encodable {
        let source: String
        let phase: String
        let code: Int?
        let pressEvent: Int?
        let time: CFTimeInterval
        let presented: Bool
        let keyWindow: String?
        let panelFocused: Bool
    }

    @Published var presented = false
    private weak var window: UIWindow?
    private let reversesClose: Bool
    private var events: [Event] = []
    private var isReady = false
    private var panelFocused = false
    private var started = false
    private var didReopen = false
    private var receivedReopenControl = false

    init(window: UIWindow, reversesClose: Bool) {
        self.window = window
        self.reversesClose = reversesClose
    }

    private var keyWindow: UIWindow? { window?.windowScene?.windows.first(where: \.isKeyWindow) }

    func record(_ source: String, _ phase: String, code: Int? = nil, pressEvent: Int? = nil) {
        events.append(Event(source: source, phase: phase, code: code, pressEvent: pressEvent, time: CACurrentMediaTime(),
                            presented: presented, keyWindow: keyWindow.map { String(describing: ObjectIdentifier($0)) },
                            panelFocused: panelFocused))
        if didReopen, presented, source == "panel", phase == "up", code == 4 {
            receivedReopenControl = true
        }
    }

    func panelFocusChanged(_ focused: Bool) {
        panelFocused = focused
        record("fixture", focused ? "focused" : "unfocused")
        guard focused, !isReady else { return }
        Task { @MainActor in
            // Let the overlay become key and finish its initial opening animation before sending the control key.
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard panelFocused, !isReady, let keyWindow, keyWindow !== window else { return }
            isReady = true
            record("fixture", "ready")
            writeTrace("popover-key-ready.json")
        }
    }

    func startTrial() {
        guard isReady, presented, !started else { return }
        started = true
        presented = false
        record("fixture", "close")
        Task { @MainActor in
            if reversesClose {
                try? await Task.sleep(nanoseconds: 60_000_000)
                didReopen = true
                presented = true
                record("fixture", "reopen")
                let deadline = CACurrentMediaTime() + 2
                while !receivedReopenControl, CACurrentMediaTime() < deadline {
                    try? await Task.sleep(nanoseconds: 25_000_000)
                }
                presented = false
                record("fixture", "final-close")
            }
            try? await Task.sleep(nanoseconds: 350_000_000)
            writeTrace("popover-key-trace.json")
        }
    }

    private func writeTrace(_ file: String) {
        do {
            let folder = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: true)
            try JSONEncoder().encode(events).write(to: folder.appendingPathComponent(file), options: .atomic)
        } catch {
            print("Popover key-release trace: \(error)")
        }
    }
}

@available(iOS 17, *)
private struct KeyReleaseRoot: View {
    @ObservedObject var audit: KeyReleaseState

    var body: some View {
        Button("Open popover") { audit.presented = true }
            .modifier(FoundationPopover(isPresented: $audit.presented, onDismiss: {
                audit.record("fixture", "dismissed")
            }) { KeyReleasePanel(audit: audit) })
            .foundationTheme(FoundationTheme(preset: .nova))
            .task {
                await Task.yield()
                audit.presented = true
            }
    }
}

@available(iOS 17, *)
private struct KeyReleasePanel: View {
    let audit: KeyReleaseState
    @FocusState private var focused: Bool
    private let usages = ["a": 4, "b": 5, "d": 7]

    var body: some View {
        Button("Popover key witness") { }
            .focusable(interactions: .activate)
            .focused($focused)
            .defaultFocus($focused, true)
            .onChange(of: focused) { _, value in audit.panelFocusChanged(value) }
            .onKeyPress(keys: ["a", "b", "d"], phases: [.down, .repeat, .up]) { press in
                guard let code = usages[press.characters.lowercased()] else { return .ignored }
                let phase = press.phase == .down ? "down" : press.phase == .up ? "up" : "repeat"
                audit.record("panel", phase, code: code)
                return .handled
            }
            .task {
                await Task.yield()
                focused = true
            }
    }
}
