import SwiftUI
import UIKit

@main
final class IOSSpinnerMotionAudit: NSObject, UIApplicationDelegate {}

@objc(IOSAuditSceneDelegate)
final class IOSSpinnerMotionScene: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        self.window = window
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView: SpinnerMotionFixture(state: SpinnerMotionState()))
        window.makeKeyAndVisible()
    }
}

@MainActor
private final class SpinnerMotionState: ObservableObject {
    private struct Snapshot: Encodable {
        let appearances: [UUID]
        let disappearances: Int
        let uiKitReduceMotion: Bool
        let swiftUIReduceMotion: Bool
    }

    @Published var showsSpinner = true
    private var appearances: [UUID] = []
    private var disappearances = 0
    private var swiftUIReduceMotion = false
    private var polling = false
    private let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    func appeared(id: UUID, reduceMotion: Bool) {
        appearances.append(id)
        swiftUIReduceMotion = reduceMotion
        writeSnapshot()
    }

    func disappeared() {
        disappearances += 1
        writeSnapshot()
    }

    func watchCommands() {
        guard !polling else { return }
        polling = true
        let file = documents.appendingPathComponent("spinner-command")
        Task { @MainActor in
            for _ in 0..<2_400 {
                if let command = try? String(contentsOf: file, encoding: .utf8) {
                    switch command {
                    case "hide" where showsSpinner: showsSpinner = false
                    case "show" where !showsSpinner: showsSpinner = true
                    default: break
                    }
                }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
    }

    private func writeSnapshot() {
        do {
            let snapshot = Snapshot(appearances: appearances, disappearances: disappearances,
                                    uiKitReduceMotion: UIAccessibility.isReduceMotionEnabled,
                                    swiftUIReduceMotion: swiftUIReduceMotion)
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: documents.appendingPathComponent("spinner-state.json"), options: .atomic)
        } catch {
            print("Could not report the Spinner lifecycle: \(error)")
        }
    }
}

private struct SpinnerMotionFixture: View {
    @ObservedObject var state: SpinnerMotionState

    var body: some View {
        var palette = FoundationTheme(preset: .nova).light
        // Distinguish the actual rendered ring from the system tab bar in screenshots.
        palette.foreground = Color(red: 0.8, green: 0, blue: 0.8)
        return TabView(selection: $state.showsSpinner) {
            SpinnerMotionTab(state: state)
                .tabItem { Text("Spinner") }
                .tag(true)
            Color.white
                .tabItem { Text("Blank") }
                .tag(false)
        }
        .foundationTheme(FoundationTheme(preset: .nova, light: palette))
        .onAppear(perform: state.watchCommands)
    }
}

private struct SpinnerMotionTab: View {
    @ObservedObject var state: SpinnerMotionState
    @State private var identity = UUID()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        FoundationSpinner()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white)
            .onAppear { state.appeared(id: identity, reduceMotion: reduceMotion) }
            .onDisappear(perform: state.disappeared)
    }
}
