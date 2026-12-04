import AppKit
import SwiftUI

private enum AuditFailure: Error, CustomStringConvertible {
    case inconclusive(String)
    case regression(String)

    var description: String {
        switch self {
        case let .inconclusive(message): "INCONCLUSIVE: \(message)"
        case let .regression(message): "FAIL: \(message)"
        }
    }
}

@MainActor
private final class DialogJournal: ObservableObject {
    struct Close {
        let episode: Int
        let time: TimeInterval
    }

    struct Delivery {
        let time: TimeInterval
        let mounted: Bool
        let callbackCount: Int
    }

    @Published var presented = false {
        didSet {
            if !presented { print("CLOSE REQUEST episode=\(episode) accepted=\(oldValue)") }
            guard presented != oldValue else { return }
            if presented {
                episode += 1
                print("OPEN episode=\(episode)")
            } else {
                let time = ProcessInfo.processInfo.systemUptime
                closes.append(Close(episode: episode, time: time))
                print("CLOSE episode=\(episode) time=\(time)")
            }
        }
    }
    private(set) var episode = 0
    private(set) var closes: [Close] = []
    private(set) var callbacks: [Int] = []
    private(set) var callbacksWithMountedPanel: [Int] = []
    private(set) var callbacksWithStaleState: [Int] = []
    private(set) var rendered: [Int: [Bool]] = [:]
    private(set) var deliveries: [Int: Delivery] = [:]
    private(set) var escapeDeliveries: [Int: Delivery] = [:]
    private(set) var backgroundActions = 0
    var motionDisabled: Bool?
    var backgroundView: NSView?
    var panels: [Int: NSView] = [:]

    func openFromController() {
        guard !presented else { return }
        presented = true
    }

    func observed(_ value: Bool, episode: Int) {
        rendered[episode, default: []].append(value)
        print("SWIFTUI episode=\(episode) presented=\(value) time=\(ProcessInfo.processInfo.systemUptime)")
    }

    func dismissed(_ observedEpisode: Int) {
        callbacks.append(observedEpisode)
        let mounted = panelMounted(observedEpisode)
        if mounted { callbacksWithMountedPanel.append(observedEpisode) }
        if observedEpisode != episode || presented { callbacksWithStaleState.append(observedEpisode) }
        print("CALLBACK episode=\(observedEpisode) current=\(episode) presented=\(presented) "
              + "mounted=\(mounted) time=\(ProcessInfo.processInfo.systemUptime)")
    }

    func recordPointer(_ event: NSEvent) {
        let mounted = panelMounted(episode)
        let time = ProcessInfo.processInfo.systemUptime
        deliveries[event.eventNumber] = Delivery(time: time, mounted: mounted, callbackCount: callbacks.count)
        print("POINTER number=\(event.eventNumber) episode=\(episode) mounted=\(mounted) "
              + "callbacks=\(callbacks.count) time=\(time)")
    }

    func recordKey(_ event: NSEvent, in window: NSWindow) {
        let time = ProcessInfo.processInfo.systemUptime
        if event.keyCode == 53, event.type == .keyDown {
            let mounted = panelMounted(episode)
            escapeDeliveries[episode] = Delivery(time: time, mounted: mounted, callbackCount: callbacks.count)
            print("ESCAPE episode=\(episode) mounted=\(mounted) callbacks=\(callbacks.count) time=\(time)")
        }
        print("KEY code=\(event.keyCode) type=\(event.type.rawValue) episode=\(episode) "
              + "presented=\(presented) time=\(time) queuedAt=\(event.timestamp)")
        traceResponder("key delivery", in: window)
    }

    func traceResponder(_ stage: String, in window: NSWindow) {
        let responder = window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"
        print("RESPONDER \(stage) episode=\(episode) window=\(window.windowNumber) key=\(window.isKeyWindow) "
              + "active=\(NSApplication.shared.isActive) responder=\(responder) isWindow=\(window.firstResponder === window) "
              + "isContent=\(window.firstResponder === window.contentView) time=\(ProcessInfo.processInfo.systemUptime)")
    }

    func recordBackground() {
        backgroundActions += 1
        print("BACKGROUND actions=\(backgroundActions) episode=\(episode) time=\(ProcessInfo.processInfo.systemUptime)")
    }

    func panelMounted(_ episode: Int) -> Bool {
        guard let panel = panels[episode] else { return false }
        return panel.window != nil && panel.superview != nil && !panel.isHiddenOrHasHiddenAncestor
    }
}

private struct DialogExitFixture: View {
    @ObservedObject var journal: DialogJournal
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let episode = journal.episode
        VStack {
            HStack {
                Button("Background action", action: journal.recordBackground)
                    .background(WindowWitness { journal.backgroundView = $0 })
                Spacer()
            }
            Spacer()
        }
        .padding(24)
        .frame(width: 560, height: 420)
        .onChange(of: reduceMotion, initial: true) { _, value in journal.motionDisabled = value }
        .onChange(of: journal.presented) { _, value in journal.observed(value, episode: episode) }
        .modifier(Dialog(isPresented: $journal.presented, title: "Dialog exit audit", presentation: .centered,
                         onDismiss: { journal.dismissed(episode) }) {
            Text("Presented content").frame(height: 60)
                .background(WindowWitness { journal.panels[episode] = $0 })
        })
        .shadcnTheme(Theme(preset: .nova))
    }
}

private struct WindowWitness: NSViewRepresentable {
    let observe: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = PassiveWitness()
        observe(view)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { observe(view) }

    private final class PassiveWitness: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

@main
@available(macOS 14, *)
private struct MacDialogExitAudit {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let journal = DialogJournal()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: DialogExitFixture(journal: journal))
        window.center()
        app.activate()
        window.makeKeyAndOrderFront(nil)
        // Only this validation window can receive F6 to simulate the caller reopening the binding.
        let monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .leftMouseDown, .leftMouseUp]) {
            event in
            guard event.window === window else { return event }
            if (event.type == .keyDown || event.type == .keyUp) && (event.keyCode == 53 || event.keyCode == 97) {
                journal.recordKey(event, in: window)
            }
            if event.type == .keyDown, event.keyCode == 97 {
                journal.openFromController()
                return nil
            }
            if (event.type == .leftMouseDown || event.type == .leftMouseUp), event.eventNumber >= 6000 {
                journal.recordPointer(event)
            }
            return event
        }
        Task { @MainActor in
            do {
                NSRunningApplication.current.activate(options: [.activateAllWindows])
                window.makeKeyAndOrderFront(nil)
                try await wait("audit window is not key") { window.isKeyWindow && journal.backgroundView?.window === window }
                let systemReduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                print("SYSTEM Reduce Motion=\(systemReduceMotion)")
                try await wait("SwiftUI did not report the Reduce Motion environment") {
                    journal.motionDisabled != nil
                }
                print("SWIFTUI Reduce Motion=\(journal.motionDisabled == true)")
                guard !systemReduceMotion, journal.motionDisabled == false else {
                    throw AuditFailure.inconclusive("Reduce Motion is enabled; no animated exit measured")
                }
                switch CommandLine.arguments.dropFirst().first {
                case "background": try await auditBackground(journal, window, app)
                case "stable-escape": try await auditStableEscape(journal, window, app)
                case "reversal": try await auditReversal(journal, window, app, handoff: false)
                case "reversal-handoff": try await auditReversal(journal, window, app, handoff: true)
                default: throw AuditFailure.inconclusive("Specify background, stable-escape, reversal, or reversal-handoff")
                }
                if let monitor { NSEvent.removeMonitor(monitor) }
                exit(0)
            } catch {
                print(error)
                if let monitor { NSEvent.removeMonitor(monitor) }
                exit(1)
            }
        }
        app.run()
    }

    @MainActor
    private static func wait(_ message: String, until deadline: TimeInterval? = nil,
                             for predicate: () -> Bool) async throws {
        let limit = deadline ?? ProcessInfo.processInfo.systemUptime + 2
        while !predicate() {
            guard ProcessInfo.processInfo.systemUptime < limit else { throw AuditFailure.inconclusive(message) }
            try await Task.sleep(for: .milliseconds(3))
        }
    }

    @MainActor
    private static func postKey(_ code: UInt16, characters: String, _ window: NSWindow, _ app: NSApplication) throws {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                                              timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil,
                                              characters: characters, charactersIgnoringModifiers: characters,
                                              isARepeat: false, keyCode: code) else {
                throw AuditFailure.inconclusive("AppKit did not construct the native key event")
            }
            app.postEvent(event, atStart: false)
        }
    }

    @MainActor
    private static func postClick(_ point: NSPoint, number: Int, _ window: NSWindow, _ app: NSApplication) throws {
        for (offset, type) in [NSEvent.EventType.leftMouseDown, .leftMouseUp].enumerated() {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil,
                                                eventNumber: number + offset, clickCount: 1,
                                                pressure: type == .leftMouseDown ? 1 : 0) else {
                throw AuditFailure.inconclusive("AppKit did not construct the native pointer event")
            }
            app.postEvent(event, atStart: false)
        }
    }

    @MainActor
    private static func open(_ episode: Int, _ journal: DialogJournal, _ window: NSWindow, _ app: NSApplication,
                             before deadline: TimeInterval? = nil) async throws {
        try postKey(97, characters: "\u{F709}", window, app)
        try await wait("SwiftUI did not render open episode \(episode)", until: deadline) {
            journal.rendered[episode]?.contains(true) == true && journal.panelMounted(episode)
        }
    }

    @MainActor
    private static func auditBackground(_ journal: DialogJournal, _ window: NSWindow, _ app: NSApplication) async throws {
        guard let target = journal.backgroundView, target.window === window, !target.bounds.isEmpty else {
            throw AuditFailure.inconclusive("Missing native background button coordinates")
        }
        let point = target.convert(NSPoint(x: target.bounds.midX, y: target.bounds.midY), to: nil)
        try postClick(point, number: 6000, window, app)
        try await wait("Native baseline click did not activate the background button") { journal.backgroundActions == 1 }
        let backdrop = NSPoint(x: 8, y: 8)

        for episode in 1...3 {
            let original = journal.backgroundActions
            let previousCallbacks = journal.callbacks.count
            try await open(episode, journal, window, app)
            try await Task.sleep(for: .milliseconds(140))
            try postClick(backdrop, number: 6010 + episode * 10, window, app)
            try await wait("The native backdrop click did not close episode \(episode)") {
                journal.closes.last?.episode == episode
            }
            guard let close = journal.closes.last else { throw AuditFailure.inconclusive("Missing close timestamp") }
            let delay = max(0, close.time + 0.045 - ProcessInfo.processInfo.systemUptime)
            try await Task.sleep(for: .seconds(delay))
            let sample = 6012 + episode * 10
            try postClick(point, number: sample, window, app)
            try await wait("Missing actual AppKit dispatch of the background click") {
                journal.deliveries[sample] != nil && journal.deliveries[sample + 1] != nil
            }
            let witnessed = [sample, sample + 1].compactMap { journal.deliveries[$0] }.allSatisfy {
                $0.mounted && $0.callbackCount == previousCallbacks && (0.020...0.095).contains($0.time - close.time)
            }
            try await wait("The closed Dialog did not complete") {
                journal.callbacks.count > previousCallbacks && !journal.panelMounted(episode)
            }
            guard journal.callbacks == Array(1...episode), journal.callbacksWithStaleState.isEmpty,
                  journal.callbacksWithMountedPanel.isEmpty else {
                throw AuditFailure.regression("Expected exactly one callback for each closed episode: \(journal.callbacks)")
            }
            if witnessed {
                guard journal.backgroundActions == original else {
                    throw AuditFailure.regression("Native click activated background while the outgoing panel was mounted")
                }
                try postClick(point, number: 6080, window, app)
                try await wait("Native click did not reach background after completion") {
                    journal.backgroundActions == original + 1
                }
                print("PASS: measured mid-exit background click was blocked and the post-exit click activated")
                return
            }
            print("TIMING: missed native mid-exit witness for episode \(episode)")
        }
        throw AuditFailure.inconclusive("No background down/up reached the mounted panel before completion after three trials")
    }

    @MainActor
    private static func auditStableEscape(_ journal: DialogJournal, _ window: NSWindow, _ app: NSApplication) async throws {
        try await open(1, journal, window, app)
        try await Task.sleep(for: .milliseconds(140))
        journal.traceResponder("before stable Escape", in: window)
        try postKey(53, characters: "\u{1b}", window, app)
        try await wait("The audit window did not receive its stable native Escape") { journal.escapeDeliveries[1] != nil }
        try await wait("The settled panel did not close and complete after native Escape") { !journal.callbacks.isEmpty }
        try await Task.sleep(for: .milliseconds(200))
        guard journal.callbacks == [1], journal.closes.map(\.episode) == [1], !journal.presented, !journal.panelMounted(1),
              journal.callbacksWithMountedPanel.isEmpty, journal.callbacksWithStaleState.isEmpty else {
            throw AuditFailure.regression("Settled native Escape did not close exactly once after removal")
        }
        print("PASS: stable native Escape closed the same centered Dialog fixture exactly once")
    }

    @MainActor
    private static func auditReversal(_ journal: DialogJournal, _ window: NSWindow, _ app: NSApplication,
                                      handoff: Bool) async throws {
        try await open(1, journal, window, app)
        try await Task.sleep(for: .milliseconds(140))
        try postClick(NSPoint(x: 8, y: 8), number: 6100, window, app)
        try await wait("The native backdrop click did not request the first close") { journal.closes.count == 1 }
        let firstClose = journal.closes[0].time
        let endOfFirstExit = firstClose + 0.095
        try await wait("The first close never rendered before its exit deadline", until: endOfFirstExit) {
            journal.rendered[1]?.contains(false) == true
        }
        guard journal.panelMounted(1), journal.callbacks.isEmpty else {
            throw AuditFailure.inconclusive("The first exit was already complete before native F6 could reopen")
        }
        journal.traceResponder("before reopening", in: window)
        if handoff {
            guard window.isKeyWindow, app.isActive,
                  let content = window.contentView, content.window === window else {
                throw AuditFailure.inconclusive("The interrupted exit did not have active, key hosting content")
            }
            if window.firstResponder === window {
                guard window.makeFirstResponder(content), window.firstResponder === content else {
                    throw AuditFailure.inconclusive("AppKit did not hand the key window responder back to its mounted content")
                }
                journal.traceResponder("after diagnostic content handoff", in: window)
            } else if window.firstResponder === content {
                journal.traceResponder("hosting content already first responder", in: window)
            } else {
                throw AuditFailure.inconclusive("The interrupted exit had neither the window nor its hosting content as first responder")
            }
        }
        try await open(2, journal, window, app, before: endOfFirstExit)
        guard journal.callbacks.isEmpty else {
            throw AuditFailure.regression("Superseded episode called onDismiss when the next panel was open")
        }
        journal.traceResponder("before reversed Escape; deadline=\(endOfFirstExit)", in: window)
        try postKey(53, characters: "\u{1b}", window, app)
        do {
            try await wait("The reopened panel did not accept its native Escape before the first exit deadline",
                           until: endOfFirstExit) { journal.closes.count == 2 }
        } catch {
            journal.traceResponder("reversed Escape deadline reached", in: window)
            if let delivery = journal.escapeDeliveries[2], delivery.time < endOfFirstExit, delivery.mounted {
                throw AuditFailure.regression("Native Escape reached the reopened Dialog before the deadline but made no close request")
            }
            throw AuditFailure.inconclusive("No native Escape delivery to the mounted reopened Dialog was witnessed before the deadline")
        }
        guard journal.closes.map(\.episode) == [1, 2], journal.closes[1].time < endOfFirstExit else {
            throw AuditFailure.inconclusive("The two accepted close requests did not overlap the first exit")
        }
        guard let delivery = journal.escapeDeliveries[2], delivery.mounted, delivery.callbackCount == 0,
              firstClose < delivery.time, delivery.time <= journal.closes[1].time else {
            throw AuditFailure.inconclusive("The second accepted close could not be attributed to an Escape delivered to the mounted Dialog")
        }
        // SwiftUI can coalesce this false onChange with the immediately preceding reopen. The
        // accepted binding write, native panel removal and current closed callback prove this close.
        try await wait("The final panel did not detach from its native window") { !journal.panelMounted(2) }
        do {
            try await wait("The final close did not complete") { !journal.callbacks.isEmpty }
        } catch {
            throw AuditFailure.regression("Final close detached the native panel without calling onDismiss")
        }
        try await Task.sleep(for: .milliseconds(200))
        guard journal.callbacks == [2] else {
            throw AuditFailure.regression("Expected only the final episode to call onDismiss: \(journal.callbacks)")
        }
        guard !journal.presented, !journal.panelMounted(2), journal.callbacksWithMountedPanel.isEmpty,
              journal.callbacksWithStaleState.isEmpty else {
            throw AuditFailure.regression("The final callback arrived while its episode was stale, open, or still mounted")
        }
        let observedClose = journal.rendered[2]?.contains(false) == true
        print("FINAL CLOSE episode=2 bindingClosed=\(!journal.presented) panelMounted=\(journal.panelMounted(2)) "
              + "swiftUIObservedClose=\(observedClose) callbacks=\(journal.callbacks)")
        print("PASS: native backdrop / F6 / Escape closed, reopened and removed the Dialog; only episode 2 delivered onDismiss")
    }
}
