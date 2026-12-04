import AppKit

@main @MainActor
private final class MacPopoverActivationTarget: NSObject, NSApplicationDelegate {
    private let channel: URL

    init(channel: URL) {
        self.channel = channel
    }

    static func main() {
        guard CommandLine.arguments.count == 2 else { exit(1) }
        let channel = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let app = NSApplication.shared
        guard app.setActivationPolicy(.regular) else { exit(1) }
        let target = MacPopoverActivationTarget(channel: channel)
        app.delegate = target
        withExtendedLifetime(target) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let app = NSApplication.shared
        let stop = channel.appendingPathComponent("stop")
        let stopped = channel.appendingPathComponent("stopped")
        let request = channel.appendingPathComponent("request")
        let files = FileManager.default
        let pid = ProcessInfo.processInfo.processIdentifier
        do {
            try Data("\(pid)\n".utf8).write(to: channel.appendingPathComponent("ready"), options: .atomic)
        } catch {
            log("INCONCLUSIVE: helper could not publish its AppKit launch handshake: \(error)")
            app.terminate(nil)
            return
        }
        log("TRACE: helper AppKit launch finished, pid=\(pid), active=\(app.isActive)")

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 260, height: 100),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Popover audit activation target"
        window.center()

        Task { @MainActor in
            defer {
                try? Data().write(to: stopped, options: .atomic)
                app.terminate(nil)
            }
            let deadline = ContinuousClock.now + .seconds(30)
            while !files.fileExists(atPath: request.path), !files.fileExists(atPath: stop.path), ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(20))
            }
            guard !files.fileExists(atPath: stop.path), files.fileExists(atPath: request.path) else { return }
            log("TRACE: helper requested AppKit activation")
            app.activate()
            let activationDeadline = ContinuousClock.now + .seconds(5)
            while !app.isActive, !files.fileExists(atPath: stop.path), ContinuousClock.now < activationDeadline {
                try? await Task.sleep(for: .milliseconds(20))
            }
            guard !files.fileExists(atPath: stop.path) else { return }
            guard app.isActive else {
                log("INCONCLUSIVE: helper did not become active after its cooperative request")
                return
            }
            window.makeKeyAndOrderFront(nil)
            log("TRACE: helper became active and ordered its own witness window")
            let shutdownDeadline = ContinuousClock.now + .seconds(10)
            while !files.fileExists(atPath: stop.path), ContinuousClock.now < shutdownDeadline {
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
    }

    private func log(_ message: String) {
        FileHandle.standardOutput.write(Data((message + "\n").utf8))
    }
}
