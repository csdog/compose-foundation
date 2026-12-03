import AppKit
import SwiftUI

@MainActor
private final class AlertDialogAuditState: ObservableObject {
    @Published var visible = false
    var cancelled = 0
    var confirmed = 0
    var backgroundClicks = 0
    var dismissals = 0
    var triggerFocused = false
}

private struct AlertDialogAuditFixture: View {
    @ObservedObject var state: AlertDialogAuditState
    @FocusState private var triggerFocused: Bool

    var body: some View {
        var palette = Palette.neutralLight
        palette.muted = .blue
        palette.secondary = .red
        return ZStack(alignment: .topLeading) {
            Button("Open") {
                state.backgroundClicks += 1
                state.visible = true
            }
            .focusable(interactions: [.edit, .activate])
            .focused($triggerFocused)
            .onChange(of: triggerFocused) { _, focused in state.triggerFocused = focused }
            .onKeyPress(keys: ["d"], phases: .down) { _ in
                state.visible = true
                return .handled
            }
            .frame(width: 100, height: 44)
            .padding(20)
        }
        .frame(width: 720, height: 400, alignment: .topLeading)
        .background(Color.white)
        .modifier(AlertDialog(
            isPresented: $state.visible, title: "Are you absolutely sure?",
            message: "This action cannot be undone. This will permanently delete your account from our servers.",
            size: .regular, onCancel: { state.cancelled += 1 }, onConfirm: { state.confirmed += 1 }
        ).onDismiss {
            state.dismissals += 1
            triggerFocused = true
        })
        .shadcnTheme(Theme(preset: .nova, light: palette))
        .environment(\.colorScheme, .light)
    }
}

private struct AlertDialogMediaFixture: View {
    let preset: StylePreset

    var body: some View {
        var palette = Palette.neutralLight
        palette.muted = Color(red: 0, green: 0, blue: 1)
        palette.secondary = Color(red: 1, green: 0, blue: 0)
        return Color.white.frame(width: 720, height: 400)
            .modifier(AlertDialog(
                isPresented: .constant(true), title: "Media", message: "Media badge example",
                size: .small, onConfirm: {}
            ) { Image(systemName: "star.fill") })
            .shadcnTheme(Theme(preset: preset, light: palette))
            .environment(\.colorScheme, .light)
    }
}

@main @MainActor
enum MacAlertDialogAudit {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let state = AlertDialogAuditState()
        let rightToLeft = CommandLine.arguments.contains("--rtl")
        let mediaDiagnostics = CommandLine.arguments.first { $0.hasPrefix("--media-audit-dir=") }
            .map { String($0.dropFirst("--media-audit-dir=".count)) }
        let triggerX: CGFloat = rightToLeft ? 650 : 70
        let confirmX: CGFloat = rightToLeft ? 225 : 495
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 400),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: AlertDialogAuditFixture(state: state)
            .environment(\.layoutDirection, rightToLeft ? .rightToLeft : .leftToRight))
        window.contentView = host
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(420))
            require(window.isKeyWindow, "The audit window needs focus")

            await click(x: triggerX, y: 358, in: window)
            require(state.visible && state.backgroundClicks == 1, "The trigger opens the modal")
            require(footerUsesMutedRole(in: host), "The Nova footer uses muted when secondary is a different color")
            await click(x: triggerX, y: 358, in: window)
            require(state.visible && state.backgroundClicks == 1, "Outside clicks leave the modal open and block its trigger")

            await press("\r", code: 36, in: window)
            require(!state.visible && state.cancelled == 1 && state.confirmed == 0, "Initial Return activates Cancel")

            require(state.dismissals == 1 && state.triggerFocused, "Return restores trigger focus after cancellation")
            await press("d", code: 2, in: window)
            require(state.visible, "The restored trigger receives the keyboard event and reopens the dialog")
            await press("\u{1b}", code: 53, in: window)
            require(!state.visible && state.cancelled == 2 && state.confirmed == 0, "Escape cancels exactly once")

            require(state.dismissals == 2 && state.triggerFocused, "Escape restores trigger focus")
            await press("d", code: 2, in: window)
            require(state.visible, "The dialog can reopen from the restored trigger")
            await click(x: confirmX, y: 139, in: window)
            require(!state.visible && state.cancelled == 2 && state.confirmed == 1, "Confirm runs exactly once")
            require(state.dismissals == 3 && state.triggerFocused, "Confirmation restores trigger focus")
            await press("d", code: 2, in: window)
            require(state.visible, "The restored trigger can reopen the dialog after confirmation")
            state.visible = false
            try? await Task.sleep(for: .milliseconds(200))
            require(state.dismissals == 4 && state.triggerFocused && state.cancelled == 2 && state.confirmed == 1,
                    "Programmatic closure only reports dismissal and restores trigger focus")
            await press("d", code: 2, in: window)
            require(state.visible && state.dismissals == 4, "The restored trigger reopens after programmatic closure")
            state.visible = false
            try? await Task.sleep(for: .milliseconds(200))
            require(state.dismissals == 5 && state.triggerFocused && state.cancelled == 2 && state.confirmed == 1,
                    "The final programmatic closure reports exactly one additional dismissal")
            if !rightToLeft {
                for preset in [StylePreset.nova, .vega] {
                    let media = NSHostingView(rootView: AlertDialogMediaFixture(preset: preset))
                    window.contentView = media
                    try? await Task.sleep(for: .milliseconds(250))
                    if let directory = mediaDiagnostics {
                        do {
                            try captureMediaDiagnostics(host: media, preset: preset, directory: directory)
                        } catch {
                            print("FAIL: Could not render media diagnostic: \(error)")
                            exit(1)
                        }
                    } else {
                        require(mediaUsesExpectedRole(in: media, expectsMuted: preset == .nova),
                                "The \(preset) media badge did not use its expected theme role")
                    }
                }
                if mediaDiagnostics == nil {
                    print("Nova and Vega media badges use their own theme roles")
                }
            }
            print("PASS: Alert Dialog \(rightToLeft ? "RTL" : "LTR") restores focus and routes real keyboard reopening after each dismissal")
            exit(0)
        }
        app.run()
    }

    private static func captureMediaDiagnostics(host: NSView, preset: StylePreset, directory: String) throws {
        host.layoutSubtreeIfNeeded()
        guard let cached = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { failMediaCapture() }
        host.cacheDisplay(in: host.bounds, to: cached)
        try saveMediaDiagnostics(cached, mode: "cached", preset: preset, directory: directory)

        let renderer = ImageRenderer(content: AlertDialogMediaFixture(preset: preset))
        renderer.proposedSize = ProposedViewSize(width: 720, height: 400)
        renderer.scale = CGFloat(cached.pixelsWide) / 720
        guard let image = renderer.cgImage else { failMediaCapture() }
        try saveMediaDiagnostics(NSBitmapImageRep(cgImage: image), mode: "renderer", preset: preset, directory: directory)
    }

    private static func saveMediaDiagnostics(
        _ bitmap: NSBitmapImageRep, mode: String, preset: StylePreset, directory: String
    ) throws {
        let url = URL(fileURLWithPath: directory, isDirectory: true).appendingPathComponent("\(preset)-\(mode).png")
        guard let data = bitmap.representation(using: .png, properties: [:]) else { failMediaCapture() }
        try data.write(to: url)
        let blue = mediaArea(in: bitmap, expectsMuted: true)
        let red = mediaArea(in: bitmap, expectsMuted: false)
        print("TRACE media preset=\(preset) mode=\(mode) pixels=\(bitmap.pixelsWide)x\(bitmap.pixelsHigh) blue=\(blue) red=\(red)")
        require((preset == .nova ? blue : red) > 400 && (preset == .nova ? red : blue) < 100,
                "The \(preset) media badge did not use its expected theme role in \(mode)")
    }

    private static func failMediaCapture() -> Never {
        print("FAIL: Could not render the Alert Dialog media fixture")
        exit(1)
    }

    private static func mediaUsesExpectedRole(in host: NSView, expectsMuted: Bool) -> Bool {
        guard host.bounds.width > 0, let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            return false
        }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return mediaArea(in: bitmap, expectsMuted: expectsMuted) > 400
    }

    private static func mediaArea(in bitmap: NSBitmapImageRep, expectsMuted: Bool) -> CGFloat {
        guard let image = bitmap.cgImage, let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return 0 }
        let width = image.width
        let height = image.height
        let bytesPerRow = width * 4
        let format = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: format),
              let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return 0 }
        context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        let scale = CGFloat(width) / 720
        let columns = Int(320 * scale)..<Int(400 * scale)
        let selectedChannel = expectsMuted ? 2 : 0
        let otherChannel = expectsMuted ? 0 : 2
        var matches = 0
        for y in 0..<height {
            for x in columns {
                let pixel = y * bytesPerRow + x * 4
                if bytes[pixel + 3] == 255, bytes[pixel + selectedChannel] > 204,
                   bytes[pixel + 1] < 38, bytes[pixel + otherChannel] < 38 {
                    matches += 1
                }
            }
        }
        return CGFloat(matches) / (scale * scale)
    }

    private static func footerUsesMutedRole(in host: NSView) -> Bool {
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return false }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / host.bounds.width
        let column = Int(190 * scale)
        return (0..<bitmap.pixelsHigh).contains { y in
            guard let color = bitmap.colorAt(x: column, y: y)?.usingColorSpace(.sRGB) else { return false }
            return color.blueComponent - color.redComponent > 0.25
        }
    }

    private static func click(x: CGFloat, y: CGFloat, in window: NSWindow) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ) {
                NSApplication.shared.postEvent(event, atStart: false)
            }
            try? await Task.sleep(for: .milliseconds(160))
        }
    }

    private static func press(_ key: String, code: UInt16, in window: NSWindow) async {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                            context: nil, characters: key, charactersIgnoringModifiers: key,
                                            isARepeat: false, keyCode: code) {
                NSApplication.shared.postEvent(event, atStart: false)
            }
        }
        try? await Task.sleep(for: .milliseconds(200))
    }

    private static func require(_ condition: Bool, _ message: String) {
        if !condition {
            print("FAIL: \(message)")
            exit(1)
        }
    }
}
