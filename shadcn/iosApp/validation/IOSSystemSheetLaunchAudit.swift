import SwiftUI
import UIKit

private enum LaunchRole: String {
    case uikit, swiftui, attachment, contents, trigger, stock, slot

    static var current: Self {
        guard let argument = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--sheet-launch-") }),
              let role = Self(rawValue: String(argument.dropFirst("--sheet-launch-".count))) else {
            preconditionFailure("Missing system Sheet launch role")
        }
        return role
    }

    func checkpoint(_ stage: String) {
        do {
            let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                       appropriateFor: nil, create: true)
            let file = documents.appendingPathComponent("sheet-launch-\(rawValue).log")
            let entry = Data("\(ProcessInfo.processInfo.systemUptime) pid=\(ProcessInfo.processInfo.processIdentifier) \(stage)\n".utf8)
            if FileManager.default.fileExists(atPath: file.path) {
                let handle = try FileHandle(forWritingTo: file)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: entry)
            } else {
                try entry.write(to: file, options: .atomic)
            }
        } catch {
            FileHandle.standardError.write(Data("Unable to record system Sheet launch checkpoint\n".utf8))
        }
    }
}

@main
@MainActor
final class IOSSystemSheetLaunchAudit: NSObject, UIApplicationDelegate {
    static func main() {
        LaunchRole.current.checkpoint("main")
        UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil,
                          NSStringFromClass(IOSSystemSheetLaunchAudit.self))
    }

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        LaunchRole.current.checkpoint("didFinishLaunching")
        return true
    }
}

@objc(IOSSystemSheetLaunchSceneDelegate)
final class IOSSystemSheetLaunchSceneDelegate: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        let role = LaunchRole.current
        role.checkpoint("scene willConnect")
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        self.window = window
        switch role {
        case .uikit:
            let controller = UIViewController()
            controller.view.backgroundColor = .systemBackground
            let marker = UILabel()
            marker.text = "UIKit launch control ready"
            marker.isAccessibilityElement = true
            marker.translatesAutoresizingMaskIntoConstraints = false
            controller.view.addSubview(marker)
            NSLayoutConstraint.activate([
                marker.centerXAnchor.constraint(equalTo: controller.view.centerXAnchor),
                marker.centerYAnchor.constraint(equalTo: controller.view.centerYAnchor),
            ])
            window.rootViewController = controller
        case .stock:
            window.rootViewController = UIHostingController(rootView: NativeSheetLaunchFixture())
        case .swiftui:
            window.rootViewController = UIHostingController(rootView: NeutralSwiftUIFixture())
        case .attachment:
            window.rootViewController = UIHostingController(rootView: ClosedSheetAttachmentFixture())
        case .contents:
            window.rootViewController = UIHostingController(rootView: ProductSheetControlFixture(role: role) { binding in
                SwiftUI.Button("Open system sheet") { binding.wrappedValue = true }
            })
        case .trigger:
            window.rootViewController = UIHostingController(rootView: ProductSheetControlFixture(role: role) { binding in
                SheetTrigger("Open system sheet", isPresented: binding)
            })
        case .slot:
            window.rootViewController = UIHostingController(rootView: ProductSheetLaunchFixture())
        }
        role.checkpoint("root assigned")
        window.makeKeyAndVisible()
        role.checkpoint("window made visible")
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        LaunchRole.current.checkpoint("scene active")
    }
}

private struct NeutralSwiftUIFixture: View {
    var body: some View {
        Text("SwiftUI launch control ready")
            .onAppear { LaunchRole.swiftui.checkpoint("fixture appeared") }
    }
}

private struct ClosedSheetAttachmentFixture: View {
    var body: some View {
        Text("Closed product Sheet attachment ready")
            .modifier(Sheet(isPresented: .constant(false), title: "Audit system SheetClose") {
                Text("Closed attachment content")
                    .onAppear { LaunchRole.attachment.checkpoint("unexpected sheet content appeared") }
            })
            .onAppear { LaunchRole.attachment.checkpoint("fixture appeared") }
    }
}

private struct ProductSheetControlFixture<Trigger: View>: View {
    private let role: LaunchRole
    private let trigger: @MainActor (Binding<Bool>) -> Trigger
    @State private var presented = false
    @State private var closeRequests = 0
    @State private var dismissals = 0

    init(role: LaunchRole, trigger: @escaping @MainActor (Binding<Bool>) -> Trigger) {
        self.role = role
        self.trigger = trigger
    }

    private var controlled: Binding<Bool> {
        Binding(get: { presented }, set: { requested in
            role.checkpoint("binding requested \(requested)")
            if !requested {
                closeRequests += 1
                if closeRequests == 1 { return }
            }
            presented = requested
        })
    }

    var body: some View {
        VStack(spacing: 18) {
            trigger(controlled)
            Text("System sheet close requests: \(closeRequests)")
            Text("System sheet dismissals: \(dismissals)")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(Sheet(isPresented: controlled, title: "Audit system SheetClose", onDismiss: { dismissals += 1 }) {
            VStack(spacing: 12) {
                Text("Sheet content close requests: \(closeRequests)")
                Text("Sheet content dismissals: \(dismissals)")
                SwiftUI.Button("Close from content") {
                    role.checkpoint("stock content button tapped")
                    controlled.wrappedValue = false
                }
            }
            .onAppear { role.checkpoint("sheet content appeared") }
        })
        .onAppear { role.checkpoint("fixture appeared") }
    }
}

private struct NativeSheetLaunchFixture: View {
    @State private var presented = false
    @State private var closeRequests = 0
    @State private var dismissals = 0

    private var systemPresentation: Binding<Bool> {
        Binding(get: { presented }, set: { requested in
            if !requested && !presented {
                LaunchRole.stock.checkpoint("native .sheet echoed false after close")
                return
            }
            requestPresentation(requested)
        })
    }

    private func requestPresentation(_ requested: Bool) {
        LaunchRole.stock.checkpoint("binding requested \(requested)")
        if !requested {
            closeRequests += 1
            if closeRequests == 1 { return }
        }
        presented = requested
    }

    var body: some View {
        VStack(spacing: 18) {
            SwiftUI.Button("Open system sheet") { presented = true }
            Text("System sheet close requests: \(closeRequests)")
            Text("System sheet dismissals: \(dismissals)")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: systemPresentation, onDismiss: { dismissals += 1 }) {
            VStack(spacing: 12) {
                Text("Audit system SheetClose")
                Text("Sheet content close requests: \(closeRequests)")
                Text("Sheet content dismissals: \(dismissals)")
                SwiftUI.Button("Close from content") {
                    LaunchRole.stock.checkpoint("stock content button tapped")
                    requestPresentation(false)
                }
            }
            .onAppear { LaunchRole.stock.checkpoint("sheet content appeared") }
        }
        .onAppear { LaunchRole.stock.checkpoint("fixture appeared") }
    }
}

private struct ProductSheetLaunchFixture: View {
    @State private var presented = false
    @State private var closeRequests = 0
    @State private var dismissals = 0

    private var controlled: Binding<Bool> {
        Binding(get: { presented }, set: { requested in
            if !requested {
                closeRequests += 1
                if closeRequests == 1 { return }
            }
            presented = requested
        })
    }

    var body: some View {
        VStack(spacing: 18) {
            SheetTrigger("Open system sheet", isPresented: controlled)
            Text("System sheet close requests: \(closeRequests)")
            Text("System sheet dismissals: \(dismissals)")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(Sheet(isPresented: controlled, title: "Audit system SheetClose", onDismiss: { dismissals += 1 }) {
            VStack(spacing: 12) {
                Text("Sheet content close requests: \(closeRequests)")
                Text("Sheet content dismissals: \(dismissals)")
                SheetClose(accessibilityLabel: "Close from content")
            }
            .onAppear { LaunchRole.slot.checkpoint("sheet content appeared") }
        })
        .onAppear { LaunchRole.slot.checkpoint("fixture appeared") }
    }
}
