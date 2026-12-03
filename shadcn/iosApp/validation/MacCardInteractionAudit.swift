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

private struct CardSurfaceProbe: View {
    let theme: FoundationTheme
    let scheme: ColorScheme

    var body: some View {
        FoundationCard {
            outline
        } footer: {
            outline
        }
        .frame(width: 160)
        .foundationTheme(theme)
        .environment(\.colorScheme, scheme)
    }

    private var outline: some View {
        Button(action: {}) {
            Color.clear.frame(width: 36, height: 16)
        }
        .buttonStyle(FoundationButtonStyle(.outline))
        .frame(maxWidth: .infinity)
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
            await click(y: 148, window: window)
            await click(y: 72, window: window)
            require(result.actions == ["body", "footer"], "The body and footer should respond separately")

            result.footerDisabled = true
            try? await Task.sleep(nanoseconds: 150_000_000)
            await click(y: 72, window: window)
            await click(y: 148, window: window)
            require(result.actions == ["body", "footer", "body"], "Disabling the footer should preserve the body action")
            print("PASS: Nova Card body and footer controls remain independently actionable")
            if #available(macOS 13, *) {
                verifySurfaceColors()
                print("PASS: Nova Card and Command surfaces use the current muted and input roles")
            }
            exit(0)
        }
        app.run()
    }

    @available(macOS 13, *)
    private static func verifySurfaceColors() {
        for scheme in [ColorScheme.light, .dark] {
            let neutral = scheme == .dark ? FoundationPalette.neutralDark : .neutralLight
            var custom = neutral
            custom.card = Color(red: 0.18, green: 0.18, blue: 0.18)
            custom.muted = Color(red: 1, green: 0, blue: 0)
            custom.secondary = Color(red: 0, green: 0, blue: 1)
            custom.input = Color(red: 0, green: 1, blue: 0)

            for (description, palette) in [("neutral", neutral), ("custom", custom)] {
                let theme = FoundationTheme(preset: .nova, light: palette, dark: palette)
                let probe = ImageRenderer(content: CardSurfaceProbe(theme: theme, scheme: scheme))
                guard let image = probe.cgImage else { require(false, "Could not render Nova Card"); return }
                let bodyY = image.height / 4
                let footerY = image.height * 3 / 4
                let tint = palette.muted.opacity(0.5)
                assertPixel(image, image.width / 4, bodyY, colors: [palette.card], label: "\(description) Card")
                assertPixel(image, image.width / 4, footerY, colors: [palette.card, tint], label: "\(description) footer")

                let command = FoundationCommand<String>(sections: []) { _ in }
                    .footer { Color.clear.frame(height: 24) }
                    .frame(width: 240)
                    .foundationTheme(theme)
                    .environment(\.colorScheme, scheme)
                guard let commandImage = ImageRenderer(content: command).cgImage else {
                    require(false, "Could not render Nova Command")
                    return
                }
                assertPixel(commandImage, commandImage.width / 4, commandImage.height - 24,
                            colors: [palette.card, tint], label: "\(description) Command footer")
                if scheme == .dark {
                    let outline = palette.input.opacity(0.3)
                    assertPixel(image, image.width / 2, bodyY, colors: [palette.card, outline], label: "\(description) body outline")
                    assertPixel(image, image.width / 2, footerY, colors: [palette.card, tint, outline], label: "\(description) footer outline")
                }
            }
        }
    }

    @available(macOS 13, *)
    private static func assertPixel(_ image: CGImage, _ x: Int, _ y: Int, colors: [Color], label: String) {
        let renderer = ImageRenderer(content: ZStack {
            ForEach(colors.indices, id: \.self) { colors[$0] }
        }.frame(width: 8, height: 8))
        guard let swatch = renderer.cgImage, let expected = rgb(swatch, 4, 4), let actual = rgb(image, x, y) else {
            require(false, "Could not sample \(label)")
            return
        }
        require(zip(actual, expected).allSatisfy { abs(Int($0.0) - Int($0.1)) <= 1 },
                "\(label) sampled \(actual), expected \(expected)")
    }

    private static func rgb(_ image: CGImage, _ x: Int, _ y: Int) -> [UInt8]? {
        let format = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let sample = image.cropping(to: CGRect(x: CGFloat(x), y: CGFloat(y), width: 1, height: 1)),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: colorSpace, bitmapInfo: format),
              let component = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Array(UnsafeBufferPointer(start: component, count: 3))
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
