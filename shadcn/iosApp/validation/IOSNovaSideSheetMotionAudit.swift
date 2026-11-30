import QuartzCore
import SwiftUI
import UIKit

@main
final class IOSNovaSideSheetMotionAudit: NSObject, UIApplicationDelegate {}

@objc(IOSAuditSceneDelegate)
final class IOSNovaSideSheetMotionScene: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?
    private var marker: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        self.window = window
        window.overrideUserInterfaceStyle = .light

        let marker = UIWindow(windowScene: scene)
        marker.rootViewController = UIViewController()
        marker.rootViewController?.view.backgroundColor = .clear
        marker.windowLevel = .alert
        marker.isUserInteractionEnabled = false
        let signal = UIView(frame: CGRect(x: 0, y: 64, width: 16, height: 16))
        signal.backgroundColor = .red
        let heartbeat = UIView(frame: CGRect(x: 20, y: 64, width: 16, height: 16))
        heartbeat.backgroundColor = .blue
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 0.2
        pulse.toValue = 1
        pulse.duration = 0.5
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        heartbeat.layer.add(pulse, forKey: "recordingHeartbeat")
        marker.rootViewController?.view.addSubview(signal)
        marker.rootViewController?.view.addSubview(heartbeat)
        self.marker = marker

        let state = SideSheetMotionState { signal.backgroundColor = $0 ? .green : .blue }
        let layout: LayoutDirection = CommandLine.arguments.contains("--sheet-motion-rtl") ? .rightToLeft : .leftToRight
        window.rootViewController = UIHostingController(
            rootView: SideSheetMotionFixture(state: state).environment(\.layoutDirection, layout)
        )
        window.makeKeyAndVisible()
        marker.isHidden = false
    }
}

@MainActor
private final class SideSheetMotionState: NSObject, ObservableObject {
    private struct Sample: Encodable {
        let callbackSeconds: Double
        let displaySeconds: Double
        let modelX: Double?
        let presentationX: Double?
        let presentationOpacity: Double?
    }

    private struct Reversal: Encodable {
        var openX: Double?
        var intermediate: Sample?
        var resumed: Sample?
        var finalCloseSeconds: Double?
        var dismissalSeconds: [Double] = []
    }

    private struct Trace: Encodable {
        let openSeconds: Double
        let closeSeconds: Double
        let reversal: Reversal?
        let samples: [Sample]
    }

    @Published var presented = false
    weak var probe: UIView?
    private let markTrigger: (Bool) -> Void
    private var displayLink: CADisplayLink?
    private var samples: [Sample] = []
    private var openSeconds: Double?
    private var closeSeconds: Double?
    private var reversal: Reversal? = CommandLine.arguments.contains("--sheet-motion-reversal") ? Reversal() : nil

    init(markTrigger: @escaping (Bool) -> Void) {
        self.markTrigger = markTrigger
        super.init()
    }

    func open() {
        guard openSeconds == nil else { return }
        openSeconds = CACurrentMediaTime()
        markTrigger(true)
        presented = true
    }

    private func close() {
        guard presented, closeSeconds == nil else { return }
        closeSeconds = CACurrentMediaTime()
        markTrigger(false)
        presented = false
    }

    func dismissed() {
        reversal?.dismissalSeconds.append(CACurrentMediaTime())
    }

    func waitForRecorder() {
        guard displayLink == nil, closeSeconds == nil,
              let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        else { return }
        let link = CADisplayLink(target: self, selector: #selector(recordFrame(_:)))
        link.preferredFramesPerSecond = 60
        link.add(to: .main, forMode: .common)
        displayLink = link
        let openCommand = documents.appendingPathComponent("open-sheet").path
        let closeCommand = documents.appendingPathComponent("close-sheet").path
        let finalCloseCommand = documents.appendingPathComponent("finish-sheet").path
        Task { @MainActor in
            for _ in 0..<1_200 {
                if FileManager.default.fileExists(atPath: openCommand) { open() }
                if presented, closeSeconds == nil,
                   reversal == nil || reversal?.openX != nil,
                   FileManager.default.fileExists(atPath: closeCommand) {
                    close()
                    if reversal == nil { return }
                }
                if presented, reversal?.resumed != nil,
                   FileManager.default.fileExists(atPath: finalCloseCommand) {
                    reversal?.finalCloseSeconds = CACurrentMediaTime()
                    markTrigger(false)
                    presented = false
                    return
                }
                if displayLink == nil { return }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            displayLink?.invalidate()
            displayLink = nil
        }
    }

    @objc private func recordFrame(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        var modelX: Double?
        var presentation: (x: Double, opacity: Double)?
        if let view = probe, let window = view.window, !window.isHidden, !view.bounds.isEmpty {
            let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
            let x = Double(view.convert(center, to: window).x)
            modelX = x.isFinite ? x : nil
            presentation = observedPanel(view.layer, in: window.layer)
        }
        let sample = Sample(callbackSeconds: now, displaySeconds: link.timestamp, modelX: modelX,
                            presentationX: presentation?.x, presentationOpacity: presentation?.opacity)
        samples.append(sample)
        if reversal != nil { observeReversal(sample) }
        guard let openSeconds, let closeSeconds else { return }
        if let reversal {
            if let finalClose = reversal.finalCloseSeconds {
                guard now - finalClose >= 1 else { return }
            } else {
                // Preserve a partial trace when the intermediate or resumed state could not be observed.
                guard reversal.resumed == nil, now - closeSeconds >= 6 else { return }
            }
        } else {
            guard now - closeSeconds >= 1 else { return }
        }
        displayLink?.invalidate()
        displayLink = nil
        do {
            let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                         appropriateFor: nil, create: true)
            let trace = try JSONEncoder().encode(Trace(openSeconds: openSeconds, closeSeconds: closeSeconds,
                                                      reversal: reversal, samples: samples))
            try trace.write(to: documents.appendingPathComponent("nova-side-sheet-layer-trace.json"), options: .atomic)
        } catch {
            print("Could not save Nova side Sheet layer trace: \(error)")
        }
    }

    private func observeReversal(_ sample: Sample) {
        guard let x = sample.presentationX, let opacity = sample.presentationOpacity else { return }
        if closeSeconds == nil {
            // Qualify the end position before sending the first close, even on a slow simulator.
            if opacity >= 0.99, let model = sample.modelX, abs(x - model) < 0.25 {
                reversal?.openX = x
            }
            return
        }
        guard let reversal, let openX = reversal.openX, reversal.resumed == nil else { return }
        if reversal.intermediate == nil, !presented, x - openX > 0.5, opacity > 0.02, opacity < 0.99 {
            self.reversal?.intermediate = sample
            markTrigger(true)
            presented = true
        } else if reversal.intermediate != nil, presented, abs(x - openX) < 0.25, opacity >= 0.99 {
            self.reversal?.resumed = sample
            if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
                try? Data().write(to: documents.appendingPathComponent("reopened-sheet"), options: .atomic)
            }
        }
    }

    private func observedPanel(_ model: CALayer, in window: CALayer) -> (x: Double, opacity: Double)? {
        guard let layer = model.presentation() else { return nil }
        var opacity = Double(layer.opacity)
        var ancestor = layer.superlayer
        while let current = ancestor {
            if current.model() === window {
                let point = CGPoint(x: layer.bounds.midX, y: layer.bounds.midY)
                let x = Double(layer.convert(point, to: current).x)
                return x.isFinite && opacity.isFinite ? (x, opacity) : nil
            }
            opacity *= Double(current.opacity)
            ancestor = current.superlayer
        }
        return nil
    }
}

private struct SideSheetMotionSwatch: UIViewRepresentable {
    let state: SideSheetMotionState

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .magenta
        view.isUserInteractionEnabled = false
        state.probe = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

private struct SideSheetMotionFixture: View {
    @ObservedObject var state: SideSheetMotionState

    var body: some View {
        Button("Edit profile", action: state.open)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(white: 0.82))
            .modifier(FoundationSheet(isPresented: $state.presented, title: "Profile", side: .trailing,
                                      onDismiss: state.dismissed) {
                SideSheetMotionSwatch(state: state)
                    .frame(width: 18, height: 18)
                    .accessibilityHidden(true)
                Text("Update your profile details.")
            })
            .foundationTheme(FoundationTheme(preset: .nova))
            .onAppear(perform: state.waitForRecorder)
    }
}
