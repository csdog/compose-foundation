import AppKit
import SwiftUI

@MainActor
private final class ItemResult: ObservableObject {
    @Published var approveDisabled = false
    @Published var rightToLeft = false
    var actions: [String] = []
}

private struct ItemProbe: View {
    @ObservedObject var result: ItemResult

    var body: some View {
        FoundationItem("Report", description: "Ready for review", variant: .outline) {
            Image(systemName: "doc").accessibilityHidden(true)
        } actions: {
            HStack(spacing: 8) {
                action("Open")
                action("Approve").disabled(result.approveDisabled)
            }
        }
        .foundationTheme(FoundationTheme(preset: .nova))
        .environment(\.layoutDirection, result.rightToLeft ? .rightToLeft : .leftToRight)
        .frame(width: 320, height: 140)
    }

    private func action(_ name: String) -> some View {
        Button { result.actions.append(name) } label: {
            Text(name).frame(width: 64, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
    }
}

@main @MainActor
enum MacItemInteractionAudit {
    static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.regular)
        let result = ItemResult()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 140),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.contentView = NSHostingView(rootView: ItemProbe(result: result))
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            application.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(400))
            require(window.isKeyWindow, "The audit window needs focus")
            verifyOptionalSlots()

            await click(x: 203, in: window)
            await click(x: 275, in: window)
            require(result.actions == ["Open", "Approve"], "The two actions respond independently")

            result.approveDisabled = true
            result.rightToLeft = true
            try? await Task.sleep(for: .milliseconds(180))
            await click(x: 45, in: window)
            await click(x: 117, in: window)
            require(result.actions == ["Open", "Approve", "Open"], "RTL mirrors the controls and preserves disabled behavior")
            print("PASS: hidden Item media and actions leave no space")
            print("PASS: Item actions remain independent, honor disabling, and mirror in RTL")
            exit(0)
        }
        application.run()
    }

    private static func verifyOptionalSlots() {
        let title = "Export monthly report"
        let description = "The archived report is available for review."
        func media() -> some View { Color.purple.frame(width: 20, height: 20) }
        func action(width: CGFloat = 40) -> some View { Color.teal.frame(width: width, height: 24) }

        func rendered(_ item: some View, width: CGFloat) -> Data? {
            let renderer = ImageRenderer(content: item
                .frame(width: width)
                .foundationTheme(FoundationTheme(preset: .nova))
                .environment(\.colorScheme, .light))
            renderer.scale = 1
            return renderer.cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
        }

        let empty = FoundationItem(title, description: description, variant: .outline) {
            EmptyView()
        } actions: {
            EmptyView()
        }
        let populated = FoundationItem(title, description: description, variant: .outline) {
            media()
        } actions: {
            action()
        }
        func conditional(visible: Bool) -> some View {
            let actionWidth: CGFloat? = visible ? 40 : nil
            return FoundationItem(title, description: description, variant: .outline) {
                if visible { media() }
            } actions: {
                if let actionWidth { action(width: actionWidth) }
            }
        }
        let hidden = conditional(visible: false)
        let visible = conditional(visible: true)
        for width: CGFloat in [128, 145, 164, 185] {
            let reference = rendered(empty, width: width)
            require(reference != nil && reference == rendered(hidden, width: width),
                    "Hidden Item slots must match empty slots at \(width) pt")
            let withSlots = rendered(populated, width: width)
            require(withSlots != nil && withSlots != reference && withSlots == rendered(visible, width: width),
                    "Visible conditional Item slots must match direct slots at \(width) pt")
        }
    }

    private static func require(_ condition: Bool, _ message: String) {
        guard condition else {
            print("FAIL: \(message)")
            exit(1)
        }
    }

    private static func click(x: CGFloat, in window: NSWindow) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: 70), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ) {
                NSApplication.shared.postEvent(event, atStart: false)
            }
            try? await Task.sleep(for: .milliseconds(140))
        }
    }
}
