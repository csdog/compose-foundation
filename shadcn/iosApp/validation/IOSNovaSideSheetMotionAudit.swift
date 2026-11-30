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
        window.overrideUserInterfaceStyle = CommandLine.arguments.contains("--sheet-motion-dark") ? .dark : .light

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

        let side: Edge = if CommandLine.arguments.contains("--sheet-motion-top") {
            .top
        } else if CommandLine.arguments.contains("--sheet-motion-bottom") {
            .bottom
        } else {
            .trailing
        }
        let state = SideSheetMotionState(side: side) { signal.backgroundColor = $0 ? .green : .blue }
        let layout: LayoutDirection = CommandLine.arguments.contains("--sheet-motion-rtl") ? .rightToLeft : .leftToRight
        window.rootViewController = UIHostingController(
            rootView: SideSheetMotionFixture(state: state, side: side).environment(\.layoutDirection, layout)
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
        let modelY: Double?
        let presentationX: Double?
        let presentationY: Double?
        let presentationOpacity: Double?
    }

    private struct Trace: Encodable {
        let openSeconds: Double
        let closeSeconds: Double
        let verticalEdge: String?
        let samples: [Sample]
    }

    @Published var presented = false
    weak var probe: UIView?
    private let side: Edge
    private let markTrigger: (Bool) -> Void
    private var displayLink: CADisplayLink?
    private var samples: [Sample] = []
    private var openSeconds: Double?
    private var closeSeconds: Double?
    private var reportedOpenPosition = false

    init(side: Edge, markTrigger: @escaping (Bool) -> Void) {
        self.side = side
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
        Task { @MainActor in
            for _ in 0..<1_200 {
                if FileManager.default.fileExists(atPath: openCommand) { open() }
                if presented, FileManager.default.fileExists(atPath: closeCommand) {
                    close()
                    return
                }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            displayLink?.invalidate()
            displayLink = nil
        }
    }

    @objc private func recordFrame(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        var model: CGPoint?
        var presentation: (point: CGPoint, opacity: Double)?
        if let view = probe, let window = view.window, !window.isHidden, !view.bounds.isEmpty {
            let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
            let point = view.convert(center, to: window)
            model = point.x.isFinite && point.y.isFinite ? point : nil
            presentation = observedPanel(view.layer, in: window.layer)
        }
        samples.append(Sample(callbackSeconds: now, displaySeconds: link.timestamp,
                              modelX: model.map { Double($0.x) }, modelY: model.map { Double($0.y) },
                              presentationX: presentation.map { Double($0.point.x) },
                              presentationY: presentation.map { Double($0.point.y) },
                              presentationOpacity: presentation?.opacity))
        if side != .trailing, presented, !reportedOpenPosition, let model, let presentation,
           presentation.opacity >= 0.99, abs(presentation.point.y - model.y) < 0.25,
           let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            // Allow the recorder to wait for a visible, settled panel before closing it.
            if (try? Data().write(to: documents.appendingPathComponent("vertical-sheet-open"), options: .atomic)) != nil {
                reportedOpenPosition = true
            }
        }
        guard let openSeconds, let closeSeconds, now - closeSeconds >= 1 else { return }
        displayLink?.invalidate()
        displayLink = nil
        do {
            let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                         appropriateFor: nil, create: true)
            let verticalEdge: String? = switch side {
            case .top: "top"
            case .bottom: "bottom"
            default: nil
            }
            let trace = try JSONEncoder().encode(Trace(openSeconds: openSeconds, closeSeconds: closeSeconds,
                                                      verticalEdge: verticalEdge, samples: samples))
            try trace.write(to: documents.appendingPathComponent("nova-side-sheet-layer-trace.json"), options: .atomic)
        } catch {
            print("Could not save Nova side Sheet layer trace: \(error)")
        }
    }

    private func observedPanel(_ model: CALayer, in window: CALayer) -> (point: CGPoint, opacity: Double)? {
        guard let layer = model.presentation() else { return nil }
        var opacity = Double(layer.opacity)
        var ancestor = layer.superlayer
        while let current = ancestor {
            if current.model() === window {
                let point = CGPoint(x: layer.bounds.midX, y: layer.bounds.midY)
                let center = layer.convert(point, to: current)
                return center.x.isFinite && center.y.isFinite && opacity.isFinite ? (center, opacity) : nil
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
    let side: Edge

    var body: some View {
        let sheet = FoundationSheet(isPresented: $state.presented, title: "Profile", side: side) {
            SideSheetMotionSwatch(state: state)
                .frame(width: 18, height: 18)
                .accessibilityHidden(true)
            Text("Update your profile details.")
        }
        Button("Edit profile", action: state.open)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(white: 0.82))
            .modifier(side == .trailing ? sheet : sheet.maximumPanelHeight(240))
            .foundationTheme(FoundationTheme(preset: .nova))
            .onAppear(perform: state.waitForRecorder)
    }
}
