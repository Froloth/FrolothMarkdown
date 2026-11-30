import Foundation

/// A rectangle of table cells, as zero-based row and column indices of the table grid.
///
/// A cell with a row span or a column span covers several grid positions. A selection never cuts a cell:
/// `closed(over:)` grows a rectangle until every cell that it touches lies inside it.
public struct ReadingTableCellRange: Sendable, Equatable {
    public let rows: ClosedRange<Int>
    public let columns: ClosedRange<Int>

    public init(rows: ClosedRange<Int>, columns: ClosedRange<Int>) {
        self.rows = rows
        self.columns = columns
    }

    /// The bounding rectangle of two grid positions.
    public init(from first: (row: Int, column: Int), to second: (row: Int, column: Int)) {
        rows = min(first.row, second.row)...max(first.row, second.row)
        columns = min(first.column, second.column)...max(first.column, second.column)
    }

    /// The smallest rectangle that holds both rectangles.
    public func union(_ other: ReadingTableCellRange) -> ReadingTableCellRange {
        let firstRow = min(rows.lowerBound, other.rows.lowerBound)
        let lastRow = max(rows.upperBound, other.rows.upperBound)
        let firstColumn = min(columns.lowerBound, other.columns.lowerBound)
        let lastColumn = max(columns.upperBound, other.columns.upperBound)
        return ReadingTableCellRange(rows: firstRow...lastRow, columns: firstColumn...lastColumn)
    }

    /// Whether the rectangles share a grid position.
    public func intersects(_ other: ReadingTableCellRange) -> Bool {
        rows.overlaps(other.rows) && columns.overlaps(other.columns)
    }

    /// Whether the other rectangle lies completely inside this one.
    public func contains(_ other: ReadingTableCellRange) -> Bool {
        rows.contains(other.rows.lowerBound) && rows.contains(other.rows.upperBound)
            && columns.contains(other.columns.lowerBound) && columns.contains(other.columns.upperBound)
    }

    /// This rectangle grown until it holds every cell that it touches.
    /// `cells` has the grid rectangle of each cell of the table.
    public func closed(over cells: [ReadingTableCellRange]) -> ReadingTableCellRange {
        var result = self
        var isStable = false
        while !isStable {
            isStable = true
            for cell in cells where result.intersects(cell) && !result.contains(cell) {
                result = result.union(cell)
                isStable = false
            }
        }
        return result
    }

    /// The rectangle that a selection from one cell to another cell marks.
    ///
    /// Each end is a grid position inside a cell, and the cell is taken whole, so a merged cell at an end
    /// contributes all its positions. The result is the bounding rectangle of the two cells, grown so that it
    /// cuts no other merged cell. A position that holds no cell, as in a row with a missing cell, counts as itself.
    public static func resolving(
        from first: (row: Int, column: Int), to second: (row: Int, column: Int), cells: [ReadingTableCellRange]
    ) -> ReadingTableCellRange {
        func cell(at position: (row: Int, column: Int)) -> ReadingTableCellRange {
            cells.first { $0.rows.contains(position.row) && $0.columns.contains(position.column) }
                ?? ReadingTableCellRange(from: position, to: position)
        }
        return cell(at: first).union(cell(at: second)).closed(over: cells)
    }
}

public extension ReadingTable.Placement {
    /// The grid positions that the cell covers.
    var range: ReadingTableCellRange {
        ReadingTableCellRange(rows: row...(row + max(rowSpan, 1) - 1),
                              columns: column...(column + max(columnSpan, 1) - 1))
    }
}

public extension ReadingTable {
    /// The grid rectangle of each cell, in the shape of `rows[r].cells[c]`.
    var cellRanges: [[ReadingTableCellRange]] {
        placements.map { $0.map(\.range) }
    }

    /// The rectangle that a selection from one cell to another cell marks. See `ReadingTableCellRange.resolving`.
    func cellRange(
        from first: (row: Int, column: Int), to second: (row: Int, column: Int)
    ) -> ReadingTableCellRange {
        .resolving(from: first, to: second, cells: Array(cellRanges.joined()))
    }

    /// The range that the table copies for a rectangle of cells.
    /// The rectangle is clamped to the grid, then grown so that it cuts no merged cell.
    func copiedRange(for range: ReadingTableCellRange) -> ReadingTableCellRange {
        copiedRange(for: range, cells: Array(cellRanges.joined()))
    }

    internal func copiedRange(
        for range: ReadingTableCellRange, cells: [ReadingTableCellRange]
    ) -> ReadingTableCellRange {
        let lastRow = max(0, rows.count - 1)
        let lastColumn = max(0, (cells.map(\.columns.upperBound).max() ?? 0))
        let rowLower = min(max(range.rows.lowerBound, 0), lastRow)
        let columnLower = min(max(range.columns.lowerBound, 0), lastColumn)
        let rowUpper = min(max(range.rows.upperBound, rowLower), lastRow)
        let columnUpper = min(max(range.columns.upperBound, columnLower), lastColumn)
        return ReadingTableCellRange(rows: rowLower...rowUpper, columns: columnLower...columnUpper)
            .closed(over: cells)
    }
}
