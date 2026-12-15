import SwiftUI

public extension Shadcn {
    struct Label: View {
        @Environment(\.shadcnTheme) private var theme
        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.isEnabled) private var isEnabled

        private let title: String

        public init(_ title: String) {
            self.title = title
        }

        public var body: some View {
            SwiftUI.Text(title)
                .font(theme.font(.subheadline, weight: .medium))
                .foregroundColor(theme.palette(for: colorScheme).foreground)
                .opacity(isEnabled ? 1 : 0.5)
        }
    }
}
