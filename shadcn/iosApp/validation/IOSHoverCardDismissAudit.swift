import SwiftUI
import UIKit

@main
final class IOSHoverCardDismissAudit: NSObject, UIApplicationDelegate {}

@objc(IOSAuditSceneDelegate)
final class IOSHoverCardAuditScene: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        let state = HoverDismissAuditState()
        state.window = window
        window.rootViewController = UIHostingController(rootView: HoverDismissAuditFixture(state: state))
        window.makeKeyAndVisible()
        self.window = window
        Task { @MainActor in
            while !Task.isCancelled {
                state.writeSnapshot()
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
    }
}

@MainActor
private final class HoverDismissAuditState: ObservableObject {
    @Published var presented = false
    let interaction = FoundationHoverCardInteraction()
    weak var window: UIWindow?
    weak var editor: UITextField?
    var triggerActions = 0
    var outsideActions = 0
    var simulatedLeaves = 0
    var nativeLeaves = 0
    private var pointerInTrigger = false
    private var pointerInCard = false

    var presentation: Binding<Bool> { Binding(get: { self.presented }, set: { self.presented = $0 }) }

    func hover(_ inside: Bool) {
        if !inside { simulatedLeaves += 1 }
        interaction.pointerChanged(inside, isTrigger: true, presented: presentation, closeDelay: 100_000_000)
    }

    func observeNativeHover(_ inside: Bool, trigger: Bool) {
        if !inside && (trigger ? pointerInTrigger : pointerInCard) { nativeLeaves += 1 }
        if trigger { pointerInTrigger = inside } else { pointerInCard = inside }
    }

    func writeSnapshot() {
        guard let window, let scene = window.windowScene else { return }
        let panel = scene.windows.first {
            !$0.isHidden && String(describing: type(of: $0)).contains("PopoverWindow")
        }
        let status: [String: Any] = [
            "presented": presented,
            "hover": interaction.openedByHover,
            "cardVisible": panel != nil,
            "cardKey": panel?.isKeyWindow == true,
            "parentKey": window.isKeyWindow,
            "editorFocused": editor?.isFirstResponder == true,
            "editorText": editor?.text ?? "",
            "triggerActions": triggerActions,
            "outsideActions": outsideActions,
            "simulatedLeaves": simulatedLeaves,
            "nativeLeaves": nativeLeaves,
        ]
        let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents/hover-dismiss.json")
        if let data = try? JSONSerialization.data(withJSONObject: status, options: .sortedKeys) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

private struct HoverDismissAuditFixture: View {
    @ObservedObject var state: HoverDismissAuditState

    var body: some View {
        VStack(spacing: 20) {
            HoverDismissAuditEditor(state: state).frame(width: 220, height: 44)
            Button("Outside control") { state.outsideActions += 1 }
            HStack(spacing: 24) {
                Button("Schedule hover") { state.hover(true) }
                Button("Trigger action") { state.triggerActions += 1 }
                Button("End hover") { state.hover(false) }
                Button("Open active card") { state.interaction.openFromTouch(state.presentation) }
            }
            .onHover { state.observeNativeHover($0, trigger: true) }
            .modifier(FoundationHoverCard(presentation: state.presentation, interaction: state.interaction) {
                Text("Hover Card content").frame(height: 56)
                    .onHover { state.observeNativeHover($0, trigger: false) }
            })
            Spacer()
        }
        .padding(.top, 32)
        .foundationTheme(FoundationTheme(preset: .nova))
    }
}

private struct HoverDismissAuditEditor: UIViewRepresentable {
    let state: HoverDismissAuditState

    func makeUIView(context: Context) -> UITextField {
        let editor = UITextField()
        editor.accessibilityLabel = "Parent editor"
        editor.placeholder = "Parent editor"
        editor.borderStyle = .roundedRect
        editor.autocorrectionType = .no
        editor.autocapitalizationType = .none
        state.editor = editor
        return editor
    }

    func updateUIView(_ editor: UITextField, context: Context) {}
}
