import SwiftUI

public extension Shadcn {
    struct Table<Row: Identifiable>: View {
        public struct Column: Identifiable {
            public let id: String
            public let title: String
            public let width: CGFloat
            public let alignment: Alignment
            public let value: (Row) -> String
            public let areInIncreasingOrder: ((Row, Row) -> Bool)?

            public init(
                id: String,
                title: String,
                width: CGFloat = 120,
                alignment: Alignment = .leading,
                order: ((Row, Row) -> Bool)? = nil,
                value: @escaping (Row) -> String
            ) {
                self.id = id
                self.title = title
                self.width = width.isFinite ? max(width, 44) : 120
                self.alignment = alignment
                self.value = value
                self.areInIncreasingOrder = order
            }
        }

        @Environment(\.shadcnTheme) private var theme
        @Environment(\.colorScheme) private var colorScheme
        @State private var sortColumn: String?
        @State private var ascending = true

        private let columns: [Column]
        private let rows: [Row]
        private let caption: String?
        private let footer: Row?
        private let columnInset: CGFloat = 8

        public init(columns: [Column], rows: [Row]) {
            self.init(columns: columns, rows: rows, caption: nil)
        }

        /// The footer uses the same columns as the body and stays outside the sort order.
        public init(columns: [Column], rows: [Row], caption: String?, footer: Row? = nil) {
            self.columns = columns
            self.rows = rows
            self.caption = caption
            self.footer = footer
        }

        public var body: some View {
            let palette = theme.palette(for: colorScheme)
            let nova = theme.preset == .nova
            let shape = RoundedRectangle(cornerRadius: nova ? 0 : theme.cornerRadius)
            let sortedRows = orderedRows
            let lastRowID = sortedRows.last?.id
            let headerFont: Font = nova ? .subheadline.weight(.medium) : .caption.weight(.semibold)

            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) {
                        ForEach(columns) { column in
                            columnCell(header(column).font(headerFont), column: column)
                        }
                    }
                    .frame(minHeight: nova ? 40 : 38)
                    .background(nova ? Color.clear : palette.secondary)
                    if nova && !columns.isEmpty { divider(palette) }
                    if rows.isEmpty || columns.isEmpty {
                        SwiftUI.Text("No rows").font(.subheadline)
                            .padding(12)
                            .foregroundColor(palette.mutedForeground)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(sortedRows) { row in
                                rowCells(row, font: .subheadline)
                                if !nova || row.id != lastRowID || footer != nil { divider(palette) }
                            }
                        }
                    }
                    if let footer, !columns.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            if rows.isEmpty { divider(palette) }
                            rowCells(footer, font: .subheadline.weight(.medium))
                        }
                        .background(palette.muted.opacity(0.5))
                    }
                    if let caption {
                        SwiftUI.Text(caption)
                            .font(.subheadline)
                            .foregroundColor(palette.mutedForeground)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, columnInset)
                            .padding(.top, 16)
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(width: columnContentWidth, alignment: .leading)
            }
            .foregroundColor(palette.foreground)
            .background(shape.fill(nova ? Color.clear : palette.card))
            .clipShape(shape)
            .overlay(shape.strokeBorder(nova ? Color.clear : palette.border).allowsHitTesting(false))
        }

        private var columnContentWidth: CGFloat? {
            let width = columns.reduce(CGFloat.zero) { $0 + $1.width + 2 * columnInset }
            return width.isFinite && width > 0 ? width : nil
        }

        private func columnCell<Content: View>(_ content: Content, column: Column) -> some View {
            content.frame(width: column.width, alignment: column.alignment)
                .padding(.horizontal, columnInset)
        }

        private func rowCells(_ row: Row, font: Font) -> some View {
            HStack(alignment: .top, spacing: 0) {
                ForEach(columns) { column in
                    columnCell(SwiftUI.Text(column.value(row)).font(font), column: column)
                }
            }
            .padding(.vertical, 8)
            .accessibilityElement(children: .combine)
        }

        private func divider(_ palette: Palette) -> some View {
            Rectangle().fill(palette.border).frame(height: 1).accessibilityHidden(true)
        }

        @ViewBuilder
        private func header(_ column: Column) -> some View {
            if column.areInIncreasingOrder != nil {
                SwiftUI.Button {
                    ascending = sortColumn == column.id ? !ascending : true
                    sortColumn = column.id
                } label: {
                    HStack(spacing: 4) {
                        SwiftUI.Text(column.title)
                        if sortColumn == column.id {
                            Image(systemName: ascending ? "arrow.up" : "arrow.down").accessibilityHidden(true)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlainButtonStyle())
                .accessibilityValue(SwiftUI.Text(sortColumn == column.id ? (ascending ? "Ascending" : "Descending") : ""))
                .accessibilityAddTraits(.isHeader)
            } else {
                SwiftUI.Text(column.title).accessibilityAddTraits(.isHeader)
            }
        }

        private var orderedRows: [Row] {
            guard let order = columns.first(where: { $0.id == sortColumn })?.areInIncreasingOrder else {
                return rows
            }
            return rows.sorted { ascending ? order($0, $1) : order($1, $0) }
        }
    }
}
