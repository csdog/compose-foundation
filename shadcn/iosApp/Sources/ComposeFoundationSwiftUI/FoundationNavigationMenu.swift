import SwiftUI

public struct NavigationMenu<Items: View>: View {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .subheadline) private var novaFontSize: CGFloat = 14

    private let items: Items

    public init(@ViewBuilder items: () -> Items) {
        self.items = items()
    }

    public var body: some View {
        let palette = theme.palette(for: colorScheme)
        let nova = theme.preset == .nova

        Group {
            #if os(iOS)
            ScrollViewReader { scroll in
                triggerScrollView(nova: nova)
                    .environment(\.foundationNavigationTriggerScroll, scroll)
            }
            #else
            triggerScrollView(nova: nova)
            #endif
        }
        .foregroundColor(palette.foreground)
        .accentColor(palette.primary)
        .accessibilityElement(children: .contain)
    }

    private func triggerScrollView(nova: Bool) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: nova ? 0 : 16) { items }
                .font(nova ? .system(size: novaFontSize, weight: .medium) : .subheadline.weight(.medium))
                .padding(.horizontal, nova ? 0 : 8)
        }
    }
}

public extension NavigationMenu where Items == AnyView {
    /// Use a shared keyboard focus order for group triggers and top-level links.
    /// Give each item a stable identifier that is unique within the menu.
    init(items: [NavigationMenuItem]) {
        self.init { AnyView(FoundationMenuGroups(items: items, spacing: 16, novaStyle: .novaNavigation)) }
    }

    init(groups: [MenuGroup]) {
        self.init(items: groups.map { .group($0) })
    }
}
