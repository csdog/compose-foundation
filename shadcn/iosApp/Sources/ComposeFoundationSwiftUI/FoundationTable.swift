import SwiftUI

public extension Shadcn {
    struct Table<Row: Identifiable>: View {
        public struct Column: Identifiable {
            public let id: String
            public let title: String
            public let width: CGFloat
            public let alignment: Alignment
            public let weight: Font.Weight?
            public let value: (Row) -> String
            public let areInIncreasingOrder: ((Row, Row) -> Bool)?
            fileprivate let content: ((Row) -> AnyView)?

            public init(
                id: String,
                title: String,
                width: CGFloat = 120,
                alignment: Alignment = .leading,
                order: ((Row, Row) -> Bool)? = nil,
                value: @escaping (Row) -> String
            ) {
                self.init(id: id, title: title, width: width, alignment: alignment, weight: nil, order: order, value: value)
            }

            public init(
                id: String,
                title: String,
                width: CGFloat = 120,
                alignment: Alignment = .leading,
                weight: Font.Weight?,
                order: ((Row, Row) -> Bool)? = nil,
                value: @escaping (Row) -> String
            ) {
                self.init(id: id, title: title, width: width, alignment: alignment, weight: weight,
                          order: order, value: value, content: nil)
            }

            /// Renders interactive or formatted body cells. The footer uses the column's text value.
            public init<Cell: View>(
                id: String,
                title: String,
                width: CGFloat = 120,
                alignment: Alignment = .leading,
                order: ((Row, Row) -> Bool)? = nil,
                value: @escaping (Row) -> String,
                @ViewBuilder cell: @escaping (Row) -> Cell
            ) {
                self.init(id: id, title: title, width: width, alignment: alignment, weight: nil,
                          order: order, value: value, content: { AnyView(cell($0)) })
            }

            private init(
                id: String,
                title: String,
                width: CGFloat,
                alignment: Alignment,
                weight: Font.Weight?,
                order: ((Row, Row) -> Bool)?,
                value: @escaping (Row) -> String,
                content: ((Row) -> AnyView)?
            ) {
                self.id = id
                self.title = title
                self.width = width.isFinite ? max(width, 44) : 120
                self.alignment = alignment
                self.weight = weight
                self.value = value
                self.areInIncreasingOrder = order
                self.content = content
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

        private var usesCustomCells: Bool { columns.contains { $0.content != nil } }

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
            let headerHeight: CGFloat = nova ? (usesCustomCells && columns.contains { $0.areInIncreasingOrder != nil } ? 44 : 40) : 38

            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) {
                        ForEach(columns) { column in
                            columnCell(header(column, height: usesCustomCells ? headerHeight : nil).font(headerFont), column: column)
                        }
                    }
                    .frame(minHeight: headerHeight)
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
                            rowCells(footer, font: .subheadline.weight(.medium), isFooter: true)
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

        private func rowCells(_ row: Row, font: Font, isFooter: Bool = false) -> some View {
            let interactive = usesCustomCells && !isFooter
            let customNovaLayout = usesCustomCells && theme.preset == .nova
            return HStack(alignment: customNovaLayout ? .center : .top, spacing: 0) {
                ForEach(columns) { column in
                    if !isFooter, let content = column.content {
                        columnCell(content(row).padding(.vertical, 2), column: column)
                    } else {
                        let resolvedFont = column.weight.map { font.weight($0) } ?? font
                        let label = SwiftUI.Text(column.value(row)).font(resolvedFont)
                        if customNovaLayout {
                            columnCell(label.lineLimit(1).padding(.vertical, 8), column: column)
                        } else {
                            columnCell(label, column: column)
                        }
                    }
                }
            }
            .padding(.vertical, customNovaLayout ? 0 : 8)
            .frame(minHeight: customNovaLayout ? 36 : nil)
            .accessibilityElement(children: interactive ? .contain : .combine)
        }

        private func divider(_ palette: Palette) -> some View {
            Rectangle().fill(palette.border).frame(height: 1).accessibilityHidden(true)
        }

        @ViewBuilder
        private func header(_ column: Column, height: CGFloat?) -> some View {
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
                    .frame(maxWidth: height == nil ? nil : .infinity, minHeight: height,
                           alignment: column.alignment)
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
