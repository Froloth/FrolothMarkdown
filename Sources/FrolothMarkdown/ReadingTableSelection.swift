import Foundation

public extension ReadingBlocks {
    /// The Markdown of a rectangle of cells of the table whose source range is `table`.
    ///
    /// The rectangle is grown so that it cuts no merged cell. A GFM table gives a GFM table of the rectangle,
    /// with the header row of the selected columns first, once. A raw HTML table gives an HTML table of the
    /// selected cells. A selection of every cell gives the table source unchanged.
    /// It returns `nil` when no table has that source range.
    func tableMarkdown(table range: Range<Int>, cells: ReadingTableCellRange) -> String? {
        guard let table = tables.first(where: { $0.range == range }) else { return nil }
        return tableMarkdown(table.model, range: table.range, cells: cells)
    }

    /// The whole table at a source range, as written.
    func tableMarkdown(table range: Range<Int>) -> String? {
        tables.first { $0.range == range }.map { markdown(in: $0.range) }
    }

    /// Every table, including the tables in quotes, list items and footnotes.
    /// A table comes before the tables in its cells.
    var tables: [(range: Range<Int>, model: ReadingTable)] {
        var result: [(range: Range<Int>, model: ReadingTable)] = []
        func collect(_ blocks: [ReadingBlock]) {
            for block in blocks {
                switch block.kind {
                case let .table(table):
                    result.append((block.range, table))
                    collect((table.caption ?? []) + table.rows.flatMap { $0.cells.flatMap(\.blocks) })
                case let .list(list): for item in list.items { collect(item.blocks) }
                case let .quote(children): collect(children)
                default: break
                }
            }
        }
        collect(blocks)
        for footnote in footnotes { collect(footnote.blocks) }
        return result
    }

    /// The Markdown of the cells inside a rectangle of a table.
    ///
    /// The rectangle is grown so that it cuts no merged cell, and each cell is copied once.
    /// When every cell is selected, the table source comes back unchanged.
    /// A table from GFM syntax gives a GFM table with the header row once. A missing cell of a short row is empty.
    /// A table from raw HTML gives a `<table>` with the selected cells in their rows and sections. Each cell
    /// keeps its start tag, with its spans and attributes, and the markup inside it.
    internal func tableMarkdown(_ table: ReadingTable, range: Range<Int>, cells: ReadingTableCellRange) -> String {
        let rectangles = table.cellRanges
        let selected = table.copiedRange(for: cells, cells: Array(rectangles.joined()))
        let chosen = rectangles.map { row in row.map { selected.contains($0) } }
        let count = chosen.joined().filter { $0 }.count
        guard count > 0, count < chosen.joined().count else { return markdown(in: range) }
        switch table.source {
        case .markdown: return pipeTable(of: table, range: range, selected: selected)
        case .html: return htmlTable(of: table, chosen: chosen, rows: selected.rows)
        }
    }

    private func pipeTable(of table: ReadingTable, range: Range<Int>, selected: ReadingTableCellRange) -> String {
        let columns = Array(selected.columns)
        let delimiter = delimiterCells(of: table, range: range)
        func line(_ cells: [String]) -> String { "| " + cells.joined(separator: " | ") + " |" }
        func text(_ row: Int) -> String {
            let cells = table.rows[row].cells
            return line(columns.map { $0 < cells.count ? markdown(in: cells[$0].range).trimmedCell : "" })
        }
        var lines = [text(0), line(columns.map { $0 < delimiter.count ? delimiter[$0] : "---" })]
        for row in selected.rows where row > 0 { lines.append(text(row)) }
        return lines.joined(separator: "\n")
    }

    private func htmlTable(of table: ReadingTable, chosen: [[Bool]], rows: ClosedRange<Int>) -> String {
        let hasSections = rows.contains { table.rows[$0].section != .body }
        var lines = ["<table>"]
        var open: ReadingTable.Section?
        func close() {
            if let open { lines.append("</\(Self.sectionTag(open))>") }
            open = nil
        }
        for index in rows {
            let row = table.rows[index]
            if hasSections, open != row.section {
                close()
                lines.append("<\(Self.sectionTag(row.section))>")
                open = row.section
            }
            let cells = row.cells.indices.filter { chosen[index][$0] }.map { cellHTML(row.cells[$0]) }
            lines.append("<tr>" + cells.joined() + "</tr>")
        }
        close()
        lines.append("</table>")
        return lines.joined(separator: "\n")
    }

    private static func sectionTag(_ section: ReadingTable.Section) -> String {
        switch section {
        case .head: "thead"
        case .body: "tbody"
        case .foot: "tfoot"
        }
    }

    /// The source of a cell with an end tag. The range of a cell without one can end in the end tag of its
    /// row, section or table, and those tags are not part of the cell.
    private func cellHTML(_ cell: ReadingTableCell) -> String {
        var text = markdown(in: cell.range).trimmingCharacters(in: .whitespacesAndNewlines)
        let rowTags = ["</tr>", "</tbody>", "</thead>", "</tfoot>"]
        func removeSuffix(_ tag: String) -> Bool {
            guard text.lowercased().hasSuffix(tag) else { return false }
            text = String(text.dropLast(tag.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            return true
        }
        var isTrimming = true
        while isTrimming {
            isTrimming = rowTags.contains(where: removeSuffix)
            let lowered = text.lowercased()
            if !isTrimming, lowered.ranges(of: "</table").count > lowered.ranges(of: "<table").count {
                isTrimming = removeSuffix("</table>")
            }
        }
        if !removeSuffix("</td>") { _ = removeSuffix("</th>") }
        return text + (cell.isHeader ? "</th>" : "</td>")
    }

    /// The original delimiter cells of a GFM table. Without a readable delimiter row, they come from the alignment.
    private func delimiterCells(of table: ReadingTable, range: Range<Int>) -> [String] {
        let columns = table.columnCount
        let start = table.rows[0].range.upperBound
        let end = table.rows.count > 1 ? table.rows[1].range.lowerBound : range.upperBound
        if start <= end {
            // A table in a quote has the quote markers before its lines.
            let line = markdown(in: start..<end).split(separator: "\n").lazy
                .map { String($0.drop { $0 == ">" || $0.isWhitespace }).trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty } ?? ""
            var tokens = line.split(separator: "|", omittingEmptySubsequences: false).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            if tokens.first == "" { tokens.removeFirst() }
            if tokens.last == "" { tokens.removeLast() }
            if tokens.count == columns, tokens.allSatisfy({ !$0.isEmpty && $0.allSatisfy { "-:".contains($0) } }) {
                return tokens
            }
        }
        return table.rows[0].cells.map { cell in
            switch cell.alignment {
            case .left: ":---"
            case .center: ":---:"
            case .right: "---:"
            case nil: "---"
            }
        }
    }
}

private extension String {
    var trimmedCell: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
