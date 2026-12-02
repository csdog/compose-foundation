import AppKit
import ScreenCaptureKit
import SwiftUI

@MainActor
private final class SkeletonAuditState: ObservableObject {
    @Published var shown = true
    var reduceMotion: Bool?
    var appearedAt: ContinuousClock.Instant?
}

private struct SkeletonMotionFixture: View {
    @ObservedObject var state: SkeletonAuditState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        var palette = FoundationTheme(preset: .nova).light
        palette.muted = .black
        return ZStack {
            Color.white
            HStack {
                Color.black.opacity(0.5).frame(width: 16, height: 16)
                Spacer()
            }
            .padding(.leading, 8)
            if state.shown {
                FoundationSkeleton()
                    .frame(width: 80, height: 32)
                    .onAppear {
                        state.reduceMotion = reduceMotion
                        state.appearedAt = .now
                    }
                    .onDisappear { state.appearedAt = nil }
            }
        }
        .foundationTheme(FoundationTheme(preset: .nova, light: palette))
        .environment(\.colorScheme, .light)
        .frame(width: 160, height: 88)
    }
}

@main @MainActor
enum MacSkeletonMotionAudit {
    private struct Pixel {
        let red: CGFloat
        let green: CGFloat
        let blue: CGFloat
        let alpha: CGFloat

        var redOverWhite: CGFloat { red * alpha + (1 - alpha) }
    }

    static func main() {
        guard CommandLine.arguments.count == 2, ["normal", "reduced"].contains(CommandLine.arguments[1]) else {
            fail("Pass the expected system mode: normal or reduced")
        }
        let reduced = CommandLine.arguments[1] == "reduced"
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let state = SkeletonAuditState()
        let host = NSHostingView(rootView: SkeletonMotionFixture(state: state))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 160, height: 88),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = host
        window.center()
        app.activate()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            guard NSWorkspace.shared.accessibilityDisplayShouldReduceMotion == reduced,
                  state.reduceMotion == reduced else {
                fail("AppKit and SwiftUI must both read the expected system Reduce Motion value")
            }
            let control = pixel(bitmap(host), horizontalFraction: 0.1)
            print("Skeleton static opacity control: \(control)")
            guard (0.35...0.85).contains(control.redOverWhite) else {
                fail("Cache must distinguish a static half-opacity control from black and white")
            }
            await verifyVisible(host, window: window, state: state, reduced: reduced, stage: "initial")
            state.shown = false
            try? await Task.sleep(for: .milliseconds(120))
            guard state.appearedAt == nil, red(host) > 0.98 else {
                fail("Removing the Skeleton must leave a blank frame")
            }
            state.shown = true
            try? await Task.sleep(for: .milliseconds(100))
            await verifyVisible(host, window: window, state: state, reduced: reduced, stage: "reappeared")
            print("PASS: Nova Skeleton motion and visibility in \(CommandLine.arguments[1]) mode")
            exit(0)
        }
        app.run()
    }

    private static func verifyVisible(
        _ host: NSView, window: NSWindow, state: SkeletonAuditState, reduced: Bool, stage: String
    ) async {
        guard let start = state.appearedAt else { fail("Skeleton did not appear during \(stage)") }
        if reduced {
            let first = red(host)
            try? await Task.sleep(for: .milliseconds(930))
            guard first < 0.03, red(host) < 0.03 else {
                fail("A visible Skeleton should remain at full opacity with Reduce Motion")
            }
            return
        }
        let clock = ContinuousClock()
        var samples: [(elapsed: Duration, pixel: Pixel)] = []
        for millisecond in stride(from: 100, through: 4_100, by: 65) {
            try? await clock.sleep(until: start.advanced(by: .milliseconds(millisecond)))
            let elapsed = start.duration(to: clock.now)
            samples.append((elapsed, pixel(bitmap(host))))
        }
        for cycle in 0..<2 {
            let offset = cycle * 2_000
            let trough = Duration.milliseconds(offset + 900) ... .milliseconds(offset + 1_100)
            let end = Duration.milliseconds(offset + 1_900) ... .milliseconds(offset + 2_100)
            guard samples.contains(where: { trough.contains($0.elapsed) && (0.25...0.85).contains($0.pixel.redOverWhite) }),
                  samples.contains(where: { end.contains($0.elapsed) && $0.pixel.redOverWhite < 0.1 }) else {
                await traceWindow(window, start: start)
                fail("Skeleton did not dim and recover in cycle \(cycle + 1) during \(stage): \(samples)")
            }
        }
    }

    private static func red(_ host: NSView) -> CGFloat {
        pixel(bitmap(host)).redOverWhite
    }

    private static func bitmap(_ host: NSView) -> NSBitmapImageRep {
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            fail("Could not capture the Skeleton host")
        }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return bitmap
    }

    private static func pixel(_ bitmap: NSBitmapImageRep, horizontalFraction: CGFloat = 0.5) -> Pixel {
        let x = Int(CGFloat(bitmap.pixelsWide) * horizontalFraction)
        guard let color = bitmap.colorAt(x: x, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB) else {
            fail("Could not sample the Skeleton frame")
        }
        return Pixel(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent,
                     alpha: color.alphaComponent)
    }

    private static func traceWindow(_ window: NSWindow, start: ContinuousClock.Instant) async {
        do {
            let available = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let ownWindow = available.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else {
                print("Skeleton window capture could not find the audit window")
                return
            }
            let filter = SCContentFilter(desktopIndependentWindow: ownWindow)
            let configuration = SCStreamConfiguration()
            configuration.width = Int(ownWindow.frame.width)
            configuration.height = Int(ownWindow.frame.height)
            configuration.ignoreShadowsSingleWindow = true
            let clock = ContinuousClock()
            for _ in 0..<12 {
                let begin = clock.now
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
                let frame = NSBitmapImageRep(cgImage: image)
                print("Skeleton window sample \(start.duration(to: begin)): \(pixel(frame))")
                try? await clock.sleep(until: begin + .milliseconds(180))
            }
        } catch {
            print("Skeleton window capture unavailable: \(error)")
        }
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL: \(message)")
        exit(1)
    }
}
