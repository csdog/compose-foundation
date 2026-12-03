import SwiftUI

public struct Trace<Content: View>: View {
    public enum Status: Sendable { case pending, running, succeeded, failed }

    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Binding private var isExpanded: Bool

    private let title: String?
    private let status: Status
    private let content: Content

    public init(
        _ title: String,
        status: Status,
        isExpanded: Binding<Bool>,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.status = status
        self._isExpanded = isExpanded
        self.content = content()
    }

    /// Arranges trace lines in log order.
    public init(@ViewBuilder content: () -> Content) {
        self.title = nil
        self.status = .pending
        self._isExpanded = .constant(false)
        self.content = content()
    }

    @ViewBuilder
    public var body: some View {
        if let title {
            disclosure(title)
        } else {
            VStack(alignment: .leading, spacing: 8) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func disclosure(_ title: String) -> some View {
        let palette = theme.palette(for: colorScheme)
        let shape = RoundedRectangle(cornerRadius: theme.cornerRadius)

        return DisclosureGroup(isExpanded: $isExpanded) {
            content.padding(.top, 6)
        } label: {
            HStack(spacing: 8) {
                if status == .running {
                    ProgressView().accessibilityLabel(Text("Running"))
                } else {
                    Image(systemName: icon)
                        .foregroundColor(status == .failed ? palette.destructive : palette.mutedForeground)
                        .accessibilityLabel(Text(statusLabel))
                }
                Text(title).font(.subheadline.weight(.medium))
            }
        }
        .padding(10)
        .foregroundColor(palette.foreground)
        .background(shape.fill(palette.secondary))
        .overlay(shape.strokeBorder(palette.border).allowsHitTesting(false))
    }

    private var icon: String {
        switch status {
        case .pending, .running: "clock"
        case .succeeded: "checkmark.circle"
        case .failed: "exclamationmark.circle"
        }
    }

    private var statusLabel: String {
        switch status {
        case .pending: "Pending"
        case .running: "Running"
        case .succeeded: "Succeeded"
        case .failed: "Failed"
        }
    }
}

public enum TraceStatus: Sendable {
    case running, error, pending
}

public struct TraceLine<Content: View>: View {
    @Environment(\.shadcnTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    private let status: TraceStatus?
    private let content: Content

    public init(status: TraceStatus? = nil, @ViewBuilder content: () -> Content) {
        self.status = status
        self.content = content()
    }

    public var body: some View {
        let palette = theme.palette(for: colorScheme)

        HStack(spacing: 8) { content }
            .foregroundColor(status == .error ? palette.destructive : palette.mutedForeground)
            .opacity(status == .pending ? 0.6 : 1)
    }
}

public struct TraceIcon<Content: View>: View {
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 16
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        content.font(.system(size: size))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

public struct TraceTitle: View {
    private let title: String

    public init(_ title: String) {
        self.title = title
    }

    public var body: some View {
        Text(title).font(.subheadline).lineLimit(1)
    }
}
