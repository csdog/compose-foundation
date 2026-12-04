import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

public struct CodeBlock: View {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    private let code: String
    private let language: String?
    private let showLineNumbers: Bool

    public init(_ code: String, language: String? = nil, showLineNumbers: Bool = false) {
        self.code = code
        self.language = language
        self.showLineNumbers = showLineNumbers
    }

    public var body: some View {
        let palette = theme.palette(for: colorScheme)
        let shape = RoundedRectangle(cornerRadius: theme.cornerRadius)
        let lines = code.components(separatedBy: "\n")

        VStack(alignment: .leading, spacing: 8) {
            if let language {
                Text(language).font(.caption.weight(.medium)).foregroundColor(palette.mutedForeground)
            }
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(lines.indices, id: \.self) { index in
                        HStack(spacing: 12) {
                            if showLineNumbers {
                                Text(String(index + 1))
                                    .foregroundColor(palette.mutedForeground)
                                    .accessibilityHidden(true)
                            }
                            Text(lines[index].isEmpty ? " " : lines[index])
                                .foregroundColor(palette.foreground)
                        }
                    }
                }
                .font(.system(.footnote, design: .monospaced))
            }
        }
        .padding(12)
        .background(shape.fill(palette.secondary))
        .overlay(shape.strokeBorder(palette.border).allowsHitTesting(false))
    }
}

/// Copies the supplied code verbatim. Place this button in the caller's code block header or actions.
public struct CodeBlockCopyButton: View {
    static let defaultFeedbackDurationNanoseconds: UInt64 = 2_000_000_000

    private struct ClipboardValue: Equatable {
        let text: String

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.text.utf8.elementsEqual(rhs.text.utf8)
        }
    }

    @Environment(\.isEnabled) private var isEnabled
    @State private var copiedValue: ClipboardValue?
    @State private var resetFeedback: Task<Void, Never>?

    private let value: ClipboardValue
    private let variant: Shadcn.ButtonStyle.Variant
    private let size: Shadcn.ButtonStyle.Size
    private let copyLabel: String
    private let copiedLabel: String
    private let feedbackDurationNanoseconds: UInt64

    public init(
        value: String,
        variant: Shadcn.ButtonStyle.Variant = .ghost,
        size: Shadcn.ButtonStyle.Size = .iconExtraSmall,
        copyLabel: String = "Copy",
        copiedLabel: String = "Copied"
    ) {
        self.init(
            value: value, variant: variant, size: size, copyLabel: copyLabel, copiedLabel: copiedLabel,
            feedbackDurationNanoseconds: Self.defaultFeedbackDurationNanoseconds
        )
    }

    init(
        value: String,
        variant: Shadcn.ButtonStyle.Variant = .ghost,
        size: Shadcn.ButtonStyle.Size = .iconExtraSmall,
        copyLabel: String,
        copiedLabel: String,
        feedbackDurationNanoseconds: UInt64
    ) {
        self.value = ClipboardValue(text: value)
        self.variant = variant
        self.size = size
        self.copyLabel = copyLabel
        self.copiedLabel = copiedLabel
        self.feedbackDurationNanoseconds = feedbackDurationNanoseconds
    }

    public var body: some View {
        let copied = copiedValue == value
        Button(action: copy) {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .accessibilityHidden(true)
        }
        .buttonStyle(Shadcn.ButtonStyle(variant, size: size))
        .accessibilityLabel(Text(copied ? copiedLabel : copyLabel))
        .onChange(of: value) { _ in clearFeedback() }
        .onDisappear(perform: clearFeedback)
    }

    private func copy() {
        guard isEnabled else { return }
        #if os(iOS)
        UIPasteboard.general.string = value.text
        UIAccessibility.post(notification: .announcement, argument: copiedLabel)
        #elseif os(macOS)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setString(value.text, forType: .string) else { return }
        if let window = NSApp.keyWindow {
            NSAccessibility.post(
                element: window,
                notification: .announcementRequested,
                userInfo: [.announcement: copiedLabel, .priority: NSAccessibilityPriorityLevel.medium.rawValue]
            )
        }
        #endif
        copiedValue = value
        resetFeedback?.cancel()
        resetFeedback = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: feedbackDurationNanoseconds) }
            catch { return }
            guard !Task.isCancelled else { return }
            clearFeedback()
        }
    }

    private func clearFeedback() {
        resetFeedback?.cancel()
        resetFeedback = nil
        copiedValue = nil
    }
}
