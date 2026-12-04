import AppKit

@main @MainActor
private final class MacPopoverActivationTarget: NSObject, NSApplicationDelegate {
    private let channel: URL

    init(channel: URL) {
        self.channel = channel
    }

    static func main() {
        guard let path = activationChannel(in: CommandLine.arguments) else {
            FileHandle.standardError.write(Data("INCONCLUSIVE: missing --activation-channel path\n".utf8))
            exit(1)
        }
        let channel = URL(fileURLWithPath: path, isDirectory: true)
        let target = MacPopoverActivationTarget(channel: channel)
        let pid = ProcessInfo.processInfo.processIdentifier
        target.log("TRACE: activation target entered Swift main, pid=\(pid)")
        do {
            try Data("\(pid)\n".utf8).write(to: channel.appendingPathComponent("entered"), options: .atomic)
        } catch {
            target.log("INCONCLUSIVE: activation target could not report process entry: \(error)")
            exit(1)
        }
        let app = NSApplication.shared
        let startupPolicy = app.activationPolicy()
        let requestedRegularPolicy = startupPolicy == .regular || app.setActivationPolicy(.regular)
        target.log("TRACE: helper policy at entry=\(startupPolicy.rawValue), accepted=\(requestedRegularPolicy), current=\(app.activationPolicy().rawValue)")
        app.delegate = target
        withExtendedLifetime(target) { app.run() }
    }

    private static func activationChannel(in arguments: [String]) -> String? {
        guard let option = arguments.firstIndex(of: "--activation-channel"),
              let path = arguments.dropFirst(option + 1).first, path.hasPrefix("/") else { return nil }
        return path
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let app = NSApplication.shared
        // LaunchServices can establish the policy later than NSApplication.shared.
        // Its setter result is not evidence of foreground activation.
        if app.activationPolicy() != .regular {
            let requestedRegularPolicy = app.setActivationPolicy(.regular)
            log("TRACE: helper policy after launch accepted=\(requestedRegularPolicy), current=\(app.activationPolicy().rawValue)")
        }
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
            log("TRACE: helper became active and ordered its own witness window, key=\(window.isKeyWindow), frontmost=\(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1)")
            let shutdownDeadline = ContinuousClock.now + .seconds(10)
            while !files.fileExists(atPath: stop.path), ContinuousClock.now < shutdownDeadline {
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        log("TRACE: helper AppKit didBecomeActive, frontmost=\(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1)")
    }

    func applicationDidResignActive(_ notification: Notification) {
        log("TRACE: helper AppKit didResignActive, frontmost=\(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1)")
    }

    private func log(_ message: String) {
        FileHandle.standardOutput.write(Data("\(message) uptime=\(ProcessInfo.processInfo.systemUptime)\n".utf8))
    }
}
