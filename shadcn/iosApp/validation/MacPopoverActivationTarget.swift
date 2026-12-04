import AppKit

@main @MainActor
private enum MacPopoverActivationTarget {
    static func main() {
        guard CommandLine.arguments.count == 2 else { exit(1) }
        let request = URL(fileURLWithPath: CommandLine.arguments[1])
        let app = NSApplication.shared
        guard app.setActivationPolicy(.regular) else { exit(1) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 260, height: 100),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Popover audit activation target"
        window.center()

        Task { @MainActor in
            let deadline = ContinuousClock.now + .seconds(30)
            while !FileManager.default.fileExists(atPath: request.path), ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(20))
            }
            guard FileManager.default.fileExists(atPath: request.path) else { exit(2) }
            log("TRACE: helper requested AppKit activation")
            app.activate()
            let activationDeadline = ContinuousClock.now + .seconds(5)
            while !app.isActive, ContinuousClock.now < activationDeadline {
                try? await Task.sleep(for: .milliseconds(20))
            }
            guard app.isActive else {
                log("INCONCLUSIVE: helper did not become active after its cooperative request")
                exit(2)
            }
            window.makeKeyAndOrderFront(nil)
            log("TRACE: helper became active and ordered its own witness window")
        }
        withExtendedLifetime(window) { app.run() }
    }

    private static func log(_ message: String) {
        FileHandle.standardOutput.write(Data((message + "\n").utf8))
    }
}
