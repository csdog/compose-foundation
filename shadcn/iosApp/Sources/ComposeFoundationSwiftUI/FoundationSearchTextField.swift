#if os(iOS)
import UIKit

final class FoundationSearchTextField: UITextField, UITextFieldDelegate {
    var activatesOnAttach = false
    var writeQuery: ((String) -> Void)?
    var move: ((Int) -> Bool)?
    var submit: (() -> Void)?
    var dismiss: (() -> Void)?

    #if CHOICE_KEY_TRACE
    override func layoutSubviews() {
        super.layoutSubviews()
        guard let window, !bounds.isEmpty else { return }
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let location = convert(center, to: window.screen.coordinateSpace)
        ChoiceKeyTrace.record("search center=\(location.x),\(location.y)")
    }

    func textFieldDidBeginEditing(_ textField: UITextField) {
        ChoiceKeyTrace.record("search editing began")
    }
    #endif

    override func didMoveToWindow() {
        super.didMoveToWindow()
        #if CHOICE_KEY_TRACE
        ChoiceKeyTrace.record("search attached=\(window != nil)")
        if window != nil { ChoiceIMETrace.watch(self, role: "combobox") }
        #endif
        guard activatesOnAttach, window != nil, !UIAccessibility.isVoiceOverRunning else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, window != nil else { return }
            becomeFirstResponder()
            #if CHOICE_KEY_TRACE
            ChoiceKeyTrace.record("search first responder=\(isFirstResponder)")
            #endif
        }
    }

    override var keyCommands: [UIKeyCommand]? {
        #if CHOICE_KEY_TRACE
        ChoiceKeyTrace.record("keyCommands first responder=\(isFirstResponder) marked=\(markedTextRange != nil)")
        #endif
        guard markedTextRange == nil else { return super.keyCommands }
        var inputs = [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow, "\r"]
        if dismiss != nil { inputs.append(UIKeyCommand.inputEscape) }
        return inputs.map { input in
            let command = UIKeyCommand(input: input, modifierFlags: [], action: #selector(handleCommand(_:)))
            if #available(iOS 15, *) {
                command.wantsPriorityOverSystemBehavior = true
            }
            return command
        }
    }

    @objc private func handleCommand(_ command: UIKeyCommand) {
        #if CHOICE_KEY_TRACE
        ChoiceKeyTrace.record("command scalars=\(command.input?.unicodeScalars.map(\.value) ?? [])")
        #endif
        guard markedTextRange == nil else { return }
        switch command.input {
        case UIKeyCommand.inputUpArrow: _ = move?(-1)
        case UIKeyCommand.inputDownArrow: _ = move?(1)
        case "\r": submit?()
        case UIKeyCommand.inputEscape: dismiss?()
        default: break
        }
    }

    @objc func updateQuery() { writeQuery?(text ?? "") }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        #if CHOICE_KEY_TRACE
        ChoiceKeyTrace.record("textFieldShouldReturn")
        #endif
        submit?()
        return false
    }
}

#if CHOICE_KEY_TRACE
@MainActor
enum ChoiceIMETrace {
    static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("--choice-ime-interaction")
    }

    private static weak var field: UITextField?
    private static var fieldRole = ""
    private static var timer: Timer?
    private static var lastSnapshot: String?

    static func watch(_ textField: UITextField, role: String) {
        guard isEnabled else { return }
        field = textField
        fieldRole = role
        if timer == nil {
            let observer = Timer(timeInterval: 0.05, repeats: true) { _ in
                MainActor.assumeIsolated { sample() }
            }
            RunLoop.main.add(observer, forMode: .common)
            timer = observer
        }
        sample()
    }

    private static func sample() {
        let language = field?.textInputMode?.primaryLanguage ?? "none"
        let focused = field?.isFirstResponder == true
        let attached = field?.window != nil
        let marked = field?.markedTextRange?.isEmpty == false
        let snapshot = "ime state \(fieldRole) \(language) \(attached) \(focused) \(marked) \(field?.text ?? "")"
        guard snapshot != lastSnapshot else { return }
        lastSnapshot = snapshot
        ChoiceKeyTrace.record(snapshot)
    }
}

@MainActor
enum ChoiceKeyTrace {
    private static var lastMessage: String?

    static func record(_ message: String) {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("--choice-groups-interaction") || ChoiceIMETrace.isEnabled,
              message != lastMessage,
              let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return
        }
        lastMessage = message
        let log = documents.appendingPathComponent("choice-key-events.log")
        let entry = Data("\(message)\n".utf8)
        do {
            if FileManager.default.fileExists(atPath: log.path) {
                let handle = try FileHandle(forWritingTo: log)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: entry)
            } else {
                try entry.write(to: log)
            }
        } catch {
            NSLog("Choice key audit log write failed: %@", String(describing: error))
        }
    }
}
#endif
#endif
