import AppKit
import CoreFoundation
import SwiftUI

@MainActor
private final class SpinnerAuditState: ObservableObject {
    @Published var showsSpinner = true
    var reduceMotion: Bool?
    var appearances: [UUID] = []
    var disappearances = 0
}

private struct SpinnerAuditTab: View {
    @ObservedObject var state: SpinnerAuditState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var identity = UUID()

    var body: some View {
        Spinner()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white)
            .onAppear {
                state.reduceMotion = reduceMotion
                state.appearances.append(identity)
            }
            .onDisappear { state.disappearances += 1 }
    }
}

private struct SpinnerAuditView: View {
    @ObservedObject var state: SpinnerAuditState
    let usesNova: Bool

    var body: some View {
        var palette = Theme(preset: .nova).light
        // Isolate the ring from the native tab controls in the bitmap.
        let marker = Color(red: 0.8, green: 0, blue: 0.8)
        palette.foreground = marker
        palette.primary = marker
        return TabView(selection: $state.showsSpinner) {
            SpinnerAuditTab(state: state)
                .tabItem { Text("Spinner") }
                .tag(true)
            Color.white
                .tabItem { Text("Blank") }
                .tag(false)
        }
        .shadcnTheme(usesNova ? Theme(preset: .nova, light: palette) : Theme(light: palette))
        .environment(\.colorScheme, .light)
        .frame(width: 240, height: 160)
    }
}

@main @MainActor
struct MacSpinnerMotionAudit {
    static func main() {
        let arguments = CommandLine.arguments
        guard arguments.count == 3 else {
            fail("Provide a path and choose normal, reduced, reduced-legacy, save-preference, or restore-preference")
        }
        let mode = arguments[2]
        if mode == "save-preference" || mode == "restore-preference" {
            let snapshot = URL(fileURLWithPath: arguments[1])
            do {
                try reduceMotionPreference(at: snapshot, restore: mode == "restore-preference")
            } catch {
                fail("Could not \(mode): \(error)")
            }
            return
        }
        guard ["normal", "reduced", "reduced-legacy"].contains(mode) else { fail("Unknown mode: \(mode)") }
        let output = URL(fileURLWithPath: arguments[1], isDirectory: true)
        let expectsReducedMotion = mode != "normal"
        let usesNova = mode != "reduced-legacy"
        do {
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        } catch {
            fail("Could not create output directory: \(error)")
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let state = SpinnerAuditState()
        let host = NSHostingView(rootView: SpinnerAuditView(state: state, usesNova: usesNova))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 160),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = usesNova ? "Nova Spinner Motion Audit" : "Legacy Spinner Motion Audit"
        window.contentView = host
        window.center()
        app.activate()
        window.makeKeyAndOrderFront(nil)

        Task { @MainActor in
            guard await waitUntil({ window.isVisible && state.appearances.count == 1 }),
                  let identity = state.appearances.first else { fail("Spinner tab did not appear") }
            let systemReducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            guard state.reduceMotion == expectsReducedMotion && systemReducedMotion == expectsReducedMotion else {
                fail("Reduce Motion setting mismatch: expected=\(expectsReducedMotion), system=\(systemReducedMotion), SwiftUI=\(String(describing: state.reduceMotion))")
            }
            if expectsReducedMotion {
                let reduced = await frames(host, at: output, phase: "reduced-motion")
                guard let first = reduced.first, first.count >= 20,
                      reduced.dropFirst().allSatisfy({ $0 == first }) else {
                    fail("The ring was hidden or continued to rotate with Reduce Motion")
                }
                print("PASS: visible \(usesNova ? "Nova" : "legacy") Spinner stays static with system Reduce Motion")
                exit(0)
            }

            verifyMotion(await frames(host, at: output, phase: "initial"), phase: "initial")

            state.showsSpinner = false
            guard await waitUntil({ state.disappearances == 1 }) else { fail("Spinner tab did not disappear") }
            try? await Task.sleep(for: .milliseconds(220))
            guard frame(host, output: output.appendingPathComponent("hidden.png")).isEmpty else {
                fail("Spinner ring is visible on the blank tab")
            }

            state.showsSpinner = true
            guard await waitUntil({ state.appearances.count == 2 }) else { fail("Spinner tab did not reappear") }
            guard state.appearances.last == identity else {
                fail("TabView recreated Spinner's SwiftUI identity; cannot verify retained-state reappearance")
            }
            verifyMotion(await frames(host, at: output, phase: "reappeared"), phase: "reappeared")
            exit(0)
        }
        app.run()
    }

    private static func reduceMotionPreference(at snapshot: URL, restore: Bool) throws {
        let domain = "com.apple.universalaccess" as CFString
        let key = "reduceMotion" as CFString
        let user = kCFPreferencesCurrentUser
        let host = kCFPreferencesAnyHost
        if restore {
            let data = try Data(contentsOf: snapshot)
            guard let contents = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let value = contents["value"].map { $0 as CFPropertyList }
            CFPreferencesSetValue(key, value, domain, user, host)
            guard CFPreferencesSynchronize(domain, user, host) else { throw CocoaError(.fileWriteUnknown) }
        } else {
            // An empty dictionary represents a missing preference. A plist preserves the value type.
            let value = CFPreferencesCopyValue(key, domain, user, host)
            let contents = value.map { ["value": $0] } ?? [:]
            let data = try PropertyListSerialization.data(fromPropertyList: contents, format: .binary, options: 0)
            try data.write(to: snapshot, options: .atomic)
        }
    }

    private static func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<100 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(30))
        }
        return condition()
    }

    private static func frames(_ host: NSView, at directory: URL, phase: String) async -> [Set<Int>] {
        try? await Task.sleep(for: .milliseconds(220))
        var samples: [Set<Int>] = []
        // Span a full revolution with non-integral intervals between samples.
        for index in 0..<12 {
            let location = directory.appendingPathComponent("\(phase)-\(index).png")
            samples.append(frame(host, output: location))
            try? await Task.sleep(for: .milliseconds(93))
        }
        return samples
    }

    private static func frame(_ host: NSView, output: URL) -> Set<Int> {
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            fail("Could not capture the AppKit host")
        }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        do {
            guard let png = bitmap.representation(using: .png, properties: [:]) else {
                fail("Could not encode the AppKit host")
            }
            try png.write(to: output)
        } catch {
            fail("Could not write frame \(output.lastPathComponent): \(error)")
        }

        let insetX = bitmap.pixelsWide / 4
        let insetY = bitmap.pixelsHigh / 4
        var ring: Set<Int> = []
        for y in insetY..<(bitmap.pixelsHigh - insetY) {
            for x in insetX..<(bitmap.pixelsWide - insetX) {
                if let rgb = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                   min(rgb.redComponent, rgb.blueComponent) - rgb.greenComponent > 0.35 {
                    ring.insert(y * bitmap.pixelsWide + x)
                }
            }
        }
        return ring
    }

    private static func verifyMotion(_ samples: [Set<Int>], phase: String) {
        guard let first = samples.first, samples.allSatisfy({ $0.count >= 20 }) else {
            fail("Spinner ring was missing during \(phase)")
        }
        // Require multiple distinct masks and movement beyond small antialiasing changes.
        let displacement = samples.map { $0.symmetricDifference(first).count }.max() ?? 0
        guard Set(samples).count >= 3, displacement >= first.count / 3 else {
            fail("Spinner did not rotate during \(phase): max pixel movement \(displacement)")
        }
        print("PASS: Nova Spinner rotates during \(phase); max pixel movement \(displacement)")
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL: \(message)")
        exit(1)
    }
}
