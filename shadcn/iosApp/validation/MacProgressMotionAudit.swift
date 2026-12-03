import AppKit
import CoreMedia
import CoreVideo
import Darwin
import ScreenCaptureKit
import SwiftUI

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

private final class ProgressAuditWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private struct ProgressDisplayFrame: Sendable {
    let tick: UInt64
    let row: [UInt8]?
}

private final class ProgressStreamOutput: NSObject, SCStreamOutput {
    let receive: @Sendable (ProgressDisplayFrame) -> Void

    init(receive: @escaping @Sendable (ProgressDisplayFrame) -> Void) {
        self.receive = receive
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                        as? [[SCStreamFrameInfo: Any]])?.first,
              let tick = info[.displayTime] as? UInt64,
              let status = info[.status] as? Int else { return }
        if status == SCFrameStatus.idle.rawValue {
            receive(.init(tick: tick, row: nil))
            return
        }
        guard status == SCFrameStatus.complete.rawValue || status == SCFrameStatus.started.rawValue,
              let pixels = sample.imageBuffer,
              CVPixelBufferGetPixelFormatType(pixels) == kCVPixelFormatType_32BGRA,
              CVPixelBufferGetWidth(pixels) == 200, CVPixelBufferGetHeight(pixels) == 48,
              CVPixelBufferLockBaseAddress(pixels, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixels) else { return }
        let center = base.assumingMemoryBound(to: UInt8.self)
            .advanced(by: CVPixelBufferGetBytesPerRow(pixels) * 24)
        receive(.init(tick: tick, row: Array(UnsafeBufferPointer(start: center, count: 200 * 4))))
    }
}

@MainActor
private final class ProgressWindowCapture {
    private(set) var frames: [ProgressDisplayFrame] = []
    private var stream: SCStream?
    private var output: ProgressStreamOutput?
    private let nanosecondsPerTick: Double

    init() {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        nanosecondsPerTick = Double(timebase.numer) / Double(timebase.denom)
    }

    func start(window: NSWindow, host: NSView) async throws -> Bool {
        let available = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let ownWindow = available.windows.first(where: {
            $0.windowID == CGWindowID(window.windowNumber)
                && $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier
        }), ownWindow.frame.size == host.bounds.size, window.frame.size == host.bounds.size else { return false }
        let configuration = SCStreamConfiguration()
        configuration.width = 200
        configuration.height = 48
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        configuration.ignoreShadowsSingleWindow = true
        let stream = SCStream(contentFilter: SCContentFilter(desktopIndependentWindow: ownWindow),
                              configuration: configuration, delegate: nil)
        let output = ProgressStreamOutput { [weak self] frame in
            Task { @MainActor in self?.frames.append(frame) }
        }
        self.stream = stream
        self.output = output
        try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: DispatchQueue(label: "progress.window"))
        try await stream.startCapture()
        return true
    }

    func elapsed(from start: UInt64, to end: UInt64) -> Duration {
        .nanoseconds(Int64(Double(end - start) * nanosecondsPerTick))
    }
}

@main @MainActor
enum MacProgressMotionAudit {
    private typealias Width = (elapsed: Duration, width: CGFloat)
    private typealias RGB = (red: CGFloat, green: CGFloat, blue: CGFloat)

    private struct MotionStart {
        let clock = ContinuousClock.now
        let tick = mach_absolute_time()
    }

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
            try? await Task.sleep(for: .milliseconds(160))
            guard NSWorkspace.shared.accessibilityDisplayShouldReduceMotion == reduced,
                  state.reduceMotion == reduced else {
                fail("AppKit and SwiftUI must both read the expected system Reduce Motion value")
            }
            let capture = ProgressWindowCapture()
            host.layoutSubtreeIfNeeded()
            do {
                guard try await capture.start(window: window, host: host) else {
                    blocked("Own-window capture could not find the exact 200 × 48 canvas")
                }
            } catch {
                blocked("Own-window capture setup failed: \(error)")
            }
            let readyBy = ContinuousClock.now.advanced(by: .seconds(2))
            while latestWidth(capture, direction: .leftToRight) == nil {
                guard ContinuousClock.now < readyBy else { blocked("No valid initial compositor frame") }
                try? await Task.sleep(for: .milliseconds(16))
            }
            for direction in [LayoutDirection.leftToRight, .rightToLeft] {
                state.direction = direction
                state.value = 0.25
                try? await Task.sleep(for: .milliseconds(220))
                guard let initial = latestWidth(capture, direction: direction), abs(initial - 50) < 4 else {
                    fail("The visible Progress must begin at 25% in \(direction)")
                }
                let increasingAt = MotionStart()
                state.value = 0.75
                let increase = await sampleWidths(host, capture: capture, direction: direction, since: increasingAt)
                print("Progress increase \(direction): \(increase)")
                let increaseWidths = increase.map { $0.width }
                guard abs(initial - 50) < 4, let final = increaseWidths.last, abs(final - 150) < 4 else {
                    fail("The progress fill must grow from 25% to 75% in \(direction): \(increase)")
                }
                if reduced {
                    guard let settled = increase.first(where: { abs($0.width - final) < 4 }),
                          settled.elapsed <= .milliseconds(48),
                          increase.filter({ $0.elapsed >= .milliseconds(48) }).allSatisfy({ abs($0.width - final) < 4 }) else {
                        fail("Reduce Motion left animated progress frames in \(direction): \(increase)")
                    }
                } else {
                    if !increaseWidths.contains(where: { (60...140).contains($0) }),
                       let arrived = increase.first(where: { abs($0.width - 150) < 4 }) {
                        requireCadence(capture, since: increasingAt, through: arrived.elapsed)
                    }
                    guard increaseWidths.contains(where: { (60...140).contains($0) }),
                          zip(increaseWidths, increaseWidths.dropFirst()).allSatisfy({ $1 >= $0 - 3 }),
                          let settled = increase.first(where: { abs($0.width - 150) < 4 }),
                          (.milliseconds(80)...(.milliseconds(200))).contains(settled.elapsed) else {
                        fail("Progress must rise continuously and settle near the Nova duration in \(direction): \(increase)")
                    }
                    state.value = 0.25
                    try? await Task.sleep(for: .milliseconds(220))
                    guard let reset = latestWidth(capture, direction: direction), abs(reset - 50) < 4 else {
                        fail("The visible Progress did not reset to 25% before the reversal in \(direction)")
                    }
                    let interruptible: ClosedRange<CGFloat> = 65...130
                    let interruptionTimeout = 200
                    let risingAgainAt = MotionStart()
                    state.value = 0.75
                    let interruptionSamples = await sampleWidths(
                        host, capture: capture, direction: direction, since: risingAgainAt, through: interruptionTimeout,
                        stopWhen: { interruptible.contains($0) }
                    )
                    let reversingAt = MotionStart()
                    guard let interruption = interruptionSamples.last, interruptible.contains(interruption.width),
                          risingAgainAt.clock.duration(to: reversingAt.clock) <= .milliseconds(interruptionTimeout) else {
                        requireCadence(capture, since: risingAgainAt, through: .milliseconds(interruptionTimeout))
                        fail("Progress did not present an interruptible width in \(direction): \(interruptionSamples)")
                    }
                    let before = interruption.width
                    state.value = 0.25
                    let reversal = await sampleWidths(host, capture: capture, direction: direction, since: reversingAt)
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
        _ host: NSView, capture: ProgressWindowCapture, direction: LayoutDirection, since start: MotionStart,
        through duration: Int = 240, stopWhen: (CGFloat) -> Bool = { _ in false }
    ) async -> [Width] {
        var cached: [(elapsed: Duration, width: CGFloat?)] = []
        var interrupted = false
        let clock = ContinuousClock()
        for millisecond in stride(from: 16, through: duration, by: 16) {
            try? await clock.sleep(until: start.clock.advanced(by: .milliseconds(millisecond)))
            let elapsed = start.clock.duration(to: clock.now)
            cached.append((elapsed, cachedWidth(host, direction: direction)))
            if let frame = completeFrames(capture, since: start, through: duration).last,
               let row = frame.row, let width = visibleWidth(row, direction: direction), stopWhen(width) {
                interrupted = true
                break
            }
        }
        if !interrupted {
            // Permit delivery of queued frames, keeping the original sampling window by display time.
            try? await Task.sleep(for: .milliseconds(48))
        }
        print("TRACE: cacheDisplay \(direction): \(cached)")
        let result: [Width] = completeFrames(capture, since: start, through: duration).map { frame in
            guard let row = frame.row, let width = visibleWidth(row, direction: direction) else {
                fail("The visible Nova track failed the custom muted color or leading-edge check in \(direction)")
            }
            return (capture.elapsed(from: start.tick, to: frame.tick), width)
        }
        if result.isEmpty { blocked("No complete compositor frames during the Progress update") }
        return result
    }

    private static func completeFrames(_ capture: ProgressWindowCapture, since start: MotionStart,
                                       through duration: Int) -> [ProgressDisplayFrame] {
        capture.frames.filter { frame in
            frame.row != nil && frame.tick >= start.tick
                && capture.elapsed(from: start.tick, to: frame.tick) <= .milliseconds(duration)
        }.sorted { $0.tick < $1.tick }
    }

    private static func requireCadence(_ capture: ProgressWindowCapture, since start: MotionStart, through end: Duration) {
        let times = [Duration.zero] + capture.frames.compactMap { frame -> Duration? in
            guard frame.tick >= start.tick else { return nil }
            let elapsed = capture.elapsed(from: start.tick, to: frame.tick)
            return elapsed <= end ? elapsed : nil
        }.sorted() + [end]
        print("TRACE: complete/idle compositor timestamps: \(times)")
        if zip(times, times.dropFirst()).contains(where: { $1 - $0 > .milliseconds(34) }) {
            blocked("Compositor frame cadence is insufficient to judge the missing intermediate width")
        }
    }

    private static func latestWidth(_ capture: ProgressWindowCapture, direction: LayoutDirection) -> CGFloat? {
        guard let row = capture.frames.filter({ $0.row != nil }).max(by: { $0.tick < $1.tick })?.row else {
            return nil
        }
        return visibleWidth(row, direction: direction)
    }

    private static func visibleWidth(_ row: [UInt8], direction: LayoutDirection) -> CGFloat? {
        fillWidth(pixels: row.count / 4, points: 200, direction: direction) { x in
            let offset = x * 4
            guard row[offset + 3] > 245 else { return nil }
            return (CGFloat(row[offset + 2]) / 255, CGFloat(row[offset + 1]) / 255, CGFloat(row[offset]) / 255)
        }
    }

    private static func cachedWidth(_ host: NSView, direction: LayoutDirection) -> CGFloat? {
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let y = bitmap.pixelsHigh / 2
        return fillWidth(pixels: bitmap.pixelsWide, points: host.bounds.width, direction: direction) { x in
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return nil }
            return (color.redComponent, color.greenComponent, color.blueComponent)
        }
    }

    private static func fillWidth(pixels: Int, points: CGFloat, direction: LayoutDirection,
                                  colorAt: (Int) -> RGB?) -> CGFloat? {
        let trailingOffset = pixels / 8
        let trailingSample = direction == .leftToRight ? pixels - 1 - trailingOffset : trailingOffset
        guard let track = colorAt(trailingSample),
              track.red > 0.9, abs(track.green - 0.75) < 0.12, abs(track.blue - 0.25) < 0.12 else { return nil }
        let covered = (0..<pixels).filter { x in colorAt(x).map { $0.red < 0.3 } ?? false }
        guard let first = covered.first, let last = covered.last else { return nil }
        let scale = CGFloat(pixels) / points
        let leadingInset = direction == .leftToRight ? first : pixels - 1 - last
        guard CGFloat(leadingInset) / scale < 4 else { return nil }
        return CGFloat(last - first + 1) / scale
    }

    private static func blocked(_ message: String) -> Never {
        print("BLOCKED: \(message)")
        exit(2)
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL: \(message)")
        exit(1)
    }
}
