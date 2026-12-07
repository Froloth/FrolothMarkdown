import Foundation

/// A table from GFM table syntax or from allow-listed raw HTML.
///
/// The enclosing `ReadingBlock.range` covers the whole original table source.
public struct ReadingTable: Sendable, Equatable {
    public enum Source: Sendable, Equatable {
        case markdown
        case html
    }

    public enum Alignment: Sendable, Equatable {
        case left
        case center
        case right
    }

    public enum Section: Sendable, Equatable {
        case head
        case body
        case foot
    }

    /// The position of a cell in the table grid after row and column spans are applied.
    public struct Placement: Sendable, Equatable {
        public let row: Int
        public let column: Int
        public let rowSpan: Int
        public let columnSpan: Int
    }

    public let source: Source
    public let caption: [ReadingBlock]?
    public let rows: [ReadingTableRow]

    /// Grid positions for `rows[r].cells[c]` at `placements[r][c]`.
    public var placements: [[Placement]] {
        var occupiedUntil: [Int: Int] = [:]
        var sectionEnd = 0
        var result: [[Placement]] = []
        for (rowIndex, row) in rows.enumerated() {
            if rowIndex == sectionEnd {
                sectionEnd = rows[rowIndex...].firstIndex { $0.section != row.section } ?? rows.count
            }
            var column = 0
            var placed: [Placement] = []
            for cell in row.cells {
                while let collision = (column..<(column + cell.columnSpan)).first(where: {
                    occupiedUntil[$0, default: 0] > rowIndex
                }) {
                    column = collision + 1
                }
                let remaining = sectionEnd - rowIndex
                let rowSpan = cell.rowSpan == 0 ? remaining : min(cell.rowSpan, remaining)
                let placement = Placement(row: rowIndex, column: column, rowSpan: rowSpan, columnSpan: cell.columnSpan)
                if rowSpan > 1 {
                    for spannedColumn in column..<(column + cell.columnSpan) {
                        occupiedUntil[spannedColumn] = rowIndex + rowSpan
                    }
                }
                placed.append(placement)
                column += cell.columnSpan
            }
            result.append(placed)
        }
        return result
    }

    /// The number of grid columns after spans are applied.
    public var columnCount: Int {
        placements.joined().map { $0.column + $0.columnSpan }.max() ?? 0
    }
}

public struct ReadingTableRow: Sendable, Equatable {
    public enum HeaderAxis: Sendable { case row, column }

    /// HTML without a thead can still use an all-th row to label its columns.
    public var headerAxis: HeaderAxis {
        section == .head || cells.allSatisfy(\.isHeader) ? .column : .row
    }

    public let section: ReadingTable.Section
    public let cells: [ReadingTableCell]
    public let range: Range<Int>
}

public struct ReadingTableCell: Sendable, Equatable {
    public let isHeader: Bool
    /// The number of rows the cell spans. 0 means the rest of its section, as in HTML.
    public let rowSpan: Int
    /// The number of columns the cell spans. It is at least 1.
    public let columnSpan: Int
    public let alignment: ReadingTable.Alignment?
    public let blocks: [ReadingBlock]
    public let range: Range<Int>
}
