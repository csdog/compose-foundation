import SwiftUI

public struct Switch<Label: View>: View {
    @Binding private var isOn: Bool
    private let label: Label

    public init(isOn: Binding<Bool>, @ViewBuilder label: () -> Label) {
        self._isOn = isOn
        self.label = label()
    }

    public var body: some View {
        Toggle(isOn: $isOn) { label }
            .toggleStyle(FoundationSwitchStyle())
    }
}

public struct FoundationSwitchStyle: ToggleStyle {
    @Environment(\.foundationTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        let palette = theme.palette(for: colorScheme)

        Toggle(isOn: configuration.$isOn) {
            configuration.label
        }
        .toggleStyle(SwitchToggleStyle(tint: palette.primary))
    }
}
