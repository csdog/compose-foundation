import AppKit
import SwiftUI

@MainActor
struct ProgressWidthProbe: NSViewRepresentable {
    private static weak var mountedView: NSView?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        Self.mountedView = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    static func presentedWidth() -> CGFloat? {
        guard let view = mountedView, view.window != nil,
              let layer = view.layer?.presentation() else { return nil }
        return layer.convert(layer.bounds, to: nil).width
    }

    static func modelWidth() -> CGFloat? {
        guard let view = mountedView, view.window != nil, let layer = view.layer else { return nil }
        return layer.convert(layer.bounds, to: nil).width
    }
}

@MainActor
private final class ProgressMotionState: ObservableObject {
    @Published var value = 0.25
    @Published var direction: LayoutDirection = .leftToRight
    var reduceMotion: Bool?
    var traceStart: ContinuousClock.Instant?
    var trace: [(event: String, elapsed: Duration, target: Double, model: CGFloat?, presented: CGFloat?)] = []

    func record(_ event: String, presented: CGFloat? = nil) {
        guard let traceStart else { return }
        trace.append((event, traceStart.duration(to: .now), value, ProgressWidthProbe.modelWidth(),
                      presented ?? ProgressWidthProbe.presentedWidth()))
    }
}

private struct ProgressMotionFixture: View {
    @ObservedObject var state: ProgressMotionState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let control: Bool
    let matchesNovaCurve: Bool

    var body: some View {
        var palette = Theme(preset: .nova).light
        palette.primary = .black
        palette.secondary = .red
        palette.muted = Color(red: 1, green: 0.75, blue: 0.25)

        return Group {
            if control {
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.muted)
                    Rectangle().fill(palette.primary)
                        .frame(width: 200 * state.value)
                        .background(ProgressWidthProbe())
                }
                .frame(height: 4)
                .clipShape(Capsule())
                .animation(matchesNovaCurve ? .timingCurve(0.4, 0, 0.2, 1, duration: 0.15) : .linear(duration: 0.5),
                           value: state.value)
            } else {
                Shadcn.Progress(value: state.value)
                    .shadcnTheme(Theme(preset: .nova, light: palette))
            }
        }
        .frame(width: 200)
        .environment(\.layoutDirection, state.direction)
        .environment(\.colorScheme, .light)
        .frame(width: 200, height: 48)
        .background(Color.white)
        .onAppear { state.reduceMotion = reduceMotion }
        .onChange(of: state.value) { _, _ in state.record("SwiftUI observed value") }
    }
}

@main @MainActor
enum MacProgressMotionAudit {
    static func main() {
        guard CommandLine.arguments.count == 2,
              ["normal", "reduced", "control", "normal-trace", "control-trace"].contains(CommandLine.arguments[1]) else {
            fail("Pass normal, reduced, control, normal-trace or control-trace")
        }
        let mode = CommandLine.arguments[1]
        let reduced = mode == "reduced"
        let control = mode == "control" || mode == "control-trace"
        let traceReversal = mode.hasSuffix("-trace")
        let state = ProgressMotionState()
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let host = NSHostingView(rootView: ProgressMotionFixture(state: state, control: control,
                                                               matchesNovaCurve: mode == "control-trace"))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 48),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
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
            if mode == "control" {
                let initial = fill(host, direction: .leftToRight)
                let start = ContinuousClock.now
                state.value = 0.75
                let samples = await sampleWidths(since: start, through: 640)
                print("Control width samples: \(samples)")
                let intermediate = Set(samples.map(\.width).filter { (60...140).contains($0) })
                guard abs(initial - 50) < 4, let final = samples.last, abs(final.width - 150) < 4,
                      intermediate.count >= 4 else {
                    fail("The presentation layer did not show intermediate widths in the plain SwiftUI animation")
                }
                print("PASS: The presentation layer showed the plain SwiftUI width animation")
                exit(0)
            }
            for direction in [LayoutDirection.leftToRight, .rightToLeft] {
                state.direction = direction
                state.value = 0.25
                try? await Task.sleep(for: .milliseconds(220))
                let initial = fill(host, direction: direction)
                let increasingAt = ContinuousClock.now
                state.value = 0.75
                let increase = await sampleWidths(since: increasingAt)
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
                    if traceReversal {
                        state.trace.removeAll(keepingCapacity: true)
                        state.traceStart = risingAgainAt
                    }
                    state.value = 0.75
                    state.record("published increase")
                    let interruptionSamples = await sampleWidths(
                        since: risingAgainAt, through: interruptionTimeout,
                        trace: traceReversal ? state : nil,
                        stopWhen: { interruptible.contains($0) }
                    )
                    let reversingAt = ContinuousClock.now
                    guard let interruption = interruptionSamples.last, interruptible.contains(interruption.width),
                          risingAgainAt.duration(to: reversingAt) <= .milliseconds(interruptionTimeout) else {
                        fail("Progress did not present an interruptible width in \(direction): \(interruptionSamples)")
                    }
                    let before = interruption.width
                    state.value = 0.25
                    state.record("published reversal")
                    let reversal = await sampleWidths(since: reversingAt, trace: traceReversal ? state : nil)
                    print("Progress reversal \(direction) at width \(before) after \(interruption.elapsed): \(reversal)")
                    if traceReversal {
                        state.traceStart = nil
                        for entry in state.trace {
                            print("Progress trace \(mode) \(direction): \(entry)")
                        }
                    }
                    let reversalWidths = reversal.map { $0.width }
                    guard let first = reversalWidths.first, abs(first - before) < 30,
                          reversalWidths.dropFirst().contains(where: { $0 > 54 && $0 < first - 4 }),
                          zip(reversalWidths.dropFirst(), reversalWidths.dropFirst(2)).allSatisfy({ $1 <= $0 + 3 }),
                          let end = reversalWidths.last, abs(end - 50) < 4 else {
                        fail("Progress must reverse from the presented width in \(direction): \(before) → \(reversal)")
                    }
                }
            }
            if mode == "control-trace" {
                print("PASS: Plain SwiftUI timing-curve control reversed from its presented width")
            } else {
                print("PASS: Nova Progress width, LTR and RTL anchoring, and \(mode) motion")
            }
            exit(0)
        }
        app.run()
    }

    private static func sampleWidths(
        since start: ContinuousClock.Instant,
        through duration: Int = 240, trace: ProgressMotionState? = nil, stopWhen: (CGFloat) -> Bool = { _ in false }
    ) async -> [(elapsed: Duration, width: CGFloat)] {
        var samples: [(elapsed: Duration, width: CGFloat)] = []
        let clock = ContinuousClock()
        for millisecond in stride(from: 16, through: duration, by: 16) {
            try? await clock.sleep(until: start.advanced(by: .milliseconds(millisecond)))
            let elapsed = start.duration(to: clock.now)
            guard let width = ProgressWidthProbe.presentedWidth() else {
                fail("The native Progress probe has no onscreen presentation layer")
            }
            samples.append((elapsed, width))
            trace?.record("sample", presented: width)
            if stopWhen(width) { break }
        }
        return samples
    }

    private static func fill(_ host: NSView, direction: LayoutDirection) -> CGFloat {
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            fail("Could not capture the Progress host")
        }
        host.cacheDisplay(in: host.bounds, to: bitmap)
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
        let scale = CGFloat(bitmap.pixelsWide) / host.bounds.width
        let leadingInset = direction == .leftToRight ? first : bitmap.pixelsWide - 1 - last
        guard CGFloat(leadingInset) / scale < 4 else { fail("Progress is not pinned to the leading edge") }
        return CGFloat(last - first + 1) / scale
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL: \(message)")
        exit(1)
    }
}
