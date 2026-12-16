import SwiftUI

public struct ToggleGroup<Value: Hashable>: View {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Binding private var selection: Set<Value>

    private let choices: [Choice<Value>]
    private let allowsMultiple: Bool
    private let allowsEmpty: Bool
    private let orientation: Axis
    private let variant: ToggleVariant?
    private let size: ToggleSize
    private let label: ((Choice<Value>) -> AnyView)?

    public init(
        _ choices: [Choice<Value>],
        selection: Binding<Set<Value>>,
        allowsMultiple: Bool = false,
        allowsEmpty: Bool = true
    ) {
        self.init(choices, selection: selection, orientation: .horizontal, allowsMultiple: allowsMultiple,
                  allowsEmpty: allowsEmpty)
    }

    public init(
        _ choices: [Choice<Value>],
        selection: Binding<Set<Value>>,
        orientation: Axis,
        allowsMultiple: Bool = false,
        allowsEmpty: Bool = true
    ) {
        self.choices = choices
        self._selection = selection
        self.allowsMultiple = allowsMultiple
        self.allowsEmpty = allowsEmpty
        self.orientation = orientation
        self.variant = nil
        self.size = .regular
        self.label = nil
    }

    public init<Label: View>(
        _ choices: [Choice<Value>],
        selection: Binding<Set<Value>>,
        variant: ToggleVariant,
        size: ToggleSize = .regular,
        allowsMultiple: Bool = false,
        allowsEmpty: Bool = true,
        @ViewBuilder label: @escaping (Choice<Value>) -> Label
    ) {
        self.init(choices, selection: selection, orientation: .horizontal, variant: variant, size: size,
                  allowsMultiple: allowsMultiple, allowsEmpty: allowsEmpty, label: label)
    }

    public init<Label: View>(
        _ choices: [Choice<Value>],
        selection: Binding<Set<Value>>,
        orientation: Axis,
        variant: ToggleVariant,
        size: ToggleSize = .regular,
        allowsMultiple: Bool = false,
        allowsEmpty: Bool = true,
        @ViewBuilder label: @escaping (Choice<Value>) -> Label
    ) {
        self.choices = choices
        self._selection = selection
        self.allowsMultiple = allowsMultiple
        self.allowsEmpty = allowsEmpty
        self.orientation = orientation
        self.variant = variant
        self.size = size
        self.label = { AnyView(label($0)) }
    }

    public var body: some View {
        let palette = theme.palette(for: colorScheme)
        let shape = RoundedRectangle(cornerRadius: theme.cornerRadius)
        let appearance = variant ?? (theme.preset == .nova ? .plain : nil)

        Group {
            if #available(iOS 17, macOS 14, *) {
                FoundationKeyboardToggleGroup(choices: choices, orientation: orientation,
                                               usesLegacyStyle: appearance == nil, activate: toggle) { choice, activate in
                    item(choice, appearance: appearance, palette: palette, shape: shape, activate: activate)
                }
            } else {
                ToggleGroupLayout(orientation: orientation, usesLegacyStyle: appearance == nil) {
                    ForEach(choices) { choice in
                        item(choice, appearance: appearance, palette: palette, shape: shape) { toggle(choice.value) }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func item(
        _ choice: Choice<Value>, appearance: ToggleVariant?, palette: Palette,
        shape: RoundedRectangle, activate: @escaping () -> Void
    ) -> some View {
        let selected = selection.contains(choice.value)
        if let appearance {
            let pressed = Binding(
                get: { selection.contains(choice.value) },
                set: { if $0 != selection.contains(choice.value) { activate() } }
            )
            Shadcn.Toggle(isOn: pressed, variant: appearance, size: size) {
                if let label { label(choice) } else { Text(choice.title) }
            }
            .accessibilityLabel(Text(choice.title))
            .disabled(!choice.isEnabled)
        } else {
            SwiftUI.Button(action: activate) {
                Text(choice.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(selected ? palette.primaryForeground : palette.foreground)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
                    .background(shape.fill(selected ? palette.primary : .clear))
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(!choice.isEnabled)
            .opacity(isEnabled && choice.isEnabled ? 1 : 0.5)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }

    private func toggle(_ value: Value) {
        if selection.contains(value) {
            if allowsEmpty || selection.count > 1 { selection.remove(value) }
        } else if allowsMultiple {
            selection.insert(value)
        } else {
            selection = [value]
        }
    }
}

private struct ToggleGroupLayout<Content: View>: View {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    let orientation: Axis
    let usesLegacyStyle: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        if orientation == .vertical {
            styled(VStack(spacing: 2, content: content))
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                styled(HStack(spacing: 2, content: content))
            }
        }
    }

    private func styled<Stack: View>(_ stack: Stack) -> some View {
        let palette = theme.palette(for: colorScheme)
        return stack
            .padding(usesLegacyStyle ? 3 : 0)
            .background(RoundedRectangle(cornerRadius: theme.cornerRadius).fill(usesLegacyStyle ? palette.secondary : .clear))
    }
}

@available(iOS 17, macOS 14, *)
private struct FoundationKeyboardToggleGroup<Value: Hashable, Item: View>: View {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.layoutDirection) private var layoutDirection
    @FocusState private var focused: Value?
    @State private var cursor: Value?
    @State private var pendingFocus: Value?
    let choices: [Choice<Value>]
    let orientation: Axis
    let usesLegacyStyle: Bool
    let activate: (Value) -> Void
    let item: (Choice<Value>, @escaping () -> Void) -> Item

    var body: some View {
        let navigation = FoundationTabsNavigation(enabledValues: isEnabled ? choices.filter(\.isEnabled).map(\.value) : [])
        // Initial and Tab focus can arrive before the user moves the roving cursor.
        let target = [cursor, focused].compactMap { $0 }.first(where: navigation.enabledValues.contains)
            ?? navigation.enabledValues.first
        let readyFocus = pendingFocus == target ? pendingFocus : nil
        ToggleGroupLayout(orientation: orientation, usesLegacyStyle: usesLegacyStyle) {
            ForEach(choices) { choice in
                item(choice) {
                    guard navigation.enabledValues.contains(choice.value) else { return }
                    moveFocus(to: choice.value)
                    activate(choice.value)
                }
                .focusable(target == choice.value)
                .focused($focused, equals: choice.value)
                .onKeyPress(.tab) {
                    cursor = choice.value
                    pendingFocus = nil
                    return .ignored
                }
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end, .return, .space],
                            phases: [.down, .repeat]) { key in
                    handle(key, from: choice.value, navigation: navigation)
                }
            }
        }
        .defaultFocus($focused, target)
        .onChange(of: target) { previous, next in
            if let cursor, !navigation.enabledValues.contains(cursor) { self.cursor = next }
            if let pendingFocus {
                if !navigation.enabledValues.contains(pendingFocus) { self.pendingFocus = next }
            } else if let previous, !navigation.enabledValues.contains(previous), focused == previous {
                pendingFocus = next
            }
        }
        .onChange(of: focused) { previous, current in
            // Remember the initial focus. Subsequent commands set the cursor
            // synchronously, before the focus system reports their transitions.
            if cursor == nil, let current, navigation.enabledValues.contains(current) {
                cursor = current
            } else if current == nil, let previous, !navigation.enabledValues.contains(previous), pendingFocus == nil {
                pendingFocus = target
            }
        }
        .onChange(of: readyFocus) { _, request in
            // Transfer in the view update that installs the new, sole tab stop.
            guard let request, pendingFocus == request else { return }
            focused = request
            pendingFocus = nil
        }
    }

    private func moveFocus(to value: Value) {
        cursor = value
        pendingFocus = value
    }

    private func handle(_ key: KeyPress, from value: Value, navigation: FoundationTabsNavigation<Value>) -> KeyPress.Result {
        guard key.modifiers.intersection([.command, .control, .option]).isEmpty,
              let current = navigation.entryFocus(for: cursor ?? value) else { return .ignored }
        let move: FoundationTabsNavigation<Value>.Move
        switch key.key {
        case .leftArrow where orientation == .horizontal, .upArrow where orientation == .vertical:
            move = .left
        case .rightArrow where orientation == .horizontal, .downArrow where orientation == .vertical:
            move = .right
        case .home: move = .first
        case .end: move = .last
        case .return, .space:
            if key.phase == .down { activate(current) }
            return .handled
        default: return .ignored
        }
        let rightToLeft = orientation == .horizontal && layoutDirection == .rightToLeft
        if let destination = navigation.destination(for: move, from: current, rightToLeft: rightToLeft),
           destination != current {
            moveFocus(to: destination)
        }
        return .handled
    }
}
