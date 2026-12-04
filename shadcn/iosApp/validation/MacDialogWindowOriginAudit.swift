import AppKit
import SwiftUI

@MainActor
private final class DialogOriginProbe: NSObject, ObservableObject, NSTextFieldDelegate {
    @Published var presented = true
    var mounted = false
    var dismissals = 0
    var closeRequests = 0
    var editingEnds = 0
    var witnessedOrigin = false
    weak var origin: NSWindow?
    weak var destination: NSWindow?
    weak var editor: NSTextView?
    let backdropPoint = NSPoint(x: 10, y: 10)

    var binding: Binding<Bool> {
        Binding(get: { self.presented }, set: { self.setPresented($0) })
    }

    private func setPresented(_ value: Bool) {
        if !value {
            closeRequests += 1
            let event = NSApp.currentEvent
            let keyWindow = NSApp.keyWindow
            let pointer = event?.type == .leftMouseDown || event?.type == .leftMouseUp
            let originMatches = origin != nil && event?.window === origin
            let keyMatches = destination != nil && keyWindow === destination
            let editorIsActive = editor?.isFieldEditor == true && destination?.firstResponder === editor
            witnessedOrigin = pointer && originMatches && keyMatches && editorIsActive
                && event?.locationInWindow == backdropPoint && origin?.isKeyWindow == false
            print("TRACE: close setter event=\(String(describing: event?.type)) eventWindow=\(event?.windowNumber ?? -1) origin=\(origin?.windowNumber ?? -1) keyWindow=\(keyWindow?.windowNumber ?? -1) editorWindow=\(destination?.windowNumber ?? -1) editorActive=\(editorIsActive) location=\(String(describing: event?.locationInWindow))")
        }
        presented = value
    }

    func controlTextDidEndEditing(_ notification: Notification) { editingEnds += 1 }
}

private final class PassiveDialogPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class ClickThroughHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class EditingWindowContent: NSView {
    override var acceptsFirstResponder: Bool { true }
}

private struct DialogOriginFixture: View {
    @ObservedObject var probe: DialogOriginProbe

    var body: some View {
        Color.clear.frame(width: 360, height: 270)
            .modifier(Dialog(isPresented: probe.binding, title: "Passive Dialog", presentation: .centered,
                             onDismiss: { probe.dismissals += 1 }) {
                Text("Click the backdrop").onAppear { probe.mounted = true }
            }.showCloseButton(false))
            .shadcnTheme(Theme(preset: .nova))
    }
}

@main @MainActor
private enum MacDialogWindowOriginAudit {
    static func main() {
        let expectGlobalCapture = CommandLine.arguments.contains("--expect-global-capture")
        let app = NSApplication.shared
        let probe = DialogOriginProbe()
        app.setActivationPolicy(.regular)
        guard let screen = NSScreen.main?.visibleFrame, screen.width >= 760 else {
            inconclusive("A visible desktop wide enough for two independent windows is required")
        }
        let destination = NSWindow(
            contentRect: NSRect(x: screen.midX + 20, y: screen.midY - 75, width: 300, height: 150),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        destination.title = "Unrelated field editor"
        let root = EditingWindowContent(frame: NSRect(x: 0, y: 0, width: 300, height: 150))
        let field = NSTextField(frame: NSRect(x: 30, y: 62, width: 240, height: 24))
        field.isEditable = true
        field.isSelectable = true
        field.isEnabled = true
        field.delegate = probe
        root.addSubview(field)
        destination.contentView = root
        destination.initialFirstResponder = root
        probe.destination = destination

        let origin = PassiveDialogPanel(
            contentRect: NSRect(x: screen.midX - 380, y: screen.midY - 135, width: 360, height: 270),
            styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false
        )
        origin.title = "Dialog event origin"
        origin.isFloatingPanel = true
        origin.becomesKeyOnlyIfNeeded = true
        origin.contentView = ClickThroughHost(rootView: DialogOriginFixture(probe: probe))
        probe.origin = origin

        Task { @MainActor in
            app.activate()
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            destination.makeKeyAndOrderFront(nil)
            guard await wait({ app.isRunning && app.isActive && app.keyWindow === destination
                && destination.isVisible && field.window === destination }) else {
                inconclusive("The application event loop or mounted key field window did not become ready")
            }
            traceEditor("window ready", field: field, in: destination, probe: probe)

            let preflightEditor = await openEditor("preflight", field: field, in: destination, probe: probe)
            key(7, "x", in: destination)
            let typed = await wait({ preflightEditor.string == "preflightx" })
            traceEditor("preflight native X", field: field, in: destination, probe: probe)
            guard typed, destination.firstResponder === preflightEditor, probe.editingEnds == 0 else {
                inconclusive("Preflight native X did not edit the active field editor")
            }
            let replaced = destination.makeFirstResponder(root)
            let ended = await wait({ destination.firstResponder === root && field.currentEditor() == nil
                && probe.editingEnds == 1 && field.stringValue == "preflightx" })
            traceEditor("preflight responder replacement accepted=\(replaced)", field: field, in: destination, probe: probe)
            guard replaced, ended else {
                inconclusive("Preflight responder replacement did not end and commit the edited field exactly once")
            }

            probe.editingEnds = 0
            let editor = await openEditor("seed", field: field, in: destination, probe: probe)
            probe.editor = editor
            origin.orderFrontRegardless()
            guard await wait({ origin.isVisible && probe.mounted }), !origin.isKeyWindow,
                  app.keyWindow === destination, destination.firstResponder === editor else {
                inconclusive("Showing the passive Dialog changed key-window or editing ownership")
            }
            key(7, "x", in: destination)
            guard await wait({ editor.string == "seedx" }), destination.firstResponder === editor,
                  probe.editingEnds == 0 else {
                inconclusive("The unrelated editor did not accept a native key before the click")
            }
            print("TRACE: native X reached the active editor in the separate key window")

            click(probe.backdropPoint, in: origin)
            guard await wait({ probe.closeRequests > 0 }), probe.witnessedOrigin else {
                inconclusive("The close binding did not witness a mouse event from the non-key Dialog while the unrelated window was editing")
            }
            guard await wait({ probe.dismissals == 1 }), !probe.presented, probe.closeRequests == 1,
                  app.keyWindow === destination, !origin.isKeyWindow else {
                fail("The witnessed click did not dismiss exactly once while preserving key-window ownership")
            }

            if expectGlobalCapture {
                guard destination.firstResponder === root, field.currentEditor() == nil,
                      probe.editingEnds == 1, field.stringValue == "seedx" else {
                    fail("The key-window capture counterfactual did not terminate the proven unrelated editor")
                }
                print("PASS: key-window capture terminates the unrelated native editor")
            } else {
                guard destination.firstResponder === editor, field.currentEditor() === editor, probe.editingEnds == 0 else {
                    fail("Backdrop dismissal terminated the unrelated native editor")
                }
                key(16, "y", in: destination)
                guard await wait({ editor.string == "seedxy" }), destination.firstResponder === editor,
                      field.currentEditor() === editor, probe.editingEnds == 0,
                      probe.dismissals == 1, probe.closeRequests == 1 else {
                    fail("The very same unrelated native editor did not accept Y after dismissal")
                }
                print("PASS: event-window capture preserves the same unrelated editor and its next native key")
            }
            exit(0)
        }
        app.run()
    }

    private static func openEditor(_ value: String, field: NSTextField, in window: NSWindow,
                                   probe: DialogOriginProbe) async -> NSTextView {
        field.stringValue = value
        let center = NSPoint(x: field.bounds.midX, y: field.bounds.midY)
        click(field.convert(center, to: nil), in: window)
        let focused = await wait({
            guard let editor = field.currentEditor() as? NSTextView else { return false }
            return editor.isFieldEditor && window.firstResponder === editor && editor.string == value
        })
        traceEditor("\(value) native click", field: field, in: window, probe: probe)
        guard focused, let editor = field.currentEditor() as? NSTextView else {
            inconclusive("A native field click did not start the \(value) editor session")
        }
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        return editor
    }

    private static func traceEditor(_ phase: String, field: NSTextField, in window: NSWindow, probe: DialogOriginProbe) {
        let editor = field.currentEditor() as? NSTextView
        let responder = window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"
        print("TRACE: \(phase) key=\(window.isKeyWindow) editable=\(field.isEditable) selectable=\(field.isSelectable) enabled=\(field.isEnabled) responder=\(responder) fieldEditor=\(editor?.isFieldEditor == true) activeEditor=\(editor != nil && window.firstResponder === editor) endNotifications=\(probe.editingEnds) value=\(field.stringValue) editorText=\(editor?.string ?? "nil")")
    }

    private static func click(_ point: NSPoint, in window: NSWindow) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: type == .leftMouseDown ? 1 : 0
            ) else { inconclusive("AppKit could not construct the native backdrop click") }
            NSApp.postEvent(event, atStart: false)
        }
    }

    private static func key(_ code: UInt16, _ text: String, in window: NSWindow) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: text,
                charactersIgnoringModifiers: text, isARepeat: false, keyCode: code
            ) else { inconclusive("AppKit could not construct native key \(text)") }
            NSApp.postEvent(event, atStart: false)
        }
    }

    private static func wait(_ fulfilled: @MainActor () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(4)
        while !fulfilled(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(25))
        }
        return fulfilled()
    }

    private static func inconclusive(_ message: String) -> Never {
        print("INCONCLUSIVE: \(message)")
        exit(2)
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL: \(message)")
        exit(1)
    }
}
