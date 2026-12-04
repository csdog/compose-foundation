import SwiftUI
import UIKit

@main
final class MenuInputAuditApp: NSObject, UIApplicationDelegate {}

@objc(IOSAuditSceneDelegate)
final class MenuInputAuditSceneDelegate: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let arguments = ProcessInfo.processInfo.arguments
        let fixture: AnyView
        if arguments.contains("--context-menu-interaction") {
            fixture = AnyView(ContextMenuInteractionFixture())
        } else if arguments.contains("--dropdown-menu-interaction") {
            fixture = AnyView(DropdownMenuInteractionFixture())
        } else if arguments.contains("--command-interaction") {
            fixture = AnyView(CommandInteractionFixture())
        } else if arguments.contains("--command-states-interaction") {
            fixture = AnyView(CommandStatesInteractionFixture())
        } else {
            return
        }

        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = UIHostingController(rootView: fixture)
        self.window = window
        window.makeKeyAndVisible()
    }
}

// Narrow ports of the native input fixtures. The static screenshot host stays independent.
private struct ContextMenuInteractionFixture: View {
    @State private var result = "No action"
    @State private var actionCount = 0

    var body: some View {
        VStack {
            Text("Long press here")
                .modifier(Shadcn.ContextMenu(triggerStyle: .outline) {
                    Button("Back") { record("Back selected") }
                    Button("Forward") { record("Forward selected") }
                        .disabled(true)
                    Button("Reload") { record("Reload selected") }
                    Menu("More Tools") {
                        Button("Save Page") { record("Save Page selected") }
                    }
                })
                .accessibilityIdentifier("context-menu-trigger")
            Spacer()
            Text(result)
                .accessibilityIdentifier("context-menu-result")
            Text("Actions: \(actionCount)").accessibilityIdentifier("menu-audit-actions")
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .shadcnTheme(Theme(preset: .nova))
    }

    private func record(_ action: String) {
        result = action
        actionCount += 1
    }
}

private struct DropdownMenuInteractionFixture: View {
    @State private var result = "No action"
    @State private var actionCount = 0

    var body: some View {
        VStack(spacing: 24) {
            DropdownMenu {
                Section(header: Text("My Account")) {
                    Button("Profile") { record("Profile selected") }
                    Button("API") { record("API selected") }
                        .disabled(true)
                    Button("Settings") { record("Settings selected") }
                }
                Menu("Invite users") {
                    Button("Email") { record("Email selected") }
                }
            } trigger: {
                Text("Open actions")
            }
            Spacer()
            Text(result)
                .accessibilityIdentifier("dropdown-result")
            Text("Actions: \(actionCount)").accessibilityIdentifier("menu-audit-actions")
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .shadcnTheme(Theme(preset: .nova))
    }

    private func record(_ action: String) {
        result = action
        actionCount += 1
    }
}

private struct CommandInteractionFixture: View {
    @State private var result = "No action"
    @State private var actionCount = 0

    var body: some View {
        VStack(spacing: 14) {
            Command(sections: [
                .init(id: "suggestions", title: "Suggestions", actions: [
                    .init("Calendar", value: "Calendar"),
                    .init("Calculator", value: "Calculator", isEnabled: false),
                ]),
                .init(id: "settings", title: "Settings", actions: [
                    .init("Profile", value: "Profile"), .init("Billing", value: "Billing"),
                ]),
            ]) { record($0) }
            Text(result).accessibilityIdentifier("command-result")
            Text("Actions: \(actionCount)").accessibilityIdentifier("menu-audit-actions")
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .shadcnTheme(Theme(preset: .nova))
    }

    private func record(_ action: String) {
        result = action
        actionCount += 1
    }
}

private struct CommandStatesInteractionFixture: View {
    @State private var loading = true
    @State private var result = "No action"
    @State private var actionCount = 0

    var body: some View {
        VStack(spacing: 14) {
            Button("Finish loading") { loading = false }
            Command(sections: [
                .init(id: "settings", title: "Settings", actions: [.init("Profile", value: "Profile")]),
            ], query: nil, actionAppearance: [
                "Profile": .init(shortcutLabel: "⌘P", shortcut: KeyboardShortcut("p")),
            ]) { record($0) }
            .loading(loading ? "Loading commands" : nil)
            .footer {
                Button("Command help") { record("Help selected") }
            }
            Text(result).accessibilityIdentifier("command-state-result")
            Text("Actions: \(actionCount)").accessibilityIdentifier("menu-audit-actions")
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .shadcnTheme(Theme(preset: .nova))
    }

    private func record(_ action: String) {
        result = action
        actionCount += 1
    }
}
