import QuartzCore
import SwiftUI
import UIKit

@main
final class IOSSheetMotionAudit: NSObject, UIApplicationDelegate {}

@objc(IOSAuditSceneDelegate)
final class IOSSheetMotionScene: NSObject, UIWindowSceneDelegate {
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

        let state = SheetMotionState { signal.backgroundColor = .green }
        window.rootViewController = UIHostingController(rootView: SheetMotionFixture(state: state))
        window.makeKeyAndVisible()
        marker.isHidden = false
    }
}

@MainActor
private final class SheetMotionState: NSObject, ObservableObject {
    private struct Sample: Encodable {
        let callbackSeconds: Double
        let displaySeconds: Double
        let targetSeconds: Double
        let modelY: Double?
        let presentationY: Double?
    }

    private struct Trace: Encodable {
        let triggerSeconds: Double
        let samples: [Sample]
    }

    @Published var presented = false
    weak var probe: UIView?
    private var watching = false
    private let markTrigger: () -> Void
    private var displayLink: CADisplayLink?
    private var samples: [Sample] = []
    private var triggerSeconds: Double?

    init(markTrigger: @escaping () -> Void) {
        self.markTrigger = markTrigger
        super.init()
    }

    func open() {
        guard !presented else { return }
        triggerSeconds = CACurrentMediaTime()
        markTrigger()
        presented = true
    }

    func waitForRecorder() {
        guard !watching else { return }
        watching = true
        let link = CADisplayLink(target: self, selector: #selector(recordFrame(_:)))
        if #available(iOS 15, *) {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        } else {
            link.preferredFramesPerSecond = 60
        }
        link.add(to: .main, forMode: .common)
        displayLink = link
        let files = FileManager.default
        guard let documents = files.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let trigger = documents.appendingPathComponent("open-sheet").path
        Task { @MainActor in
            for _ in 0..<1_200 {
                if files.fileExists(atPath: trigger) {
                    open()
                    return
                }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
    }

    @objc private func recordFrame(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        var modelY: Double?
        var presentationY: Double?
        if let view = probe, let window = view.window, !window.isHidden, !view.bounds.isEmpty {
            let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
            let y = Double(view.convert(center, to: window).y)
            modelY = y.isFinite ? y : nil
            presentationY = observedY(of: view, in: window)
        }
        samples.append(Sample(callbackSeconds: now, displaySeconds: link.timestamp, targetSeconds: link.targetTimestamp,
                              modelY: modelY, presentationY: presentationY))
        guard let triggerSeconds, now - triggerSeconds >= 2 else { return }
        displayLink?.invalidate()
        displayLink = nil
        do {
            let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                         appropriateFor: nil, create: true)
            let trace = try JSONEncoder().encode(Trace(triggerSeconds: triggerSeconds, samples: samples))
            try trace.write(to: documents.appendingPathComponent("sheet-layer-trace.json"), options: .atomic)
        } catch {
            print("Could not save Sheet layer trace: \(error)")
        }
    }

    private func observedY(of view: UIView, in window: UIWindow) -> Double? {
        guard let layer = view.layer.presentation() else { return nil }
        var ancestor = layer.superlayer
        while let current = ancestor {
            if current.model() === window.layer {
                let point = CGPoint(x: layer.bounds.midX, y: layer.bounds.midY)
                let y = Double(layer.convert(point, to: current).y)
                return y.isFinite ? y : nil
            }
            ancestor = current.superlayer
        }
        return nil
    }
}

private struct SheetMotionLayerProbe: UIViewRepresentable {
    let state: SheetMotionState

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        state.probe = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

private struct SheetMotionFixture: View {
    @ObservedObject var state: SheetMotionState

    var body: some View {
        Button("Edit profile", action: state.open)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(FoundationSheet(isPresented: $state.presented, title: "Profile") {
                Text("Update your profile details.")
                    .background(SheetMotionLayerProbe(state: state).accessibilityHidden(true))
            })
            .onAppear(perform: state.waitForRecorder)
    }
}
