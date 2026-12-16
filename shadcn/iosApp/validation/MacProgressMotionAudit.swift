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
}

@MainActor
private final class ProgressMotionState: ObservableObject {
    @Published var value = 0.25
    @Published var direction: LayoutDirection = .leftToRight
    @Published var usesStockCurve = false
    var reduceMotion: Bool?
}

private struct ProgressMotionFixture: View {
    @ObservedObject var state: ProgressMotionState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let control: Bool

    var body: some View {
        var palette = Theme(preset: .nova).light
        palette.primary = .black
        palette.secondary = .red
        palette.muted = Color(red: 1, green: 0.75, blue: 0.25)

        return Group {
            if control || state.usesStockCurve {
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.muted)
                    Rectangle().fill(palette.primary)
                        .frame(width: 200 * state.value)
                        .background(ProgressWidthProbe())
                }
                .frame(height: 4)
                .clipShape(Capsule())
                .animation(
                    control ? .linear(duration: 0.5) : .timingCurve(0.4, 0, 0.2, 1, duration: 0.15),
                    value: state.value
                )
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
    }
}

@main @MainActor
enum MacProgressMotionAudit {
    static func main() {
        guard CommandLine.arguments.count == 2, ["normal", "reduced", "control"].contains(CommandLine.arguments[1]) else {
            fail("Pass normal, reduced or control")
        }
        let reduced = CommandLine.arguments[1] == "reduced"
        let control = CommandLine.arguments[1] == "control"
        let state = ProgressMotionState()
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let host = NSHostingView(rootView: ProgressMotionFixture(state: state, control: control))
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
            if control {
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
                    guard let product = await captureReversal(state) else {
                        fail("Progress did not present an interruptible width in \(direction)")
                    }
                    state.usesStockCurve = true
                    state.value = 0.25
                    try? await Task.sleep(for: .milliseconds(220))
                    guard let stockInitial = ProgressWidthProbe.presentedWidth() else {
                        fail("The stock SwiftUI curve did not mount a presentation layer")
                    }
                    let stockStart = ContinuousClock.now
                    state.value = 0.75
                    let stockRise = await sampleWidths(since: stockStart)
                    guard qualifyingStockRise(stockRise, from: stockInitial) else {
                        fail("The stock SwiftUI curve did not expose intermediate rising widths")
                    }
                    guard let stock = await matchingStockReversal(state, at: product.before) else {
                        fail("The stock SwiftUI reversal did not start near \(product.before) pt in \(direction)")
                    }
                    print("Progress stock reversal \(direction) at width \(stock.before): \(stock.samples)")
                    print("Progress reversal \(direction) at width \(product.before): \(product.samples)")
                    if let problem = reversalFailure(stock) {
                        fail("Stock SwiftUI reversal in \(direction): \(problem)")
                    }
                    if let problem = reversalFailure(product) {
                        fail("Progress reversal in \(direction): \(problem)")
                    }
                    if let problem = jumpFailure(product, reference: stock) {
                        fail("Progress reversal in \(direction): \(problem)")
                    }
                    state.usesStockCurve = false
                }
            }
            print("PASS: Nova Progress width, LTR and RTL anchoring, and \(CommandLine.arguments[1]) motion")
            exit(0)
        }
        app.run()
    }

    private typealias WidthSample = (elapsed: Duration, width: CGFloat)

    private struct Reversal {
        let before: CGFloat
        let samples: [WidthSample]

        var peak: CGFloat { max(before, samples.map(\.width).max() ?? before) }
    }

    private static func captureReversal(
        _ state: ProgressMotionState, at target: CGFloat? = nil
    ) async -> Reversal? {
        state.value = 0.25
        try? await Task.sleep(for: .milliseconds(220))
        let interruptible: ClosedRange<CGFloat> = 65...130
        let match = target.map { ($0 - 4)...($0 + 4) } ?? interruptible
        let risingAt = ContinuousClock.now
        state.value = 0.75
        let rising = await sampleWidths(since: risingAt, through: 200, stopWhen: { width in
            match.contains(width) || width > match.upperBound
        })
        let reversingAt = ContinuousClock.now
        guard let interruption = rising.last, match.contains(interruption.width),
              risingAt.duration(to: reversingAt) <= .milliseconds(200) else {
            print("Progress missed the eligible interruption range \(match): \(rising)")
            return nil
        }
        state.value = 0.25
        return Reversal(before: interruption.width, samples: await sampleWidths(since: reversingAt))
    }

    private static func matchingStockReversal(_ state: ProgressMotionState, at width: CGFloat) async -> Reversal? {
        var lastIncompleteReversal: Reversal?
        for _ in 0..<4 {
            guard let reversal = await captureReversal(state, at: width) else { continue }
            if !missedTurnSample(reversal.samples, startingAt: reversal.before) { return reversal }
            lastIncompleteReversal = reversal
            print("Retrying the stock reversal after a sampling gap around the turn")
        }
        return lastIncompleteReversal
    }

    private static func missedTurnSample(_ samples: [WidthSample], startingAt width: CGFloat) -> Bool {
        let deadline = Duration.milliseconds(80)
        var previous: WidthSample = (.zero, width)
        var peak = width
        for sample in samples {
            if sample.width < peak - 3 {
                return previous.elapsed <= deadline && sample.elapsed > deadline
                    && sample.elapsed - previous.elapsed > .milliseconds(32)
            }
            peak = max(peak, sample.width)
            previous = sample
        }
        return false
    }

    private static func qualifyingStockRise(_ samples: [WidthSample], from initial: CGFloat) -> Bool {
        guard let last = samples.last, abs(initial - 50) < 4, abs(last.width - 150) < 4 else { return false }
        let steps = zip(samples, samples.dropFirst()).map { previous, next in next.width - previous.width }
        return steps.allSatisfy { $0 >= -3 } && steps.filter { $0 > 3 }.count >= 3
    }

    private static func jumpFailure(_ product: Reversal, reference stock: Reversal) -> String? {
        guard let first = product.samples.first, first.width > product.before - 30 else {
            return "the first reversal frame fell abruptly from the presented width"
        }
        // Compare the forward excursion from the sampled starting width, independent of a one-frame phase shift.
        let upperWidth = stock.peak + max(0, product.before - stock.before) + 4
        guard product.peak <= upperWidth else {
            return "the presented width peaked at \(product.peak) pt, above the stock allowance of \(upperWidth) pt"
        }
        return nil
    }

    private static func reversalFailure(_ reversal: Reversal) -> String? {
        let samples = reversal.samples
        let target: CGFloat = 50
        let abandonedTarget: CGFloat = 150
        let endpointTolerance: CGFloat = 4
        let directionTolerance: CGFloat = 3
        guard let first = samples.first, let last = samples.last, first.elapsed > .zero,
              zip(samples, samples.dropFirst()).allSatisfy({ $0.elapsed < $1.elapsed }),
              samples.allSatisfy({ $0.width.isFinite && $0.width >= target - endpointTolerance
                  && $0.width < abandonedTarget - endpointTolerance }) else {
            return "invalid samples or a flash at the abandoned target"
        }
        var peak = reversal.before
        guard let turn = samples.firstIndex(where: { sample in
            if sample.width < peak - directionTolerance { return true }
            peak = max(peak, sample.width)
            return false
        }), samples[turn].elapsed <= .milliseconds(80) else {
            return "the presented width did not start falling within 80 ms"
        }
        var lowest = peak
        for sample in samples[turn...] {
            guard sample.width <= lowest + directionTolerance else { return "the width rebounded after the turn" }
            lowest = min(lowest, sample.width)
        }
        guard samples[turn...].contains(where: { $0.width > target + endpointTolerance
            && $0.width < peak - endpointTolerance }) else {
            return "no intermediate falling width was observed"
        }
        guard let lastUnsettled = samples.lastIndex(where: { abs($0.width - target) >= endpointTolerance }),
              lastUnsettled + 1 < samples.endIndex, samples[lastUnsettled + 1].elapsed <= .milliseconds(200),
              last.elapsed >= .milliseconds(230) else {
            return "the width did not settle within 200 ms and stay there through the observation tail"
        }
        return nil
    }

    private static func sampleWidths(
        since start: ContinuousClock.Instant,
        through duration: Int = 240, stopWhen: (CGFloat) -> Bool = { _ in false }
    ) async -> [WidthSample] {
        var samples: [WidthSample] = []
        let clock = ContinuousClock()
        for millisecond in stride(from: 16, through: duration, by: 16) {
            try? await clock.sleep(until: start.advanced(by: .milliseconds(millisecond)))
            let elapsed = start.duration(to: clock.now)
            guard let width = ProgressWidthProbe.presentedWidth() else {
                fail("The native Progress probe has no onscreen presentation layer")
            }
            samples.append((elapsed, width))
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
