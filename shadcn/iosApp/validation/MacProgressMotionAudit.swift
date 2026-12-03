import AppKit
import ScreenCaptureKit
import SwiftUI

private final class ProgressAuditWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
private final class ProgressMotionState: ObservableObject {
    @Published var value = 0.25
    @Published var direction: LayoutDirection = .leftToRight
    var reduceMotion: Bool?
}

private struct ProgressMotionFixture: View {
    @ObservedObject var state: ProgressMotionState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        var palette = Theme(preset: .nova).light
        palette.primary = .black
        palette.secondary = .red
        palette.muted = Color(red: 1, green: 0.75, blue: 0.25)

        return Shadcn.Progress(value: state.value)
            .frame(width: 200)
            .shadcnTheme(Theme(preset: .nova, light: palette))
            .environment(\.layoutDirection, state.direction)
            .environment(\.colorScheme, .light)
            .frame(width: 200, height: 48)
            .background(Color.white)
            .onAppear { state.reduceMotion = reduceMotion }
    }
}

@main @MainActor
enum MacProgressMotionAudit {
    static func main() {
        guard CommandLine.arguments.count == 2, ["normal", "reduced"].contains(CommandLine.arguments[1]) else {
            fail("Pass the expected system mode: normal or reduced")
        }
        let reduced = CommandLine.arguments[1] == "reduced"
        let state = ProgressMotionState()
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let host = NSHostingView(rootView: ProgressMotionFixture(state: state))
        let window = ProgressAuditWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 48),
                                         styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        window.center()
        app.activate()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(160))
            guard window.isKeyWindow else {
                fail("The Progress audit window must be active before motion sampling")
            }
            guard NSWorkspace.shared.accessibilityDisplayShouldReduceMotion == reduced,
                  state.reduceMotion == reduced else {
                fail("AppKit and SwiftUI must both read the expected system Reduce Motion value")
            }
            let content = await windowCapture(window, host: host)
            for direction in [LayoutDirection.leftToRight, .rightToLeft] {
                state.direction = direction
                state.value = 0.25
                try? await Task.sleep(for: .milliseconds(220))
                let initial = await fill(content, direction: direction)
                let increasingAt = ContinuousClock.now
                state.value = 0.75
                let increase = await sampleWidths(content, direction: direction, since: increasingAt)
                print("Progress increase \(direction): \(increase)")
                let increaseWidths = increase.map { $0.width }
                guard abs(initial - 50) < 4, let final = increaseWidths.last, abs(final - 150) < 4 else {
                    fail("The progress fill must grow from 25% to 75% in \(direction): \(increase)")
                }
                if reduced {
                    guard increaseWidths.dropFirst(2).allSatisfy({ abs($0 - final) < 4 }) else {
                        fail("Reduce Motion left animated progress frames in \(direction): \(increase)")
                    }
                } else {
                    guard increaseWidths.contains(where: { (60...140).contains($0) }),
                          zip(increaseWidths, increaseWidths.dropFirst()).allSatisfy({ $1 >= $0 - 3 }),
                          let settled = increase.first(where: { abs($0.width - 150) < 4 }),
                          (.milliseconds(80)...(.milliseconds(200))).contains(settled.elapsed) else {
                        fail("Progress must rise continuously and settle near the Nova duration in \(direction): \(increase)")
                    }
                    state.value = 0.25
                    try? await Task.sleep(for: .milliseconds(220))
                    let interruptible: ClosedRange<CGFloat> = 65...130
                    let interruptionTimeout = 200
                    let risingAgainAt = ContinuousClock.now
                    state.value = 0.75
                    let interruptionSamples = await sampleWidths(
                        content, direction: direction, since: risingAgainAt, through: interruptionTimeout,
                        stopWhen: { interruptible.contains($0) }
                    )
                    let reversingAt = ContinuousClock.now
                    guard let interruption = interruptionSamples.last, interruptible.contains(interruption.width),
                          risingAgainAt.duration(to: reversingAt) <= .milliseconds(interruptionTimeout) else {
                        fail("Progress did not present an interruptible width in \(direction): \(interruptionSamples)")
                    }
                    let before = interruption.width
                    state.value = 0.25
                    let reversal = await sampleWidths(content, direction: direction, since: reversingAt)
                    print("Progress reversal \(direction) at width \(before) after \(interruption.elapsed): \(reversal)")
                    let reversalWidths = reversal.map { $0.width }
                    guard let first = reversalWidths.first, abs(first - before) < 30,
                          reversalWidths.dropFirst().contains(where: { $0 > 54 && $0 < first - 4 }),
                          zip(reversalWidths.dropFirst(), reversalWidths.dropFirst(2)).allSatisfy({ $1 <= $0 + 3 }),
                          let end = reversalWidths.last, abs(end - 50) < 4 else {
                        fail("Progress must reverse from the presented width in \(direction): \(before) → \(reversal)")
                    }
                }
            }
            print("PASS: Nova Progress width, LTR and RTL anchoring, and \(CommandLine.arguments[1]) motion")
            exit(0)
        }
        app.run()
    }

    private static func sampleWidths(
        _ capture: WindowCapture, direction: LayoutDirection, since start: ContinuousClock.Instant,
        through duration: Int = 240, stopWhen: (CGFloat) -> Bool = { _ in false }
    ) async -> [(elapsed: Duration, width: CGFloat)] {
        var samples: [(elapsed: Duration, width: CGFloat)] = []
        let clock = ContinuousClock()
        for millisecond in stride(from: 16, through: duration, by: 16) {
            try? await clock.sleep(until: start.advanced(by: .milliseconds(millisecond)))
            let width = await fill(capture, direction: direction)
            samples.append((start.duration(to: clock.now), width))
            if stopWhen(width) { break }
        }
        return samples
    }

    private struct WindowCapture {
        let filter: SCContentFilter
        let configuration: SCStreamConfiguration
        let width: CGFloat
    }

    private static func windowCapture(_ window: NSWindow, host: NSView) async -> WindowCapture {
        host.layoutSubtreeIfNeeded()
        do {
            let available = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let ownWindow = available.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }),
                  ownWindow.frame.size == host.bounds.size, window.frame.size == host.bounds.size else {
                fail("Progress capture must cover the hosted content exactly")
            }
            let configuration = SCStreamConfiguration()
            configuration.width = Int(ownWindow.frame.width)
            configuration.height = Int(ownWindow.frame.height)
            configuration.ignoreShadowsSingleWindow = true
            return WindowCapture(filter: SCContentFilter(desktopIndependentWindow: ownWindow),
                                 configuration: configuration, width: host.bounds.width)
        } catch {
            fail("Progress window selection failed: \(error)")
        }
    }

    private static func fill(_ capture: WindowCapture, direction: LayoutDirection) async -> CGFloat {
        let bitmap: NSBitmapImageRep
        do {
            let image = try await SCScreenshotManager.captureImage(contentFilter: capture.filter,
                                                                   configuration: capture.configuration)
            bitmap = NSBitmapImageRep(cgImage: image)
        } catch {
            fail("Progress window capture failed: \(error)")
        }
        let y = bitmap.pixelsHigh / 2
        let trailingOffset = bitmap.pixelsWide / 8
        let trailingSample = direction == .leftToRight ? bitmap.pixelsWide - 1 - trailingOffset : trailingOffset
        guard let track = bitmap.colorAt(x: trailingSample, y: y)?.usingColorSpace(.sRGB),
              track.redComponent > 0.9,
              abs(track.greenComponent - 0.75) < 0.12,
              abs(track.blueComponent - 0.25) < 0.12 else {
            fail("The uncovered Nova track must use the custom muted token")
        }
        let covered = (0..<bitmap.pixelsWide).filter { x in
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
            return color.redComponent < 0.3
        }
        guard let first = covered.first, let last = covered.last else { fail("No Progress fill was drawn") }
        let scale = CGFloat(bitmap.pixelsWide) / capture.width
        let leadingInset = direction == .leftToRight ? first : bitmap.pixelsWide - 1 - last
        guard CGFloat(leadingInset) / scale < 4 else { fail("Progress is not pinned to the leading edge") }
        return CGFloat(last - first + 1) / scale
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL: \(message)")
        exit(1)
    }
}
