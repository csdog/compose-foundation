import UIKit
import SwiftUI
import Shared

struct ComposeView: UIViewControllerRepresentable {
    var markSheetReady: (() -> Void)?
    var markSheetTrigger: (() -> Void)?

    func makeUIViewController(context: Self.Context) -> UIViewController {
        if let markSheetReady, let markSheetTrigger {
            return MainViewControllerKt.sheetAnimationViewController(
                markReady: markSheetReady,
                markTrigger: markSheetTrigger
            )
        }
        return MainViewControllerKt.MainViewController()
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Self.Context) {}
}

struct ContentView: View {
    @State private var heartbeatVisible = false
    @State private var sheetReady = false
    @State private var signal = Color.clear

    var body: some View {
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "--component-screenshot"),
           arguments.count > index + 2 {
            Color.clear.onAppear {
                captureComponent(component: arguments[index + 1], dark: arguments[index + 2] == "dark")
            }
        } else if let index = arguments.firstIndex(of: "--sheet-animation-clock"),
           arguments.count > index + 2,
           let stepMs = Int32(arguments[index + 1]),
           let endMs = Int32(arguments[index + 2]) {
            Color.clear.onAppear { captureSheetFrames(stepMs: stepMs, endMs: endMs) }
        } else if arguments.contains("--sheet-animation") {
            ComposeView(
                markSheetReady: {
                    DispatchQueue.main.async {
                        guard !sheetReady else { return }
                        sheetReady = true
                        signal = Color(red: 1, green: 0, blue: 0)
                    }
                },
                markSheetTrigger: {
                    signal = Color(red: 0, green: 1, blue: 0)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.25) {
                        signal = .blue
                    }
                }
            )
                .overlay(
                    HStack(spacing: 4) {
                        Rectangle().fill(signal).frame(width: 16, height: 16)
                        Rectangle().fill(Color.blue).frame(width: 16, height: 16)
                            .opacity(heartbeatVisible ? 1 : 0.2)
                    }
                    .padding(.top, 64)
                    .allowsHitTesting(false),
                    alignment: .topLeading
                )
                .ignoresSafeArea()
                .preferredColorScheme(.light)
                .onAppear {
                    withAnimation(.linear(duration: 0.5).repeatForever(autoreverses: true)) {
                        heartbeatVisible = true
                    }
                }
        } else {
            ComposeView().ignoresSafeArea()
        }
    }

    @MainActor
    private func captureComponent(component: String, dark: Bool) {
        do {
            let documents = try FileManager.default.url(
                for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            )
            let error = MainViewControllerKt.captureComponentScreenshot(
                component: component, dark: dark, output: documents.appendingPathComponent("component.png").path
            )
            try Data((error ?? "PASS").utf8).write(
                to: documents.appendingPathComponent("component-result"), options: .atomic
            )
        } catch {
            print("Component screenshot failed: \(error)")
        }
    }

    @MainActor
    private func captureSheetFrames(stepMs: Int32, endMs: Int32) {
        do {
            let documents = try FileManager.default.url(
                for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            )
            let output = documents.appendingPathComponent("sheet-clock-frames", isDirectory: true)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            let error = MainViewControllerKt.captureSheetAnimationFrames(
                outputDirectory: output.path, stepMs: stepMs, endMs: endMs
            )
            let result = error ?? "PASS"
            try Data(result.utf8).write(to: documents.appendingPathComponent("sheet-clock-result"), options: .atomic)
        } catch {
            print("Sheet animation capture failed: \(error)")
        }
    }
}
