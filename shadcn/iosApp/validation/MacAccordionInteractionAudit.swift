import AppKit
import SwiftUI

private struct AccordionHeightSample {
    let height: CGFloat
    let time: TimeInterval
}

@MainActor
private final class AccordionResult: ObservableObject {
    @Published var expanded: Set<Int> = []
    @Published var allowsMultiple = false
    @Published var isEnabled = true
    private(set) var writes = 0
    var panelActions: [Int] = []
    var panelFont: Font?
    var heights: [AccordionHeightSample] = []
    var reduceMotion: Bool?
    weak var layoutMarker: NSView?

    func update(_ values: Set<Int>) {
        writes += 1
        expanded = values
    }

    func recordHeight(_ height: CGFloat) {
        heights.append(AccordionHeightSample(height: height, time: ProcessInfo.processInfo.systemUptime))
    }
}

private struct AccordionLayoutMarker: NSViewRepresentable {
    let result: AccordionResult

    func makeNSView(context: Context) -> NSView {
        let marker = NSView()
        result.layoutMarker = marker
        return marker
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private struct AccordionPanelLabel: View {
    @Environment(\.font) private var font
    let value: Int
    let result: AccordionResult

    var body: some View {
        Text("Panel \(value)")
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .contentShape(Rectangle())
            .onAppear { result.panelFont = font }
    }
}

private struct AccordionProbe: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var result: AccordionResult
    static let ancestorFont = Font.system(size: 22, weight: .semibold, design: .monospaced)

    var body: some View {
        VStack(spacing: 0) {
            accordion
            AccordionLayoutMarker(result: result)
                .frame(height: 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .padding(20)
        .frame(width: 320, height: 280, alignment: .topLeading)
    }

    private var accordion: some View {
        Accordion(
            [
                Choice("First", value: 1),
                Choice("Disabled", value: 2, isEnabled: false),
                Choice("Third", value: 3),
            ],
            expanded: Binding(get: { result.expanded }, set: { result.update($0) }),
            allowsMultiple: result.allowsMultiple
        ) { value in
            Button { result.panelActions.append(value) } label: {
                AccordionPanelLabel(value: value, result: result)
            }
            .buttonStyle(PlainButtonStyle())
        }
        .font(Self.ancestorFont)
        .disabled(!result.isEnabled)
        .shadcnTheme(Theme(preset: .nova))
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onAppear { result.recordHeight(geometry.size.height) }
                    .onChange(of: geometry.size.height, perform: result.recordHeight)
            }
        }
        .onAppear { result.reduceMotion = reduceMotion }
        .onChange(of: reduceMotion) { result.reduceMotion = $0 }
    }
}

@MainActor
private final class AccordionProposalResult: ObservableObject {
    @Published var containerHeight: CGFloat = 230
    @Published var usesGeometryReader = false
    @Published var expanded: Set<Int> = [1]
    var componentHeight: CGFloat?
    var referenceHeight: CGFloat?
}

private struct AccordionProposalProbe: View {
    @ObservedObject var result: AccordionProposalResult

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            Accordion([Choice("Panel", value: 1)], expanded: $result.expanded) { _ in
                panel { result.componentHeight = $0 }
            }
            .frame(width: 140)

            // This is the pre-transition vertical stack, under the same parent proposal.
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: 44)
                panel { result.referenceHeight = $0 }
                    .padding(.horizontal, 1)
                    .padding(.bottom, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: 140)
        }
        .frame(height: result.containerHeight, alignment: .top)
        .frame(width: 320, height: 280, alignment: .top)
        .shadcnTheme(Theme(preset: .nova))
    }

    private func panel(record: @escaping (CGFloat) -> Void) -> some View {
        Group {
            if result.usesGeometryReader {
                GeometryReader { _ in Color.clear }
            } else {
                ScrollView { Color.clear.frame(height: 440) }
            }
        }
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onAppear { record(geometry.size.height) }
                    .onChange(of: geometry.size.height, perform: record)
            }
        }
    }
}

@main @MainActor
enum MacAccordionInteractionAudit {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let result = AccordionResult()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 280),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.contentView = NSHostingView(rootView: AccordionProbe(result: result))
        window.center()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(400))
            require(window.isKeyWindow, "The audit window needs focus")

            @MainActor
            func expect(_ values: Set<Int>, writes: Int, after topOffset: CGFloat) async {
                await click(topOffset: topOffset, window: window)
                require(result.expanded == values && result.writes == writes,
                        "Click at \(topOffset): expected \(values) in \(writes) writes, got \(result.expanded) in \(result.writes)")
            }

            await expect([1], writes: 1, after: 42)
            require(result.panelFont == AccordionProbe.ancestorFont,
                    "A nested panel control should receive the caller's font environment")
            await expect([1], writes: 1, after: 127)
            await expect([3], writes: 2, after: 172)
            await expect([], writes: 3, after: 132)

            result.allowsMultiple = true
            try? await Task.sleep(for: .milliseconds(150))
            await expect([1], writes: 4, after: 42)
            await expect([1, 3], writes: 5, after: 172)
            await expect([3], writes: 6, after: 42)

            result.expanded = [2]
            try? await Task.sleep(for: .milliseconds(150))
            await expect([2], writes: 6, after: 87)
            await expect([2], writes: 6, after: 124)
            require(result.panelActions == [2], "An externally expanded disabled item's panel should remain interactive")

            result.isEnabled = false
            try? await Task.sleep(for: .milliseconds(150))
            await expect([2], writes: 6, after: 42)
            await expect([2], writes: 6, after: 124)
            require(result.panelActions == [2], "Disabling the whole Accordion should disable its panel controls")

            if #available(macOS 13, *) {
                await verifyMotion(result)
                if CommandLine.arguments.contains("--check-closed-input-and-proposals") {
                    await verifyClosedInputAndProposals(result, window: window)
                }
            }
            print("PASS: Nova Accordion opens and closes independently, respects disabled states, and writes once per action")
            exit(0)
        }
        app.run()
    }

    private static func verifyClosedInputAndProposals(_ result: AccordionResult, window: NSWindow) async {
        let actions = result.panelActions
        let writes = result.writes
        result.expanded = [1]
        try? await Task.sleep(for: .milliseconds(300))
        await click(topOffset: 76, window: window)
        require(result.panelActions == actions + [1], "The open panel must receive this AppKit click")

        result.expanded = []
        try? await Task.sleep(for: .milliseconds(300))
        await click(topOffset: 76, window: window)
        require(result.panelActions == actions + [1] && result.writes == writes && result.expanded.isEmpty,
                "The same coordinate must not click the closed panel or change the binding")

        let proposals = AccordionProposalResult()
        window.contentView = NSHostingView(rootView: AccordionProposalProbe(result: proposals))
        let tall = await verifyProposal(proposals, label: "bounded ScrollView")
        proposals.containerHeight = 170
        let short = await verifyProposal(proposals, label: "resized ScrollView")
        require(tall - short > 40, "The ScrollView should track the shorter parent proposal")
        proposals.expanded = []
        try? await Task.sleep(for: .milliseconds(300))
        proposals.componentHeight = nil
        proposals.referenceHeight = nil
        proposals.usesGeometryReader = true
        proposals.expanded = [1]
        _ = await verifyProposal(proposals, label: "reopened bounded GeometryReader")
        print("TRACE: closed pointer input and finite layout proposals passed")
    }

    private static func verifyProposal(_ proposals: AccordionProposalResult, label: String) async -> CGFloat {
        try? await Task.sleep(for: .milliseconds(300))
        guard let component = proposals.componentHeight, let reference = proposals.referenceHeight else {
            require(false, "\(label): missing component or reference height")
            return 0
        }
        require(reference > 60 && abs(component - reference) <= 1,
                "\(label): expected equivalent proposal heights, got component=\(component), reference=\(reference)")
        return component
    }

    private static func verifyMotion(_ result: AccordionResult) async {
        let reducedMotion = CommandLine.arguments.contains("--require-reduced-motion")
        verifyMotionSetting(result, expected: reducedMotion)
        result.isEnabled = true
        result.expanded = []
        try? await Task.sleep(for: .milliseconds(300))
        guard let closed = result.heights.last?.height, let neighborClosed = neighborTopOffset(result) else {
            require(false, "Missing closed SwiftUI height or AppKit position")
            return
        }
        let motionStart = result.heights.count
        let openedAt = ProcessInfo.processInfo.systemUptime
        result.expanded = [1]
        let openFrames = await settleEndpoint(result, since: openedAt, label: "open")
        let opened = result.heights.last?.height ?? closed
        require(abs(opened - closed - 40) < 1, "The 30-point test panel and its padding must fit at full height")

        verifyEndpoint(opened, opposite: closed, samples: result.heights.dropFirst(motionStart),
                       since: openedAt, reducedMotion: reducedMotion, label: "open")
        verifyNeighborEndpoint(neighborClosed + 40, opposite: neighborClosed, samples: openFrames,
                               since: openedAt, reducedMotion: reducedMotion, label: "open")
        let closeStart = result.heights.count
        let closedAt = ProcessInfo.processInfo.systemUptime
        result.expanded = []
        let closeFrames = await settleEndpoint(result, since: closedAt, label: "close")
        verifyEndpoint(closed, opposite: opened, samples: result.heights.dropFirst(closeStart),
                       since: closedAt, reducedMotion: reducedMotion, label: "close")
        verifyNeighborEndpoint(neighborClosed, opposite: neighborClosed + 40, samples: closeFrames,
                               since: closedAt, reducedMotion: reducedMotion, label: "close")

        if !reducedMotion {
            await verifyReversal(result, startsOpen: false, closed: closed, opened: opened)
            await verifyReversal(result, startsOpen: true, closed: closed, opened: opened)
            result.expanded = []
            try? await Task.sleep(for: .milliseconds(300))
        }
        verifyMotionSetting(result, expected: reducedMotion)
        require(result.expanded.isEmpty && result.writes == 6, "Controlled motion must not write back to the binding")
        print("TRACE: Accordion height, reversal when animated, and binding checks passed with Reduce Motion=\(reducedMotion)")
    }

    private static func neighborTopOffset(_ result: AccordionResult) -> CGFloat? {
        guard let marker = result.layoutMarker, let window = marker.window else { return nil }
        return window.contentLayoutRect.maxY - marker.convert(NSPoint.zero, to: nil).y
    }

    /// Poll the actual AppKit sibling frame without forcing layout or relying on SwiftUI's change notifications.
    private static func settleEndpoint(_ result: AccordionResult, since start: TimeInterval,
                                       label: String) async -> [AccordionHeightSample] {
        var frames: [AccordionHeightSample] = []
        while ProcessInfo.processInfo.systemUptime - start < 0.30 {
            guard let topOffset = neighborTopOffset(result) else {
                require(false, "Missing AppKit layout marker")
                return frames
            }
            frames.append(AccordionHeightSample(height: topOffset, time: ProcessInfo.processInfo.systemUptime))
            try? await Task.sleep(for: .milliseconds(8))
        }
        if CommandLine.arguments.contains("--trace-neighbor-layout") {
            trace("\(label) AppKit sibling top offset", samples: frames[...], since: start)
        }
        return frames
    }

    private static func verifyNeighborEndpoint(_ endpoint: CGFloat, opposite: CGFloat,
                                               samples: [AccordionHeightSample], since time: TimeInterval,
                                               reducedMotion: Bool, label: String) {
        if let failure = neighborEndpointFailure(endpoint, opposite: opposite, samples: samples,
                                                 since: time, reducedMotion: reducedMotion) {
            require(false, "\(label) AppKit sibling: \(failure)")
        }
    }

    private static func neighborEndpointFailure(_ endpoint: CGFloat, opposite: CGFloat,
                                                samples: [AccordionHeightSample], since time: TimeInterval,
                                                reducedMotion: Bool) -> String? {
        let tolerance: CGFloat = 1
        guard let first = samples.first, let last = samples.last, first.time - time <= 0.035 else {
            return "missing initial position sample"
        }
        let pending = samples.lastIndex { abs($0.height - endpoint) > tolerance }
        let settled = pending.map { $0 + 1 } ?? samples.startIndex
        guard samples.indices.contains(settled), last.time - samples[settled].time >= 0.024 else {
            return "the position did not settle at \(endpoint)"
        }
        guard let firstAtEndpoint = samples.firstIndex(where: { abs($0.height - endpoint) <= tolerance }) else {
            return "the position did not reach \(endpoint)"
        }
        let lower = min(opposite, endpoint) + tolerance
        let upper = max(opposite, endpoint) - tolerance
        let hasIntermediate = samples[..<firstAtEndpoint].contains { $0.height > lower && $0.height < upper }
        if reducedMotion {
            guard firstAtEndpoint == settled, samples.allSatisfy({
                abs($0.height - opposite) <= tolerance || abs($0.height - endpoint) <= tolerance
            }) else { return "observed motion with Reduce Motion enabled" }
            if settled != samples.startIndex {
                let previous = samples[settled - 1]
                let reached = samples[settled]
                guard reached.time - previous.time <= 0.035 else { return "missing samples across the position change" }
            }
            guard samples[settled].time - time <= 0.065 else { return "did not move promptly with Reduce Motion enabled" }
        } else if !hasIntermediate {
            return "no intermediate position was observed"
        }
        return nil
    }

    private static func verifyMotionSetting(_ result: AccordionResult, expected: Bool) {
        let appKit = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        require(appKit == expected && result.reduceMotion == expected,
                "Expected Reduce Motion=\(expected), AppKit=\(appKit), SwiftUI=\(String(describing: result.reduceMotion))")
    }

    private static func verifyEndpoint(_ endpoint: CGFloat, opposite: CGFloat,
                                       samples: ArraySlice<AccordionHeightSample>, since time: TimeInterval,
                                       reducedMotion: Bool, label: String) {
        let changed = samples.filter { abs($0.height - opposite) > 1 }
        let interior = changed.filter { abs($0.height - endpoint) > 1 }
        trace(label, samples: samples, since: time)
        guard let first = changed.first, let last = changed.last else {
            require(false, "\(label): no height change was observed")
            return
        }
        require(abs(last.height - endpoint) <= 1, "\(label): unexpected final height \(last.height)")
        if reducedMotion {
            require(interior.isEmpty && first.time - time <= 0.10, "\(label): expected the final height in the first update")
        } else {
            require(!interior.isEmpty, "\(label): no intermediate height was observed")
        }
    }

    private static func trace(_ label: String, samples: ArraySlice<AccordionHeightSample>, since time: TimeInterval) {
        let points = samples.map { String(format: "%.1fms/%.1fpt", ($0.time - time) * 1000, Double($0.height)) }
        print("TRACE: \(label) \(points.joined(separator: ", "))")
    }

    private static func verifyReversal(_ result: AccordionResult, startsOpen: Bool,
                                       closed: CGFloat, opened: CGFloat) async {
        let label = startsOpen ? "close to open" : "open to close"
        let target = startsOpen ? opened : closed
        let opposite = startsOpen ? closed : opened
        let span = opened - closed
        let writesBefore = result.writes
        let actionsBefore = result.panelActions
        let startingSelection: Set<Int> = startsOpen ? [1] : []
        result.expanded = startingSelection
        try? await Task.sleep(for: .milliseconds(300))
        require(abs((result.heights.last?.height ?? opposite) - target) <= 1, "\(label): initial endpoint is wrong")

        let motionStart = result.heights.count
        let startedAt = ProcessInfo.processInfo.systemUptime
        result.expanded = startsOpen ? [] : [1]
        var beforeSwitch: AccordionHeightSample?
        for _ in 0..<30 {
            if result.heights.count > motionStart, let sample = result.heights.last,
               sample.height >= closed + span * 0.25, sample.height <= opened - span * 0.25 {
                beforeSwitch = sample
                break
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        guard let beforeSwitch else {
            trace("\(label) initial motion", samples: result.heights.dropFirst(motionStart), since: startedAt)
            require(false, "\(label): no mid-flight height to reverse")
            return
        }

        let reverseStart = result.heights.count
        let reversedAt = ProcessInfo.processInfo.systemUptime
        result.expanded = startingSelection
        try? await Task.sleep(for: .milliseconds(300))
        let after = result.heights.dropFirst(reverseStart)
        trace("\(label) reversal", samples: result.heights.dropFirst(motionStart), since: reversedAt)
        if let problem = reversalFailure(before: beforeSwitch, after: after, switchedAt: reversedAt,
                                         target: target, opposite: opposite) {
            require(false, "\(label): \(problem)")
        }
        require(result.expanded == startingSelection && result.writes == writesBefore && result.panelActions == actionsBefore,
                "\(label): reversal must settle without binding writes or panel actions")
    }

    private static func reversalFailure(before: AccordionHeightSample, after: ArraySlice<AccordionHeightSample>,
                                        switchedAt: TimeInterval, target: CGFloat, opposite: CGFloat) -> String? {
        guard let first = after.first, let last = after.last, first.time >= switchedAt,
              switchedAt - before.time <= 0.05, first.time - switchedAt <= 0.065 else {
            return "missing height samples immediately surrounding the switch"
        }
        let span = abs(target - opposite)
        let direction: CGFloat = target > opposite ? 1 : -1
        if after.contains(where: { ($0.height - opposite) * direction <= 1 }) {
            return "the first animation reached its original destination after interruption"
        }
        if abs(first.height - before.height) > span * 0.33 {
            return "the first sample jumped from \(before.height) to \(first.height)"
        }
        var furthest: CGFloat = 0
        var interiorSteps = 0
        var previous = before
        for sample in after {
            let elapsed = sample.time - previous.time
            let allowedStep = max(2, span * 2 * elapsed / 0.2 + 2)
            let change = (sample.height - previous.height) * direction
            let advancement = (sample.height - before.height) * direction
            if elapsed <= 0 || abs(change) > allowedStep {
                return "the height snapped from \(previous.height) to \(sample.height)"
            }
            if advancement < -span * 0.15 || (furthest > 1 && advancement < furthest - 1) {
                return "the post-switch height moved back toward the interrupted endpoint"
            }
            if advancement > 1 && change > 0.5 && abs(sample.height - target) > 1 {
                interiorSteps += 1
            }
            furthest = max(furthest, advancement)
            previous = sample
        }
        if interiorSteps < 2 || abs(last.height - target) > 1 {
            return "expected intermediate progress and the destination height \(target), got \(last.height)"
        }
        return nil
    }

    private static func require(_ condition: Bool, _ message: String) {
        guard condition else {
            print("FAIL: \(message)")
            exit(1)
        }
    }

    private static func click(topOffset: CGFloat, window: NSWindow) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(
                with: type, location: NSPoint(x: 220, y: 280 - topOffset), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ) {
                NSApplication.shared.postEvent(event, atStart: false)
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        try? await Task.sleep(for: .milliseconds(240))
    }
}
