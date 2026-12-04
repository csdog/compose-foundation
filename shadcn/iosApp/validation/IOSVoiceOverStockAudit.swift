import SwiftUI

@main
struct IOSVoiceOverStockAudit: App {
    var body: some Scene {
        WindowGroup { VoiceOverStockButtons() }
    }
}

private struct VoiceOverStockButtons: View {
    private enum Control: String, Hashable {
        case amber = "Amber"
        case cobalt = "Cobalt"
    }

    @AccessibilityFocusState(for: .voiceOver) private var focused: Control?
    @State private var amberActivations = 0
    @State private var cobaltActivations = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Button("Amber") { amberActivations += 1 }
                .accessibilityFocused($focused, equals: .amber)
            Button("Cobalt") { cobaltActivations += 1 }
                .accessibilityFocused($focused, equals: .cobalt)
            Text("VoiceOver focus: \(focused?.rawValue ?? "none")")
                .accessibilityIdentifier("voiceover-stock-focus")
            Text("Amber actions: \(amberActivations); Cobalt actions: \(cobaltActivations)")
                .accessibilityIdentifier("voiceover-stock-actions")
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
