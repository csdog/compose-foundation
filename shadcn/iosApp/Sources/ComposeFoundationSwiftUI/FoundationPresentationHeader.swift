import SwiftUI
#if os(macOS)
import AppKit
#endif

@MainActor
func foundationEndEditingBeforeBackdropDismissal() {
    #if os(macOS)
    foundationEndEditingBeforeBackdropDismissal(in: NSApplication.shared.keyWindow)
    #endif
}

#if os(macOS)
@MainActor
func foundationEndEditingBeforeBackdropDismissal(in window: NSWindow?) {
    // Return keyboard routing to the content view when ending native field editing.
    // Making the window first responder can leave the dismissal callback unable to set SwiftUI focus.
    if let window, window.isKeyWindow,
       let editor = window.firstResponder as? NSTextView, editor.isFieldEditor {
        window.makeFirstResponder(window.contentView)
    }
}
#endif

struct FoundationPresentationHeader<Close: View>: View {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.textCase) private var textCase
    let title: String
    let description: Text?
    let alignment: VerticalAlignment
    let close: Close
    let dismiss: () -> Void

    var body: some View {
        let heading = Text(title)
            .font(theme.font(.headline, heading: true))
            .textCase(theme.preset == .sera ? .uppercase : textCase)
            .accessibilityAddTraits(.isHeader)
        let dismissButton = close.keyboardShortcut(.cancelAction)
        if #available(iOS 17, macOS 14, *) {
            FoundationPresentationFocus(heading: heading, close: dismissButton, onActivate: dismiss) { heading, close in
                FoundationPresentationHeaderRow(
                    heading: heading, description: description, alignment: alignment, close: close
                )
            }
        } else {
            FoundationPresentationHeaderRow(
                heading: heading, description: description, alignment: alignment, close: dismissButton
            )
        }
    }
}

@available(iOS 15, macOS 12, *)
struct FoundationPresentationFocus<Heading: View, Close: View, Layout: View>: View {
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @FocusState private var closeFocused: Bool
    @AccessibilityFocusState(for: .voiceOver) private var headingFocused: Bool
    #if os(macOS) && SHEET_TRIGGER_FOCUS_TRACE
    @State private var auditCloseID = UUID()
    #endif

    let heading: Heading
    let close: Close
    let onActivate: () -> Void
    @ViewBuilder let layout: (AnyView, AnyView) -> Layout

    @available(iOS 17, macOS 14, *)
    private var closeFocusInteractions: FocusInteractions {
        #if os(macOS)
        [.edit, .activate]
        #else
        .activate
        #endif
    }

    var body: some View {
        content
            #if os(macOS) && SHEET_TRIGGER_FOCUS_TRACE
            .onChange(of: closeFocused) { focused in
                print("SHEET_PANEL_FOCUS \(ProcessInfo.processInfo.systemUptime) Close \(auditCloseID) FocusState=\(focused)")
            }
            #endif
            .task {
                await Task.yield()
                guard !Task.isCancelled else { return }
                if voiceOverEnabled {
                    headingFocused = true
                } else {
                    closeFocused = true
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        let focusedHeading = AnyView(heading.accessibilityFocused($headingFocused))
        if #available(iOS 17, macOS 14, *) {
            let focusTarget = close.focusable(interactions: closeFocusInteractions)
                .focused($closeFocused)
                #if os(macOS) && SHEET_TRIGGER_FOCUS_TRACE
                .focusedValue(\.sheetAuditPanelCloseID, auditCloseID)
                #endif
            layout(focusedHeading, AnyView(focusTarget
                .onKeyPress(keys: [.return, .space], phases: .down) { press in
                    guard press.modifiers.intersection([.command, .control, .option, .shift]).isEmpty else {
                        return .ignored
                    }
                    onActivate()
                    return .handled
                }))
                .defaultFocus($closeFocused, !voiceOverEnabled)
        } else {
            layout(focusedHeading, AnyView(close.focused($closeFocused)))
        }
    }
}

#if os(macOS) && SHEET_TRIGGER_FOCUS_TRACE
private struct SheetAuditPanelCloseKey: FocusedValueKey {
    typealias Value = UUID
}

extension FocusedValues {
    var sheetAuditPanelCloseID: UUID? {
        get { self[SheetAuditPanelCloseKey.self] }
        set { self[SheetAuditPanelCloseKey.self] = newValue }
    }
}
#endif

private struct FoundationPresentationHeaderRow<Heading: View, Close: View>: View {
    let heading: Heading
    let description: Text?
    let alignment: VerticalAlignment
    let close: Close

    var body: some View {
        HStack(alignment: alignment) {
            VStack(alignment: .leading, spacing: 5) {
                heading
                description
            }
            Spacer()
            close
        }
    }
}
