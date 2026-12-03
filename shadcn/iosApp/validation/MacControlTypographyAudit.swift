import AppKit
import SwiftUI

@available(macOS 13, *)
@main
struct MacControlTypographyAudit {
    private struct FontProbe: View {
        @Environment(\.font) private var font
        let report: (Font?) -> Void

        var body: some View {
            report(font)
            return Text("Typography sample")
        }
    }

    @MainActor
    static func main() {
        if CommandLine.arguments.contains("--check-shimmer-disabled-compositing") {
            NSApplication.shared.setActivationPolicy(.regular)
            let compositingMatches = checkDisabledShimmerCompositing()
            let activeSwitchPreservesState = checkShimmerMountIdentity()
            if !compositingMatches || !activeSwitchPreservesState { exit(1) }
            return
        }
        NSApplication.shared.setActivationPolicy(.prohibited)
        let ancestor = Font.system(size: 36, weight: .heavy)
        let sera = Theme(preset: .sera)
        checkButton("Sera caption and weight under an ancestor font", theme: sera, ancestor: ancestor,
                    expected: sera.font(.caption, weight: .semibold))

        let nova = Theme(preset: .nova)
        checkButton("extra-small size under an ancestor font", theme: nova, ancestor: ancestor,
                    size: .extraSmall, expected: .system(size: 12, weight: .medium))
        checkButton("regular size under an ancestor font", theme: nova, ancestor: ancestor,
                    size: .regular, expected: .system(size: 14, weight: .medium))

        let labelOverride = Font.system(size: 17, weight: .bold)
        checkButton("explicit button label font", theme: nova, ancestor: ancestor,
                    size: .regular, labelOverride: labelOverride, expected: labelOverride)

        let referenceTabs = renderTabs(tabs("Overview", theme: nova))
        precondition(referenceTabs != renderTabs(tabs("Different", theme: nova)),
                     "The rendered tab labels are missing from the typography audit")
        precondition(referenceTabs == renderTabs(tabs("Overview", theme: nova).font(ancestor)),
                     "An ancestor font changed Nova Tabs typography")
        print("PASS: Button typography and Nova Tabs are independent of ancestor fonts")
    }

    private struct LegacyDisabledShimmer: ViewModifier {
        func body(content: Content) -> some View {
            // The previous inactive path added an empty overlay, without a compositing group.
            content.overlay(EmptyView())
        }
    }

    @MainActor
    private static func checkDisabledShimmerCompositing() -> Bool {
        let cutout = Circle()
            .fill(Color.black)
            .frame(width: 16, height: 16)
            .blendMode(.destinationOut)
        let plain = render(cutoutFixture(cutout))
        let legacy = render(cutoutFixture(cutout.modifier(LegacyDisabledShimmer())))
        let current = render(cutoutFixture(cutout.modifier(Shimmer(active: false))))

        let text = Text("Generating response…").fixedSize()
        let ordinary = render(text)
        let legacyTextMatches = ordinary == render(text.modifier(LegacyDisabledShimmer()))
        let currentTextMatches = ordinary == render(text.modifier(Shimmer(active: false)))
        let plainPixels = compositionPixels(plain)
        let legacyPixels = compositionPixels(legacy)
        let currentPixels = compositionPixels(current)
        let trace = """
        SHIMMER_COMPOSITION plain center=\(plainPixels.center) outer=\(plainPixels.outer)
        SHIMMER_COMPOSITION legacy-disabled center=\(legacyPixels.center) outer=\(legacyPixels.outer)
        SHIMMER_COMPOSITION current-disabled center=\(currentPixels.center) outer=\(currentPixels.outer)
        SHIMMER_COMPOSITION ordinary text legacyMatches=\(legacyTextMatches) currentMatches=\(currentTextMatches)

        """
        FileHandle.standardOutput.write(Data(trace.utf8))

        guard isOpaqueDominant(plainPixels.center, channel: 2),
              isOpaqueDominant(plainPixels.outer, channel: 0),
              legacy == plain, legacyTextMatches else {
            print("FAIL: The Shimmer compositing diagnostic controls did not render correctly")
            return false
        }
        guard current == plain, currentTextMatches else {
            print("FAIL: Disabled Shimmer changed caller compositing or ordinary text")
            return false
        }
        print("PASS: Disabled Shimmer preserves both compositing and ordinary text")
        return true
    }

    private static func isOpaqueDominant(_ pixel: [UInt8], channel: Int) -> Bool {
        let primary = Int(pixel[channel])
        return pixel[3] == 255 && primary >= 200 && (0..<3).allSatisfy {
            $0 == channel || primary - Int(pixel[$0]) >= 100
        }
    }

    @MainActor
    private static func cutoutFixture<Cutout: View>(_ cutout: Cutout) -> some View {
        ZStack {
            Color(red: 1, green: 0, blue: 0)
            cutout
        }
        .frame(width: 40, height: 40)
        .compositingGroup()
        .background(Color(red: 0, green: 0, blue: 1))
    }

    @MainActor
    private static func compositionPixels(_ png: Data) -> (center: [UInt8], outer: [UInt8]) {
        guard let bitmap = NSBitmapImageRep(data: png), bitmap.pixelsWide == 40, bitmap.pixelsHigh == 40 else {
            preconditionFailure("Expected a 40 × 40 Shimmer compositing sample")
        }
        func rgba(x: Int, y: Int) -> [UInt8] {
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else {
                preconditionFailure("Could not read the Shimmer compositing sample")
            }
            return [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent]
                .map { UInt8((min(max(0, $0), 1) * 255).rounded()) }
        }
        return (center: rgba(x: 20, y: 20), outer: rgba(x: 4, y: 4))
    }

    private enum CounterVariant: String, CaseIterable {
        case plain, current, conditional
    }

    @MainActor
    private final class ShimmerMountState: ObservableObject {
        @Published var active = false
        @Published var pulse = 0
        var mounted: [CounterVariant: Int] = [:]
        var counts: [CounterVariant: Int] = [:]
        var lastDeliveredPulse: [CounterVariant: Int] = [:]
        var renderedActive: Bool?
        var reduceMotion: Bool?
    }

    private struct ShimmerCounter: View {
        let variant: CounterVariant
        let pulse: Int
        let state: ShimmerMountState
        @State private var count = 0

        var body: some View {
            Text("\(variant.rawValue): \(count)")
                .onAppear {
                    state.mounted[variant, default: 0] += 1
                    state.counts[variant] = count
                }
                .onChange(of: pulse) { deliveredPulse in
                    count += 1
                    state.counts[variant] = count
                    state.lastDeliveredPulse[variant] = deliveredPulse
                }
        }
    }

    private struct ConditionalCompositing: ViewModifier {
        let active: Bool

        @ViewBuilder
        func body(content: Content) -> some View {
            // Test only the identity consequence of switching the compositing wrapper.
            if active {
                content.overlay(EmptyView()).compositingGroup()
            } else {
                content
            }
        }
    }

    private struct ShimmerMountFixture: View {
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @ObservedObject var state: ShimmerMountState

        var body: some View {
            VStack {
                ShimmerCounter(variant: .plain, pulse: state.pulse, state: state)
                ShimmerCounter(variant: .current, pulse: state.pulse, state: state)
                    .modifier(Shimmer(active: state.active))
                ShimmerCounter(variant: .conditional, pulse: state.pulse, state: state)
                    .modifier(ConditionalCompositing(active: state.active))
            }
            .frame(width: 220, height: 120)
            .onAppear {
                state.renderedActive = state.active
                state.reduceMotion = reduceMotion
            }
            .onChange(of: state.active) { state.renderedActive = $0 }
        }
    }

    @MainActor
    private static func checkShimmerMountIdentity() -> Bool {
        let state = ShimmerMountState()
        let bounds = NSRect(x: 0, y: 0, width: 220, height: 120)
        let window = NSWindow(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: ShimmerMountFixture(state: state))
        window.orderFrontRegardless()
        guard waitForMountUpdate({
            state.renderedActive == false && CounterVariant.allCases.allSatisfy { state.counts[$0] == 0 }
        }), state.reduceMotion == false else {
            print("FAIL: The mounted Shimmer comparison could not start with motion enabled")
            return false
        }

        var currentRetainedState = true
        var conditionalRetainedState = true
        for (index, active) in [false, true, false].enumerated() {
            state.active = active
            guard waitForMountUpdate({ state.renderedActive == active }) else {
                print("FAIL: The mounted Shimmer comparison did not observe active=\(active)")
                return false
            }

            let expected = index + 1
            state.pulse = expected
            guard waitForMountUpdate({
                CounterVariant.allCases.allSatisfy { state.lastDeliveredPulse[$0] == expected }
            }) else {
                print("FAIL: A mounted Shimmer counter did not receive pulse \(expected)")
                return false
            }
            let cells = CounterVariant.allCases.map { variant in
                "\(variant.rawValue)=\(state.counts[variant, default: -1])/\(state.mounted[variant, default: 0])"
            }.joined(separator: " ")
            print("SHIMMER_MOUNT active=\(active) pulse=\(expected) count/mounts \(cells)")
            guard state.counts[.plain] == expected, state.mounted[.plain] == 1 else {
                print("FAIL: The unmodified mounted counter did not preserve state")
                return false
            }
            currentRetainedState = currentRetainedState && state.counts[.current] == expected
                && state.mounted[.current] == 1
            conditionalRetainedState = conditionalRetainedState && state.counts[.conditional] == expected
                && state.mounted[.conditional] == 1
        }
        print("SHIMMER_MOUNT currentRetainedState=\(currentRetainedState) "
              + "conditionalRetainedState=\(conditionalRetainedState)")
        return currentRetainedState
    }

    @MainActor
    private static func waitForMountUpdate(_ condition: () -> Bool) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        repeat {
            if condition() { return true }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        } while ProcessInfo.processInfo.systemUptime < deadline
        return condition()
    }

    @MainActor
    private static func tabs(_ title: String, theme: Theme) -> some View {
        Tabs([
            Choice(title, value: 0),
            Choice("Activity", value: 1)
        ], selection: .constant(0)) { _ in
            EmptyView()
        }
        .shadcnTheme(theme)
        .environment(\.colorScheme, .light)
        .frame(width: 260, height: 52, alignment: .topLeading)
    }

    @MainActor
    private static func checkButton(
        _ name: String, theme: Theme, ancestor: Font, size: Shadcn.ButtonStyle.Size? = nil,
        labelOverride: Font? = nil, expected: Font
    ) {
        var actual: Font?
        let probe = FontProbe { actual = $0 }
        let style = size.map { Shadcn.ButtonStyle(size: $0) } ?? Shadcn.ButtonStyle()
        let button = Button {} label: {
            if let labelOverride {
                probe.font(labelOverride)
            } else {
                probe
            }
        }
        .buttonStyle(style)
        .shadcnTheme(theme)
        .font(ancestor)
        .fixedSize()
        _ = render(button)
        precondition(actual == expected, "Unexpected font for \(name): \(String(describing: actual))")
    }

    @MainActor
    private static func renderTabs<Content: View>(_ content: Content) -> Data {
        // Tabs uses a native scroll view, so capture it in an AppKit window.
        let bounds = NSRect(x: 0, y: 0, width: 260, height: 52)
        let window = NSWindow(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingView(rootView: content)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        window.display()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            preconditionFailure("Could not render the SwiftUI tab strip")
        }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            preconditionFailure("Could not encode the SwiftUI tab strip")
        }
        return png
    }

    @MainActor
    private static func render<Content: View>(_ content: Content) -> Data {
        let renderer = ImageRenderer(content: content)
        renderer.scale = 1
        guard let image = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            preconditionFailure("Could not render SwiftUI controls")
        }
        return png
    }
}
