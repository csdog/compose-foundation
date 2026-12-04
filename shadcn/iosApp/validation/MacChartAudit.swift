import AppKit
import SwiftUI
import Vision

@MainActor
private final class ChartAuditState: ObservableObject {
    @Published var selection: Int?
    @Published var showsLegend = false
    @Published var showsTooltip = false
}

private struct ChartAuditFixture: View {
    static let width = 448
    static let height = 300
    static let chart = CGRect(x: 12, y: 20, width: 360, height: 260)
    static let labels = ["January", "February", "March", "April", "May", "June"]

    @ObservedObject var state: ChartAuditState

    var body: some View {
        let desktop = Color(red: 0.75, green: 0.2, blue: 0.2)
        let mobile = Color(red: 0.15, green: 0.6, blue: 0.18)
        var palette = Palette.neutralLight
        palette.background = Color(red: 1, green: 0.84, blue: 0.24)
        palette.foreground = .black
        palette.mutedForeground = .black
        palette.muted = Color(red: 0.2, green: 0.76, blue: 0.9)
        return HStack(spacing: 0) {
            BarChart(labels: Self.labels, series: [
                .init("Desktop", values: [186, 305, 237, 73, 209, 214], color: desktop),
                .init("Mobile", values: [80, 200, 120, 190, 130, 140], color: mobile),
            ], selection: $state.selection,
               axes: .init(horizontalGridLineCount: 3, xLabel: { String($0.prefix(3)) }),
               showsLegend: state.showsLegend, showsTooltip: state.showsTooltip)
                .frame(width: Self.chart.width, height: Self.chart.height)
                .frame(width: Self.chart.width + Self.chart.minX * 2)
            // The reference strips are painted in the same native window as the chart.
            VStack(spacing: 0) {
                ForEach(Array([desktop, mobile, palette.background, palette.muted].enumerated()), id: \.offset) { _, color in
                    color.frame(width: 28, height: 28)
                }
            }
            .frame(width: 64)
        }
        .frame(width: CGFloat(Self.width), height: CGFloat(Self.height))
        .background(Color.white)
        .shadcnTheme(Theme(preset: .nova, light: palette))
        .environment(\.colorScheme, .light)
        .environment(\.layoutDirection, .leftToRight)
        .environment(\.locale, Locale(identifier: "en_US"))
    }
}

@main @MainActor
enum MacChartAudit {
    static func main() {
        let app = NSApplication.shared
        let state = ChartAuditState()
        let host = NSHostingView(rootView: ChartAuditFixture(state: state))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: CGFloat(ChartAuditFixture.width), height: CGFloat(ChartAuditFixture.height)),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.contentView = host
        app.setActivationPolicy(.regular)
        window.center()
        if let screen = window.screen?.visibleFrame, window.frame.contains(NSEvent.mouseLocation) {
            // Keep the real pointer outside the plot until the fixture sends its clicks.
            let pointer = NSEvent.mouseLocation
            let x = pointer.x < screen.midX ? screen.maxX - window.frame.width : screen.minX
            let y = pointer.y < screen.midY ? screen.maxY - window.frame.height : screen.minY
            window.setFrameOrigin(NSPoint(x: x, y: y))
        }
        window.makeKeyAndOrderFront(nil)
        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            let output = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0, isDirectory: true) }
            do {
                if let output { try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true) }
                try await verify(in: window, host: host, state: state, output: output)
            } catch {
                fail(error.localizedDescription)
            }
            exit(0)
        }
        app.run()
    }

    private static func verify(in window: NSWindow, host: NSView, state: ChartAuditState, output: URL?) async throws {
        let chart = ChartAuditFixture.chart
        let legend = CGRect(x: chart.minX, y: chart.maxY - 22, width: chart.width, height: 22)
        let initial = try await capture(host, output: output, name: "legend-off")
        require(window.isKeyWindow, "The audit window must receive pointer input")
        require(initial.matches(in: legend, reference: 0).isEmpty
                && initial.matches(in: legend, reference: 1).isEmpty, "Legend swatches must be absent when disabled")
        state.showsLegend = true
        let withLegend = try await capture(host, output: output, name: "legend-on")
        require(!withLegend.matches(in: legend, reference: 0).isEmpty
                && !withLegend.matches(in: legend, reference: 1).isEmpty, "The enabled legend must display both series colors")
        print("PASS: Chart legend follows configuration and shares the plotted series colors")

        state.showsTooltip = true
        let unselected = try await capture(host, output: output, name: "tooltip-unselected")
        require(unselected.matches(in: chart, reference: 2).isEmpty && unselected.matches(in: chart, reference: 3).isEmpty,
                "An unselected chart must hide the tooltip and selection column")

        await click(at: point(inMonth: 1, y: chart.minY + 65), window: window)
        let selected = try await capture(host, output: output, name: "tooltip-february")
        require(state.selection == 1, "Clicking the February column must update the selection binding")
        let plate = selected.matches(in: chart, reference: 2)
        let column = selected.matches(in: chart, reference: 3)
        guard let bounds = selected.bounds(covering: plate), let cursor = selected.bounds(covering: column) else {
            fail("The selected plot must render the themed tooltip plate and cursor")
        }
        let monthWidth = chart.width / CGFloat(ChartAuditFixture.labels.count)
        require(cursor.contains(CGPoint(x: chart.minX + monthWidth * 1.5, y: cursor.midY))
                && abs(cursor.width - monthWidth) <= 4, "The cursor must stay within its selected chart column")
        let tooltipText = try selected.text(in: bounds.insetBy(dx: -4, dy: -4).intersection(chart))
        print("Tooltip OCR: \(tooltipText)")
        require(["February", "Desktop", "Mobile", "305", "200"].allSatisfy { tooltipText.localizedCaseInsensitiveContains($0) },
                "The visible tooltip must show February and its two series values")

        let behindTooltip = point(inMonth: 3, y: bounds.midY)
        require(bounds.contains(behindTooltip), "The April click must fall inside the rendered tooltip")
        await click(at: behindTooltip, window: window)
        _ = try await capture(host, output: output, name: "tooltip-april")
        require(state.selection == 3, "The visible tooltip must allow clicks through to the chart")
        print("PASS: Real AppKit clicks select chart columns and show readable themed tooltip data")
    }

    private static func point(inMonth month: Int, y: CGFloat) -> CGPoint {
        let chart = ChartAuditFixture.chart
        let column = chart.width / CGFloat(ChartAuditFixture.labels.count)
        return CGPoint(x: chart.minX + (CGFloat(month) + 0.5) * column, y: y)
    }

    private static func click(at pixel: CGPoint, window: NSWindow) async {
        let point = NSPoint(x: pixel.x, y: CGFloat(ChartAuditFixture.height) - pixel.y)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: type == .leftMouseDown ? 1 : 0
            ) {
                NSApplication.shared.postEvent(event, atStart: false)
            }
            try? await Task.sleep(for: .milliseconds(120))
        }
    }

    private static func capture(_ host: NSView, output: URL?, name: String) async throws -> ChartPixels {
        try? await Task.sleep(for: .milliseconds(200))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            fail("Could not allocate the AppKit bitmap")
        }
        host.cacheDisplay(in: host.bounds, to: image)
        guard image.pixelsWide >= ChartAuditFixture.width, image.pixelsHigh >= ChartAuditFixture.height,
              image.colorSpace.colorSpaceModel == .rgb, (1...16).contains(image.bitsPerSample) else {
            fail("The chart fixture needs a full RGB window capture at a known bit depth")
        }
        if let output {
            guard let png = image.representation(using: .png, properties: [:]) else {
                fail("Could not encode the native chart capture")
            }
            try png.write(to: output.appendingPathComponent(name + ".png"))
        }
        return ChartPixels(image: image)
    }

    private static func require(_ condition: Bool, _ message: String) {
        if !condition { fail(message) }
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL: \(message)")
        exit(1)
    }
}

@MainActor
private struct ChartPixels {
    let image: NSBitmapImageRep
    private var xScale: CGFloat { CGFloat(image.pixelsWide) / CGFloat(ChartAuditFixture.width) }
    private var yScale: CGFloat { CGFloat(image.pixelsHigh) / CGFloat(ChartAuditFixture.height) }

    func matches(in region: CGRect, reference: Int) -> [CGPoint] {
        let swatch = CGPoint(x: 416, y: 108 + reference * 28)
        guard let expected = components(at: swatch) else { return [] }
        return stride(from: Int(region.minY), to: Int(region.maxY), by: 2).flatMap { y in
            stride(from: Int(region.minX), to: Int(region.maxX), by: 2).compactMap { x in
                let point = CGPoint(x: x, y: y)
                guard let actual = components(at: point),
                      zip(actual, expected).allSatisfy({ abs($0.0 - $0.1) <= 1 }) else { return nil }
                return point
            }
        }
    }

    private func components(at point: CGPoint) -> [Int]? {
        guard let pixel = image.colorAt(x: Int(point.x * xScale), y: Int(point.y * yScale))?
            .usingColorSpace(image.colorSpace) else { return nil }
        // Same-bitmap swatches allow at most one representable code value of rounding.
        let maximum = CGFloat((1 << image.bitsPerSample) - 1)
        return [pixel.redComponent, pixel.greenComponent, pixel.blueComponent].map { Int(($0 * maximum).rounded()) }
    }

    func bounds(covering points: [CGPoint]) -> CGRect? {
        guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
              let minY = points.map(\.y).min(), let maxY = points.map(\.y).max() else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 2, height: maxY - minY + 2)
    }

    func text(in region: CGRect) throws -> String {
        let pixels = CGRect(x: region.minX * xScale, y: region.minY * yScale,
                            width: region.width * xScale, height: region.height * yScale).integral
        guard let crop = image.cgImage?.cropping(to: pixels),
              let context = CGContext(data: nil, width: crop.width * 3, height: crop.height * 3,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        context.interpolationQuality = .none
        context.draw(crop, in: CGRect(x: 0, y: 0, width: CGFloat(context.width), height: CGFloat(context.height)))
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        guard let enlarged = context.makeImage() else { throw CocoaError(.fileReadCorruptFile) }
        try VNImageRequestHandler(cgImage: enlarged).perform([request])
        return request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ") ?? ""
    }
}
