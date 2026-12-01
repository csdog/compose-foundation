import AppKit
import SwiftUI

@MainActor
private final class CardResult: ObservableObject {
    @Published var actions: [String] = []
    @Published var footerDisabled = false
}

private struct CardProbe: View {
    @ObservedObject var result: CardResult

    var body: some View {
        FoundationCard {
            Button { result.actions.append("body") } label: {
                Text("Body action").frame(width: 140, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle())
            .frame(maxWidth: .infinity)
        } footer: {
            Button { result.actions.append("footer") } label: {
                Text("Footer action").frame(width: 140, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(result.footerDisabled)
            .frame(maxWidth: .infinity)
        }
        .foundationTheme(FoundationTheme(preset: .nova))
        .frame(width: 240)
        .frame(width: 320, height: 220)
    }
}

@main @MainActor
enum MacCardInteractionAudit {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let result = CardResult()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 220),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.contentView = NSHostingView(rootView: CardProbe(result: result))
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(nanoseconds: 400_000_000)
            require(window.isKeyWindow, "The audit window needs focus")
            verifyFooterSurface()
            await click(y: 148, window: window)
            await click(y: 72, window: window)
            require(result.actions == ["body", "footer"], "The body and footer should respond separately")

            result.footerDisabled = true
            try? await Task.sleep(nanoseconds: 150_000_000)
            await click(y: 72, window: window)
            await click(y: 148, window: window)
            require(result.actions == ["body", "footer", "body"], "Disabling the footer should preserve the body action")
            print("PASS: Nova Card body and footer controls remain independently actionable")
            exit(0)
        }
        app.run()
    }

    private static func verifyFooterSurface() {
        var palette = FoundationPalette.neutralLight
        palette.card = .black
        palette.secondary = .red
        palette.muted = .blue
        palette.border = Color(red: 0, green: 1, blue: 0)

        for preset: FoundationStylePreset? in [.nova, .vega, nil] {
            let theme = preset.map { FoundationTheme(preset: $0, light: palette) } ?? FoundationTheme(light: palette)
            let card = FoundationCard {
                Color.clear.frame(width: 160, height: 24)
            } footer: {
                Color.clear.frame(height: 24)
            }
            .frame(width: 200)
            .foundationTheme(theme)
            .environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: card)
            renderer.scale = 1
            guard let image = renderer.cgImage, image.height > 6 else {
                require(false, "The Card surface probe did not render")
                return
            }
            let bitmap = NSBitmapImageRep(cgImage: image)
            let pixels = (3..<(image.height - 3)).compactMap { y in
                bitmap.colorAt(x: image.width / 2, y: y)?.usingColorSpace(.sRGB)
            }
            require(pixels.count == image.height - 6, "The Card surface probe needs valid sRGB pixels")
            let hasMutedFill = pixels.filter { $0.blueComponent > 0.25 && $0.redComponent < 0.1 }.count >= 12
            let hasSecondaryFill = pixels.contains { $0.redComponent > 0.25 }
            let hasDivider = pixels.contains { $0.greenComponent > 0.6 }
            require(!hasSecondaryFill, "The Card footer must follow muted even when secondary differs")
            require(hasMutedFill == (preset == .nova), "Only Nova applies the muted footer fill")
            require(hasDivider == (preset == .nova), "Only Nova draws the footer divider")
        }
        print("PASS: Card footer respects the Nova preset and custom muted token")
    }

    private static func require(_ condition: Bool, _ message: String) {
        guard condition else {
            print("FAIL: \(message)")
            exit(1)
        }
    }

    private static func click(y: CGFloat, window: NSWindow) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(
                with: type, location: NSPoint(x: 160, y: y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ) {
                NSApplication.shared.postEvent(event, atStart: false)
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }
}
