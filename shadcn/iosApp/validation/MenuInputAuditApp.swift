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
        let stockMenu = arguments.contains("--stock-menu-control")
        if arguments.contains("--context-menu-interaction") {
            fixture = AnyView(ContextMenuInteractionFixture(stock: stockMenu))
        } else if arguments.contains("--dropdown-menu-interaction") {
            fixture = AnyView(DropdownMenuInteractionFixture(stock: stockMenu))
        } else if arguments.contains("--command-interaction") {
            fixture = AnyView(CommandInteractionFixture())
        } else if arguments.contains("--command-states-interaction") {
            fixture = AnyView(CommandStatesInteractionFixture())
        } else if arguments.contains("--textarea-touch-interaction") {
            fixture = AnyView(TextareaTouchFixture(rightToLeft: arguments.contains("--textarea-touch-rtl")))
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
    let stock: Bool

    @State private var result = "No action"
    @State private var actionCount = 0

    var body: some View {
        VStack {
            Group {
                if stock {
                    Text("Long press here")
                        .frame(width: 320, height: 180)
                        .contentShape(Rectangle())
                        .contextMenu { actions }
                } else {
                    Text("Long press here")
                        .modifier(Shadcn.ContextMenu(triggerStyle: .outline) { actions })
                }
            }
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

    @ViewBuilder private var actions: some View {
        Button("Back") { record("Back selected") }
        Button("Forward") { record("Forward selected") }.disabled(true)
        Button("Reload") { record("Reload selected") }
        Menu("More Tools") {
            Button("Save Page") { record("Save Page selected") }
        }
    }

    private func record(_ action: String) {
        result = action
        actionCount += 1
    }
}

private struct DropdownMenuInteractionFixture: View {
    let stock: Bool

    @State private var result = "No action"
    @State private var actionCount = 0

    var body: some View {
        VStack(spacing: 24) {
            if stock {
                Menu {
                    actions
                } label: {
                    Text("Open actions")
                }
            } else {
                DropdownMenu {
                    actions
                } trigger: {
                    Text("Open actions")
                }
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

    @ViewBuilder private var actions: some View {
        Section(header: Text("My Account")) {
            Button("Profile") { record("Profile selected") }
            Button("API") { record("API selected") }.disabled(true)
            Button("Settings") { record("Settings selected") }
        }
        Menu("Invite users") {
            Button("Email") { record("Email selected") }
        }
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

private struct TextareaTouchFixture: View {
    let rightToLeft: Bool

    @State private var message = ""
    @State private var other = ""
    @State private var invalid = false
    @State private var disabled = false

    var body: some View {
        var light = Palette.neutralLight
        // Distinct tokens are a rendering witness, independent of the screenshot baseline palette.
        light.foreground = Color(red: 0.07, green: 0.20, blue: 0.75)
        light.ring = .red
        light.input = Color(red: 0.40, green: 0.55, blue: 0.38)
        let theme = Theme(preset: .nova, light: light)

        return VStack(spacing: 12) {
            Text(rightToLeft ? "Textarea RTL" : "Textarea LTR")
            Textarea("Message", text: $message,
                     placeholder: rightToLeft ? "اكتب رسالة" : "Enter a message", invalid: invalid)
                .disabled(disabled)
                .frame(width: 280, height: 100)
                .accessibilityIdentifier("textarea-editor")
            TextField("Other editor", text: $other)
                .textFieldStyle(.roundedBorder)
                .frame(width: 240, height: 44)
                .accessibilityIdentifier("textarea-other")
            HStack(spacing: 16) {
                Button("Toggle invalid") { invalid.toggle() }
                Button("Disable editor") { disabled = true }
            }
            Text("Bound text: " + message.replacingOccurrences(of: "\n", with: "|"))
                .accessibilityIdentifier("textarea-result")
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white, alignment: .center)
        .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight)
        .environment(\.colorScheme, .light)
        .shadcnTheme(theme)
    }
}
