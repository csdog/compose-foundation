import AppKit
import ScreenCaptureKit
import SwiftUI

@MainActor
private final class SkeletonAuditState: ObservableObject {
    @Published var shown = false
    var reduceMotion: Bool?
    var appearedAt: ContinuousClock.Instant?
}

private struct SkeletonMotionFixture: View {
    @ObservedObject var state: SkeletonAuditState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        var palette = Theme(preset: .nova).light
        palette.muted = .black
        return ZStack {
            Color.white
            if state.shown {
                Skeleton()
                    .frame(width: 80, height: 32)
                    .onAppear {
                        state.reduceMotion = reduceMotion
                        state.appearedAt = .now
                    }
                    .onDisappear { state.appearedAt = nil }
            }
        }
        .shadcnTheme(Theme(preset: .nova, light: palette))
        .environment(\.colorScheme, .light)
        .frame(width: 160, height: 88)
    }
}

private final class SkeletonAuditWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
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

    private struct Sample {
        let requestedAt: Duration
        let completedAt: Duration
        let red: CGFloat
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
        let window = SkeletonAuditWindow(contentRect: NSRect(x: 0, y: 0, width: 160, height: 88),
                                         styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        window.center()
        app.activate()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            do {
                let available = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let ownWindow = available.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else {
                    fail("Could not find the audit window")
                }
                host.layoutSubtreeIfNeeded()
                guard ownWindow.frame.size == host.bounds.size, window.frame.size == host.bounds.size else {
                    fail("Capture must cover the hosted content exactly: capture \(ownWindow.frame), host \(host.bounds)")
                }
                print("TRACE: Screenshot and hosted content share a \(host.bounds.size) canvas")
                let filter = SCContentFilter(desktopIndependentWindow: ownWindow)
                let configuration = SCStreamConfiguration()
                configuration.width = Int(ownWindow.frame.width)
                configuration.height = Int(ownWindow.frame.height)
                configuration.ignoreShadowsSingleWindow = true
                let blank = try await capture(filter, configuration)
                guard blank.redOverWhite > 0.98 else {
                    fail("The center of the hosted content must be white before showing the Skeleton: \(blank)")
                }

                for stage in ["initial", "reappeared"] {
                    state.shown = true
                    try await Task.sleep(for: .milliseconds(100))
                    guard NSWorkspace.shared.accessibilityDisplayShouldReduceMotion == reduced,
                          state.reduceMotion == reduced else {
                        fail("AppKit and SwiftUI must both read the expected system Reduce Motion value")
                    }
                    try await verifyVisible(filter, configuration, state: state, reduced: reduced, stage: stage)
                    state.shown = false
                    try await Task.sleep(for: .milliseconds(120))
                    let blank = try await capture(filter, configuration)
                    guard state.appearedAt == nil, blank.redOverWhite > 0.98 else {
                        fail("Removing the Skeleton must leave a blank frame: \(blank)")
                    }
                }
            } catch {
                fail("Skeleton window capture failed: \(error)")
            }
            print("PASS: Nova Skeleton motion and visibility in \(CommandLine.arguments[1]) mode")
            exit(0)
        }
        app.run()
    }

    private static func verifyVisible(
        _ filter: SCContentFilter, _ configuration: SCStreamConfiguration,
        state: SkeletonAuditState, reduced: Bool, stage: String
    ) async throws {
        guard let start = state.appearedAt else { fail("Skeleton did not appear during \(stage)") }
        if reduced {
            let first = try await capture(filter, configuration)
            try await Task.sleep(for: .milliseconds(930))
            let last = try await capture(filter, configuration)
            guard first.redOverWhite < 0.03, last.redOverWhite < 0.03 else {
                fail("A visible Skeleton should remain at full opacity with Reduce Motion: \(first) → \(last)")
            }
            return
        }
        let clock = ContinuousClock()
        var samples: [Sample] = []
        for millisecond in stride(from: 100, through: 4_150, by: 65) {
            try await clock.sleep(until: start.advanced(by: .milliseconds(millisecond)))
            let requestedAt = start.duration(to: clock.now)
            let pixel = try await capture(filter, configuration)
            samples.append(Sample(requestedAt: requestedAt, completedAt: start.duration(to: clock.now),
                                  red: pixel.redOverWhite))
        }
        for cycle in 0..<2 {
            let offset = cycle * 2_000
            let trough = Duration.milliseconds(offset + 850) ... .milliseconds(offset + 1_150)
            let end = Duration.milliseconds(offset + 1_850) ... .milliseconds(offset + 2_150)
            let troughSamples = samples.filter { trough.contains($0.requestedAt) }
            let endSamples = samples.filter { end.contains($0.requestedAt) }
            let dimmest = troughSamples.map(\.red).max()
            let fullest = endSamples.map(\.red).min()
            print("TRACE: Skeleton \(stage) cycle \(cycle + 1) capture request → response (red)")
            for (phase, phaseSamples) in [("trough", troughSamples), ("end", endSamples)] {
                let timings = phaseSamples.map { "\($0.requestedAt) → \($0.completedAt) (\($0.red))" }
                print("TRACE: \(phase) has \(phaseSamples.count) samples: \(timings.joined(separator: ", "))")
            }
            guard let dimmest, let fullest, (0.35...0.65).contains(dimmest), fullest < 0.1 else {
                fail("Skeleton did not dim and recover in cycle \(cycle + 1) during \(stage): \(String(describing: dimmest)) → \(String(describing: fullest))")
            }
            print("PASS: Skeleton cycle \(cycle + 1) during \(stage), sampled \(dimmest) → \(fullest)")
        }
    }

    private static func capture(
        _ filter: SCContentFilter, _ configuration: SCStreamConfiguration
    ) async throws -> Pixel {
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        let bitmap = NSBitmapImageRep(cgImage: image)
        let x = bitmap.pixelsWide / 2
        guard let color = bitmap.colorAt(x: x, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB) else {
            fail("Could not sample the Skeleton frame")
        }
        return Pixel(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent,
                     alpha: color.alphaComponent)
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL: \(message)")
        exit(1)
    }
}
