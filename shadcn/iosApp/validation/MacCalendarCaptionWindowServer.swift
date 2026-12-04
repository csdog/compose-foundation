import AppKit
import CoreFoundation
import CoreGraphics

@MainActor
final class CaptionWindowServerKey {
    private let process = Process()
    private let receipt: URL
    private let code: UInt16

    init(code: UInt16) {
        self.code = code
        let nonce = Int64.random(in: 1...Int64.max)
        receipt = FileManager.default.temporaryDirectory.appendingPathComponent("calendar-key-\(UUID().uuidString)")
        guard let executable = Bundle.main.executableURL else { captionInputInconclusive("missing keyboard helper") }
        process.executableURL = executable
        process.arguments = ["--send-window-server-key", String(ProcessInfo.processInfo.processIdentifier),
                             String(code), String(nonce), receipt.path]
        process.standardOutput = FileHandle.standardOutput
        process.standardError = FileHandle.standardError
        do {
            try process.run()
        } catch {
            captionInputInconclusive("could not launch keyboard helper: \(error)")
        }
    }

    var isRunning: Bool { process.isRunning }
    var failed: Bool { !process.isRunning && process.terminationStatus != 0 }

    func observedKeyDown() async -> TimeInterval {
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        while process.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        defer { try? FileManager.default.removeItem(at: receipt) }
        guard !process.isRunning, !failed,
              let value = try? String(contentsOf: receipt, encoding: .utf8), let timestamp = UInt64(value) else {
            captionInputInconclusive("no complete WindowServer receipt for key code \(code)")
        }
        return Double(timestamp) / 1_000_000_000
    }

    static func preflight(target: pid_t) {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target else {
            captionInputInconclusive("Calendar audit is not the frontmost GUI application")
        }
        guard CGPreflightPostEventAccess(), CGPreflightListenEventAccess() else {
            captionInputInconclusive("WindowServer keyboard posting or listening permission is unavailable")
        }
    }

    static func sendFromHelper(_ arguments: [String]) -> Never {
        guard arguments.count == 6, let target = pid_t(arguments[2]), let code = UInt16(arguments[3]),
              [0, 36, 53, 125, 126].contains(code), let nonce = Int64(arguments[4]) else {
            captionInputInconclusive("invalid keyboard helper arguments")
        }
        preflight(target: target)
        let witness = CaptionKeyTapWitness(target: target, code: code, nonce: nonce)
        let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue) | (CGEventMask(1) << CGEventType.keyUp.rawValue)
        guard let tap = CGEvent.tapCreate(tap: .cgAnnotatedSessionEventTap, place: .tailAppendEventTap,
                                          options: .listenOnly, eventsOfInterest: mask,
                                          callback: captionKeyTapCallback,
                                          userInfo: Unmanaged.passUnretained(witness).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            captionInputInconclusive("could not install a listen-only annotated keyboard tap")
        }
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, CFRunLoopMode.defaultMode)
        CGEvent.tapEnable(tap: tap, enable: true)
        guard CGEvent.tapIsEnabled(tap: tap) else { captionInputInconclusive("annotated keyboard tap is not enabled") }
        preflight(target: target)
        for isDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: isDown) else {
                captionInputInconclusive("could not construct keyboard event \(code)")
            }
            event.setIntegerValueField(.eventSourceUserData, value: nonce)
            event.post(tap: .cghidEventTap)
        }

        let deadline = ProcessInfo.processInfo.systemUptime + 1.5
        while !witness.complete && ProcessInfo.processInfo.systemUptime < deadline {
            CFRunLoopRunInMode(CFRunLoopMode.defaultMode, 0.05, false)
        }
        CGEvent.tapEnable(tap: tap, enable: false)
        CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, CFRunLoopMode.defaultMode)
        guard witness.complete, let timestamp = witness.down else {
            captionInputInconclusive("annotated tap did not witness keyDown and keyUp for code \(code), "
                                     + "target PID \(target), observed PIDs \(witness.routedPIDs.sorted())")
        }
        do {
            try String(timestamp).write(to: URL(fileURLWithPath: arguments[5]), atomically: true, encoding: .utf8)
        } catch {
            captionInputInconclusive("could not write keyboard observation: \(error)")
        }
        print("TRACE: WindowServer witnessed keyDown and keyUp code=\(code) target=\(target) downNs=\(timestamp)")
        exit(0)
    }
}

private final class CaptionKeyTapWitness {
    let target: pid_t
    let code: UInt16
    let nonce: Int64
    var down: UInt64?
    var up: UInt64?
    var routedPIDs: Set<Int64> = []

    init(target: pid_t, code: UInt16, nonce: Int64) {
        self.target = target
        self.code = code
        self.nonce = nonce
    }

    var complete: Bool {
        guard let down, let up else { return false }
        return up >= down
    }
}

private let captionKeyTapCallback: CGEventTapCallBack = { _, type, event, context in
    if type == .keyDown || type == .keyUp, let context {
        let witness = Unmanaged<CaptionKeyTapWitness>.fromOpaque(context).takeUnretainedValue()
        if event.getIntegerValueField(.eventSourceUserData) == witness.nonce,
           event.getIntegerValueField(.keyboardEventKeycode) == Int64(witness.code) {
            let target = event.getIntegerValueField(.eventTargetUnixProcessID)
            witness.routedPIDs.insert(target)
            if target == Int64(witness.target) {
                if type == .keyDown { witness.down = event.timestamp }
                if type == .keyUp { witness.up = event.timestamp }
            }
        }
    }
    return Unmanaged.passUnretained(event)
}

@MainActor
func captionInputInconclusive(_ message: String) -> Never {
    print("INCONCLUSIVE: \(message)")
    exit(2)
}
