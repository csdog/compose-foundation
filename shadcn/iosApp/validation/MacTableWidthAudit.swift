import AppKit
import SwiftUI

@MainActor
private final class TableWidthState: ObservableObject {
    enum Sample { case shortCaption, longCaption, noRows, noColumns }

    @Published var sample: Sample = .shortCaption
}

private struct TableWidthFixture: View {
    private struct Entry: Identifiable {
        let id: Int
    }

    @ObservedObject var state: TableWidthState

    var body: some View {
        var palette = Palette.neutralLight
        palette.foreground = Color(red: 1, green: 0, blue: 0)
        palette.mutedForeground = Color(red: 0, green: 0, blue: 1)
        palette.muted = Color(red: 0, green: 1, blue: 0)
        palette.card = .white
        palette.secondary = .white

        return Shadcn.Table(
            columns: state.sample == .noColumns ? [] : [
                .init(id: "first", title: "MM", width: 76, value: { _ in "MM" }),
                .init(id: "last", title: "MM", width: 124, alignment: .trailing, value: { _ in "MM" }),
            ],
            rows: state.sample == .noRows ? [] : [Entry(id: 1)],
            caption: state.sample == .longCaption
                ? String(repeating: "Invoice reference ", count: 6)
                : "Invoice reference",
            footer: Entry(id: 2)
        )
        .shadcnTheme(Theme(preset: .nova, light: palette))
        .environment(\.colorScheme, .light)
    }
}

@main @MainActor
enum MacTableWidthAudit {
    private static let columnTrackWidth: CGFloat = 232
    private static let traceDirectory = CommandLine.arguments.first { $0.hasPrefix("--trace-dir=") }
        .map { URL(fileURLWithPath: String($0.dropFirst("--trace-dir=".count)), isDirectory: true) }

    private struct Ink {
        var red: [CGRect] = []
        var green: [CGRect] = []
        var blue: [CGRect] = []
    }

    static func main() {
        let app = NSApplication.shared
        let isRTL = CommandLine.arguments.contains("--rtl")
        let state = TableWidthState()
        let width: CGFloat = 460
        let height: CGFloat = 250
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false
        )
        let host = NSHostingView(rootView: TableWidthFixture(state: state)
            .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight))
        window.contentView = host
        app.setActivationPolicy(.regular)
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            window.makeKeyAndOrderFront(nil)
            await settle(host)
            require(window.isKeyWindow, "The audit window needs focus")
            if CommandLine.arguments.contains("--trace-scroll-comparator") {
                await compareScrolling(in: window, isRTL: isRTL)
                print("TRACE: Scroll comparison finished")
                exit(0)
            }
            verifyColumns(host, phase: "wide-short-caption", wrapped: false)

            state.sample = .longCaption
            await settle(host)
            verifyColumns(host, phase: "wide-long-caption", wrapped: true)

            window.setContentSize(CGSize(width: 134, height: height))
            await settle(host)
            require(abs(host.bounds.width - 134) < 2, "The table must adopt the narrow viewport")
            let movement = await moveWheel(in: host, delta: isRTL ? 74 : -74, label: "Table resized")
            require(abs(movement.x) > 20 && abs(movement.y) < 1,
                    "Horizontal wheel input must move the narrow viewport")

            window.setContentSize(CGSize(width: width, height: height))
            await settle(host)
            require(abs(host.bounds.width - width) < 2, "The table must adopt the restored viewport")
            verifyColumns(host, phase: "restored-long-caption", wrapped: true)

            state.sample = .noRows
            await settle(host)
            let noRows = ink(in: host, phase: "no-rows")
            require(noRows.red.count == 2 && noRows.blue.count == 2,
                    "An empty body keeps the header, placeholder, footer, and caption")
            require(abs((noRows.green.first?.width ?? 0) - columnTrackWidth) < 2,
                    "An empty body keeps the supplied footer at the column width")

            state.sample = .noColumns
            await settle(host)
            let noColumns = ink(in: host, phase: "no-columns")
            require(noColumns.red.isEmpty && noColumns.green.isEmpty && noColumns.blue.count == 2,
                    "With no columns only the placeholder and caption are visible")
            print("PASS: Table column, footer and caption alignment after viewport changes, RTL=\(isRTL)")
            exit(0)
        }
        app.run()
    }

    private static func compareScrolling(in window: NSWindow, isRTL: Bool) async {
        let state = TableWidthState()
        state.sample = .longCaption
        let stock = ScrollView(.horizontal) {
            HStack(spacing: 0) {
                Text("First").frame(width: 92)
                Text("Last").frame(width: 140)
            }
            .frame(height: 157)
        }
        let fixtures = [("Table", AnyView(TableWidthFixture(state: state))), ("stock SwiftUI", AnyView(stock))]
        let delta: Int32 = isRTL ? 74 : -74
        for (name, fixture) in fixtures {
            for resized in [false, true] {
                let label = "\(name) \(resized ? "resized" : "fresh narrow")"
                window.contentView = nil
                window.setContentSize(CGSize(width: resized ? 460 : 134, height: 250))
                let host = NSHostingView(rootView: fixture
                    .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight))
                window.contentView = host
                await settle(host)
                if resized {
                    window.setContentSize(CGSize(width: 134, height: 250))
                    await settle(host)
                }
                let movement = await moveWheel(in: host, delta: delta, label: label)
                if abs(movement.x) < 1 && abs(movement.y) < 1 {
                    _ = await moveWheel(in: host, delta: -delta, label: "\(label) opposite input control")
                }
            }
        }
    }

    private static func moveWheel(in host: NSView, delta: Int32, label: String) async -> CGPoint {
        guard let scroll = findScrollView(in: host),
              let rawEvent = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                     wheel1: 0, wheel2: delta, wheel3: 0),
              let event = NSEvent(cgEvent: rawEvent) else {
            fail("A native viewport and wheel event are required")
        }
        let before = scroll.contentView.bounds.origin
        print("TRACE: \(label) host=\(host.bounds), document=\(String(describing: scroll.documentView?.bounds)), "
              + "clip=\(scroll.contentView.bounds), viewport=\(scroll.documentVisibleRect), delta=\(event.scrollingDeltaX)/\(event.scrollingDeltaY)")
        scroll.scrollWheel(with: event)
        await settle(host)
        let after = scroll.contentView.bounds.origin
        print("TRACE: \(label) after wheel clip=\(scroll.contentView.bounds), viewport=\(scroll.documentVisibleRect)")
        return CGPoint(x: after.x - before.x, y: after.y - before.y)
    }

    private static func verifyColumns(_ host: NSView, phase: String, wrapped: Bool) {
        let sample = ink(in: host, phase: phase)
        guard sample.red.count == 3, let footer = sample.green.first, !sample.blue.isEmpty else {
            fail("Expected one header, body, footer, and caption")
        }
        require(abs(footer.width - columnTrackWidth) < 2,
                "Footer width must be the two column tracks plus cell insets")
        guard let footerText = sample.red.first(where: { footer.intersects($0) }),
              let bodyText = sample.red.filter({ !footer.intersects($0) }).min(by: {
                  abs($0.midY - footer.midY) < abs($1.midY - footer.midY)
              }) else {
            fail("Expected body and footer text")
        }
        require(abs(bodyText.minX - footerText.minX) < 2 && abs(bodyText.maxX - footerText.maxX) < 2,
                "Footer ink must align with both body columns")
        for line in sample.blue {
            require(line.minX >= footer.minX && line.maxX <= footer.maxX && abs(line.midX - footer.midX) < 3,
                    "Caption text must wrap and center within the column tracks")
        }
        require(wrapped ? sample.blue.count > 1 : sample.blue.count == 1,
                "\(phase): expected \(wrapped ? "multiple lines" : "one line"), observed \(sample.blue.count) blue bands")
    }

    private static func ink(in view: NSView, phase: String) -> Ink {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            fail("Could not capture the native view")
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        var result = Ink()
        for y in 0..<Int(view.bounds.height) {
            var red = CGRect.null
            var green = CGRect.null
            var blue = CGRect.null
            for x in 0..<Int(view.bounds.width) {
                guard let color = bitmap.colorAt(x: Int((CGFloat(x) + 0.5) * scale),
                                                y: Int((CGFloat(y) + 0.5) * scale))?.usingColorSpace(.sRGB) else { continue }
                let point = CGRect(x: x, y: y, width: 1, height: 1)
                if color.redComponent > max(color.blueComponent, color.greenComponent) + 0.22 {
                    red = red.union(point)
                } else if color.greenComponent > max(color.redComponent, color.blueComponent) + 0.22 {
                    green = green.union(point)
                } else if color.blueComponent > max(color.redComponent, color.greenComponent) + 0.22 {
                    blue = blue.union(point)
                }
            }
            addBand(red, to: &result.red)
            addBand(green, to: &result.green)
            addBand(blue, to: &result.blue)
        }
        let direction = CommandLine.arguments.contains("--rtl") ? "rtl" : "ltr"
        let position = "\(direction) \(phase)"
        let scroll = findScrollView(in: view)
        print("TRACE: \(position) host=\(view.bounds) viewport=\(String(describing: scroll?.documentVisibleRect)) document=\(String(describing: scroll?.documentView?.frame))")
        print("TRACE: \(position) header/body/footer=\(result.red) footer fill=\(result.green) caption/placeholder=\(result.blue)")
        if let traceDirectory {
            writeTrace(bitmap, directory: traceDirectory, name: "\(direction)-\(phase)")
        }
        return result
    }

    private static func writeTrace(_ bitmap: NSBitmapImageRep, directory: URL, name: String) {
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            print("TRACE: could not encode \(name).png")
            return
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try png.write(to: directory.appendingPathComponent("\(name).png"))
        } catch {
            print("TRACE: could not save \(name).png: \(error)")
        }
    }

    private static func addBand(_ row: CGRect, to bands: inout [CGRect]) {
        guard !row.isNull else { return }
        if let previous = bands.last, row.minY <= previous.maxY + 1 {
            bands[bands.count - 1] = previous.union(row)
        } else {
            bands.append(row)
        }
    }

    private static func settle(_ host: NSView) async {
        try? await Task.sleep(for: .milliseconds(350))
        host.layoutSubtreeIfNeeded()
    }

    private static func findScrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { findScrollView(in: $0) }.first
    }

    private static func require(_ condition: Bool, _ message: String) {
        if !condition { fail(message) }
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL: \(message)")
        exit(1)
    }
}
