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

        #if os(iOS) && MENU_COMPACT_TRACE
        let variant = navigationAuditVariant
        if variant == "--menus-navigation-no-scroll" {
            // Keep the same unconstrained row width and clipping without a scroll focus host.
            menuRow(nova: nova)
                .fixedSize(horizontal: true, vertical: false)
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()
                .foregroundColor(palette.foreground)
                .accentColor(palette.primary)
                .accessibilityElement(children: .contain)
        } else if variant == "--menus-navigation-no-containment" {
            scrollingMenu(nova: nova, palette: palette)
        } else {
            scrollingMenu(nova: nova, palette: palette).accessibilityElement(children: .contain)
        }
        #else
        scrollingMenu(nova: nova, palette: palette).accessibilityElement(children: .contain)
        #endif
    }

    private func scrollingMenu(nova: Bool, palette: Palette) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            menuRow(nova: nova)
        }
        .foregroundColor(palette.foreground)
        .accentColor(palette.primary)
    }

    private func menuRow(nova: Bool) -> some View {
        HStack(spacing: nova ? 0 : 16) { items }
            .font(nova ? .system(size: novaFontSize, weight: .medium) : .subheadline.weight(.medium))
            .padding(.horizontal, nova ? 0 : 8)
    }

    #if os(iOS) && MENU_COMPACT_TRACE
    private var navigationAuditVariant: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("--menus-compact-routing-trace"),
              arguments.contains("--menus-navigation-only") else { return nil }
        return arguments.first { $0 == "--menus-navigation-no-scroll" || $0 == "--menus-navigation-no-containment" }
    }
    #endif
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
