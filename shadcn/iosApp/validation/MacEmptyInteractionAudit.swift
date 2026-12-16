import AppKit
import SwiftUI

@MainActor
private final class EmptyResult: ObservableObject {
    @Published var importDisabled = false
    @Published var preset: StylePreset = .nova
    var actions: [String] = []
    var actionInvocations: [String: [Int]] = [:]
}

private struct EmptyProbe: View {
    @ObservedObject var result: EmptyResult

    var body: some View {
        Shadcn.Empty("No Projects Yet", variant: .outline) {
            HStack(spacing: 8) {
                EmptyActionProbe(title: "Create", result: result)
                EmptyActionProbe(title: "Import", result: result).disabled(result.importDisabled)
            }
        }
        .shadcnTheme(Theme(preset: result.preset))
        .frame(width: 300, height: 220)
    }
}

private struct EmptyActionProbe: View {
    var title: String
    var result: EmptyResult
    @State private var invocationCount = 0

    var body: some View {
        Button {
            invocationCount += 1
            result.actions.append(title)
            result.actionInvocations[title, default: []].append(invocationCount)
        } label: {
            Text(title).frame(width: 80, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
    }
}

@main @MainActor
enum MacEmptyInteractionAudit {
    static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.regular)
        let normalCopy = copyWidths(ancestor: nil)
        let customCopy = copyWidths(ancestor: .system(size: 32, weight: .regular, design: .monospaced))
        require(normalCopy.title > 0 && customCopy.title > normalCopy.title,
                "An inherited font should change the rendered Nova Empty title")
        require(normalCopy.message > 0 && customCopy.message > normalCopy.message,
                "An inherited font should change the rendered Nova Empty description")
        require(normalCopy.mutedMedia, "The Nova Empty icon tile should honor a custom muted surface")
        let result = EmptyResult()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 220),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.contentView = NSHostingView(rootView: EmptyProbe(result: result))
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            application.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(400))
            require(window.isKeyWindow, "The audit window needs focus")

            await click(x: 106, in: window)
            await click(x: 194, in: window)
            require(result.actions == ["Create", "Import"], "The outline leaves both actions independently clickable")

            result.importDisabled = true
            try? await Task.sleep(for: .milliseconds(180))
            await click(x: 194, in: window)
            await click(x: 106, in: window)
            require(result.actions == ["Create", "Import", "Create"], "Disabling import leaves create usable")
            for preset in [StylePreset.vega, .nova] {
                result.preset = preset
                try? await Task.sleep(for: .milliseconds(180))
                await click(x: 106, in: window)
            }
            require(result.actionInvocations["Create"] == [1, 2, 3, 4],
                    "Changing the preset must preserve state in the original action view")
            print("PASS: Nova Empty inherits typography, uses the muted surface, and keeps independent action hit targets")
            exit(0)
        }
        application.run()
    }

    private static func copyWidths(ancestor: Font?) -> (title: Int, message: Int, mutedMedia: Bool) {
        var light = Palette.neutralLight
        light.foreground = .black
        light.mutedForeground = Color(red: 1, green: 0, blue: 0)
        light.secondary = Color(red: 0, green: 0, blue: 1)
        light.muted = Color(red: 0, green: 1, blue: 0)
        let sample = Shadcn.Empty("Sample", message: "Sample", symbol: "folder")
            .font(ancestor)
            .shadcnTheme(Theme(preset: .nova, light: light))
            .environment(\.colorScheme, .light)
            .frame(width: 300, height: 220)
        guard let image = ImageRenderer(content: sample).cgImage else {
            preconditionFailure("Could not render the Nova Empty copy")
        }
        let bitmap = NSBitmapImageRep(cgImage: image)
        var titleColumns: Set<Int> = []
        var messageColumns: Set<Int> = []
        var mutedMedia = false
        for x in 0..<bitmap.pixelsWide {
            for y in 0..<bitmap.pixelsHigh {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.alphaComponent > 0.9 else {
                    continue
                }
                if color.redComponent < 0.2 && color.greenComponent < 0.2 && color.blueComponent < 0.2 {
                    titleColumns.insert(x)
                } else if color.redComponent > 0.8 && color.greenComponent < 0.2 && color.blueComponent < 0.2 {
                    messageColumns.insert(x)
                } else if color.redComponent < 0.2 && color.greenComponent > 0.8 && color.blueComponent < 0.2 {
                    mutedMedia = true
                }
            }
        }
        return (titleColumns.count, messageColumns.count, mutedMedia)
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
                with: type, location: NSPoint(x: x, y: 94), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ) {
                NSApplication.shared.postEvent(event, atStart: false)
            }
            try? await Task.sleep(for: .milliseconds(140))
        }
    }
}
