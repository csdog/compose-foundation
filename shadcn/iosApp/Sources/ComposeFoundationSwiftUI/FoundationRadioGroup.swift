import SwiftUI

public struct RadioGroup<Value: Hashable>: View {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.font) private var font
    @ScaledMetric(relativeTo: .subheadline) private var labelSize: CGFloat = 14
    @Binding private var selection: Value?

    private let choices: [Choice<Value>]
    private let descriptions: [Value: String]

    public init(_ choices: [Choice<Value>], selection: Binding<Value?>) {
        self.init(choices, selection: selection, descriptions: [:])
    }

    public init(_ choices: [Choice<Value>], selection: Binding<Value?>, descriptions: [Value: String]) {
        self.choices = choices
        self._selection = selection
        self.descriptions = descriptions
    }

    public var body: some View {
        let palette = theme.palette(for: colorScheme)
        let nova = theme.preset == .nova
        let labelFont = nova ? (font ?? .system(size: labelSize, weight: .medium)) : .subheadline
        let spacing: CGFloat = nova && choices.contains { descriptions[$0.value] != nil } ? 8 : 2

        Group {
            if #available(iOS 17, macOS 14, *) {
                FoundationKeyboardRadioGroup(choices: choices, selection: $selection,
                                             spacing: spacing) { choice, focused, activate in
                    row(choice, labelFont: labelFont, nova: nova, palette: palette, focused: focused, activate: activate)
                }
            } else {
                VStack(alignment: .leading, spacing: spacing) {
                    ForEach(choices) { choice in
                        row(choice, labelFont: labelFont, nova: nova, palette: palette, focused: false) {
                            selection = choice.value
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func row(_ choice: Choice<Value>, labelFont: Font, nova: Bool, palette: Palette,
                     focused: Bool, activate: @escaping () -> Void) -> some View {
        let selected = choice.value == selection
        let description = descriptions[choice.value]
        let focusVisible = focused && isEnabled && choice.isEnabled
        let enabled = isEnabled && choice.isEnabled
        let button = SwiftUI.Button(action: activate) {
            HStack(alignment: description == nil ? .center : .top, spacing: nova && description == nil ? 12 : 8) {
                indicator(selected: selected, nova: nova, palette: palette, focused: focusVisible)
                    .overlay(Group {
                        if focusVisible {
                            Circle().strokeBorder(palette.ring.opacity(0.5), lineWidth: 3)
                                .frame(width: 22, height: 22)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    })
                    .padding(.top, description == nil ? 0 : 1)
                if let description {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(choice.title).font(labelFont)
                        Text(description)
                            .font(nova ? .system(size: labelSize) : .caption)
                            .foregroundColor(palette.mutedForeground)
                    }
                } else {
                    Text(choice.title).font(labelFont)
                }
            }
            .foregroundColor(palette.foreground)
            .frame(minWidth: nova ? 44 : nil, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        return Group {
            if enabled {
                button.buttonStyle(PlainButtonStyle())
            } else {
                button.buttonStyle(DisabledRadioRowStyle())
            }
        }
        .disabled(!choice.isEnabled)
        .compositingGroup()
        .opacity(enabled ? 1 : 0.5)
        .accessibilityLabel(Text(description.map { "\(choice.title), \($0)" } ?? choice.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func indicator(selected: Bool, nova: Bool, palette: Palette, focused: Bool) -> some View {
        let ring = focused ? palette.ring : selected ? palette.primary : palette.input
        let background = nova && colorScheme == .dark ? palette.novaDarkOutlineFill : Color.clear
        let fill = nova && selected ? palette.primary : background
        let dot = nova ? palette.primaryForeground : palette.primary

        return Circle().fill(fill)
            .overlay(Circle().strokeBorder(ring))
            .overlay(Circle().fill(selected ? dot : Color.clear).frame(width: 8, height: 8))
            .frame(width: 16, height: 16)
            .accessibilityHidden(true)
    }
}

private struct DisabledRadioRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        // The row owns the disabled fade, while the button retains its disabled semantics.
        configuration.label
    }
}

@available(iOS 17, macOS 14, *)
private struct FoundationKeyboardRadioGroup<Value: Hashable, Row: View>: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.layoutDirection) private var layoutDirection
    @FocusState private var hasFocus: Bool
    let choices: [Choice<Value>]
    @Binding var selection: Value?
    let spacing: CGFloat
    let row: (Choice<Value>, Bool, @escaping () -> Void) -> Row

    var body: some View {
        let navigation = FoundationTabsNavigation(enabledValues: isEnabled ? choices.filter(\.isEnabled).map(\.value) : [])
        let target = activeChoice(for: selection, in: navigation)
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(choices) { choice in
                row(choice, hasFocus && target == choice.value) {
                    guard navigation.enabledValues.contains(choice.value) else { return }
                    selection = choice.value
                    hasFocus = true
                }
                .focusable(false)
            }
        }
        .focusable(target != nil)
        .focused($hasFocus)
        .focusEffectDisabled()
        .defaultFocus($hasFocus, target != nil)
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .space],
                    phases: [.down, .repeat]) { key in
            handle(key, navigation: navigation)
        }
    }

    private func activeChoice(for selected: Value?, in navigation: FoundationTabsNavigation<Value>) -> Value? {
        selected.flatMap { navigation.entryFocus(for: $0) } ?? navigation.enabledValues.first
    }

    private func handle(_ key: KeyPress, navigation: FoundationTabsNavigation<Value>) -> KeyPress.Result {
        guard key.modifiers.intersection([.command, .control, .option]).isEmpty,
              !navigation.enabledValues.isEmpty else { return .ignored }
        let move: FoundationTabsNavigation<Value>.Move?
        let rightToLeft: Bool
        switch key.key {
        case .leftArrow, .rightArrow:
            move = key.key == .leftArrow ? .left : .right
            rightToLeft = layoutDirection == .rightToLeft
        case .upArrow, .downArrow:
            move = key.key == .upArrow ? .left : .right
            rightToLeft = false
        case .space:
            guard key.phase == .down else { return .handled }
            move = nil
            rightToLeft = false
        default:
            return .ignored
        }
        // The focus callback can observe a render snapshot of the binding. Apply input
        // in order after it returns so each key uses the last accepted selection.
        DispatchQueue.main.async {
            let selected = selection
            guard let current = activeChoice(for: selected, in: navigation) else { return }
            let destination = move.flatMap {
                navigation.destination(for: $0, from: current, rightToLeft: rightToLeft)
            } ?? current
            if destination != selected { selection = destination }
        }
        return .handled
    }
}
