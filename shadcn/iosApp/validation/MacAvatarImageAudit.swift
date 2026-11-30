import AppKit
import Foundation
import SwiftUI

@MainActor
private final class AvatarResult: ObservableObject {
    @Published var remoteImageURL: URL?

    init(remoteImageURL: URL) {
        self.remoteImageURL = remoteImageURL
    }
}

private struct AvatarProbe: View {
    @ObservedObject var result: AvatarResult
    let remote: URL
    let image: NSImage

    var body: some View {
        HStack(spacing: 20) {
            FoundationAvatar("Local avatar", image: Image(nsImage: image))
            FoundationAvatar("Remote avatar", imageURL: result.remoteImageURL, fallback: "")
            FoundationAvatar("Unavailable image", imageURL: remote.appendingPathComponent("missing.png"), fallback: "")
        }
        .frame(width: 240, height: 120)
        .background(Color.white)
        .foundationTheme(FoundationTheme(preset: .nova))
        .environment(\.colorScheme, .light)
    }
}

@main @MainActor
enum MacAvatarImageAudit {
    static func main() {
        let args = CommandLine.arguments
        guard args.count == 3, let remote = URL(string: args[1]), let image = NSImage(contentsOfFile: args[2]) else {
            fail("Expected the loopback URL and a local PNG")
        }
        let application = NSApplication.shared
        application.setActivationPolicy(.regular)
        let red = remote.appendingPathComponent("avatar.png")
        let blue = remote.appendingPathComponent("blue.png")
        let green = remote.appendingPathComponent("green.png")
        let slow = remote.appendingPathComponent("slow-avatar.png")
        let result = AvatarResult(remoteImageURL: red)
        let view = NSHostingView(rootView: AvatarProbe(result: result, remote: remote, image: image))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 120),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = view
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            await waitForColors(in: view, expected: "local red, remote red, and HTTP 404 fallback") {
                isRed($0[0]) && isRed($0[1]) && isFallback($0[2])
            }

            result.remoteImageURL = blue
            await waitForColors(in: view, expected: "blue after changing the remote URL") { isBlue($0[1]) }

            result.remoteImageURL = slow
            await waitForServer("started", at: remote)
            result.remoteImageURL = green
            await waitForColors(in: view, expected: "green while the previous request is pending") { isGreen($0[1]) }
            guard await serverResponse(for: remote.appendingPathComponent("release-slow")) == "released" else {
                fail("Could not release the older red request")
            }
            await waitForServer("finished", at: remote)
            for _ in 0..<3 {
                try? await Task.sleep(for: .milliseconds(120))
                let current = colors(in: view)
                guard current.count == 3, isGreen(current[1]) else {
                    fail("The older red response replaced the newer green avatar")
                }
            }

            result.remoteImageURL = nil
            await waitForColors(in: view, expected: "fallback after clearing the remote URL") { isFallback($0[1]) }
            print("PASS: Avatar renders local and HTTP images, tracks URL changes, and preserves HTTP error and nil fallbacks")
            exit(0)
        }
        application.run()
    }

    private static func colors(in view: NSHostingView<AvatarProbe>) -> [NSColor] {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return [] }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        let y = bitmap.pixelsHigh / 2
        return [68, 120, 172].compactMap { x in
            bitmap.colorAt(x: Int(CGFloat(x) * scale), y: y)?.usingColorSpace(.sRGB)
        }
    }

    private static func waitForColors(
        in view: NSHostingView<AvatarProbe>, expected: String, matches: ([NSColor]) -> Bool
    ) async {
        for _ in 0..<50 {
            try? await Task.sleep(for: .milliseconds(120))
            let current = colors(in: view)
            if current.count == 3 && matches(current) { return }
        }
        fail("Missing expected colors: \(expected)")
    }

    private static func serverResponse(for url: URL) async -> String? {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 1
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return String(bytes: data, encoding: .utf8)
    }

    private static func waitForServer(_ state: String, at url: URL) async {
        for _ in 0..<50 {
            if await serverResponse(for: url.appendingPathComponent("slow-state")) == state { return }
            try? await Task.sleep(for: .milliseconds(120))
        }
        fail("The older red request did not reach server state: \(state)")
    }

    private static func isRed(_ color: NSColor) -> Bool {
        color.redComponent > 0.75 && color.greenComponent < 0.28 && color.blueComponent < 0.4
    }

    private static func isBlue(_ color: NSColor) -> Bool {
        color.redComponent < 0.25 && color.greenComponent < 0.3 && color.blueComponent > 0.75
    }

    private static func isGreen(_ color: NSColor) -> Bool {
        color.redComponent < 0.25 && color.greenComponent > 0.75 && color.blueComponent < 0.3
    }

    private static func isFallback(_ color: NSColor) -> Bool {
        (0.93..<0.99).contains(color.redComponent)
            && abs(color.redComponent - color.greenComponent) < 0.02
            && abs(color.redComponent - color.blueComponent) < 0.02
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL: \(message)")
        exit(1)
    }
}
