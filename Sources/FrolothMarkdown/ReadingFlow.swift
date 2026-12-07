import Foundation

/// Builds the blocks of one container from Markdown blocks and raw HTML tokens.
///
/// It applies the browser rules for allow-listed tags that change what the converted HTML shows:
/// implicit table rows and cells, text outside table cells shown before its table,
/// and ignored closing tags without an open element.
struct ReadingFlow {
    private enum Role {
        case root
        case caption
        case cell(isHeader: Bool, rowSpan: Int, columnSpan: Int)
    }

    private final class Flow {
        let role: Role
        let start: Int
        var blocks: [ReadingBlock] = []
        var run = ReadingInlineRun(trimsWhitespace: true)

        init(role: Role, start: Int) {
            self.role = role
            self.start = start
        }
    }

    private struct Row {
        let section: ReadingTable.Section
        let start: Int
        var cells: [ReadingTableCell] = []
    }

    private final class Table {
        let start: Int
        var caption: [ReadingBlock]?
        var rows: [ReadingTableRow] = []
        var row: Row?
        var section = ReadingTable.Section.body

        init(start: Int) {
            self.start = start
        }

        func finishRow(end: Int) {
            guard let row else { return }
            rows.append(ReadingTableRow(section: row.section, cells: row.cells, range: row.start..<max(row.start, end)))
            self.row = nil
        }
    }

    private final class Pre {
        let start: Int
        var run = ReadingInlineRun(trimsWhitespace: false)
        var isAtStart = true

        init(start: Int) {
            self.start = start
        }
    }

    private enum Frame {
        case flow(Flow)
        case table(Table)
        case pre(Pre)
    }

    private static let sections: [String: ReadingTable.Section] = ["thead": .head, "tbody": .body, "tfoot": .foot]

    private var frames: [Frame]
    private var position: Int

    init(start: Int) {
        frames = [.flow(Flow(role: .root, start: start))]
        position = start
    }

    mutating func append(_ block: ReadingBlock) {
        if case .pre = frames.last { popFrame() }
        append(block, to: contentFlow)
        position = max(position, block.range.upperBound)
    }

    /// Adds raw HTML text. `text` has its character references decoded.
    mutating func text(_ text: String, range: Range<Int>) {
        switch frames.last {
        case let .pre(pre):
            var text = text
            if pre.isAtStart, text.hasPrefix("\n") { text.removeFirst() }
            pre.isAtStart = false
            if !text.isEmpty { pre.run.append(ReadingInline(kind: .text(text), range: range)) }
        case .table:
            // White space between table tags stays inside the table and shows nothing.
            if text.contains(where: { !" \t\n\r\u{0C}".contains($0) }) { contentFlow.run.appendRaw(text, range: range) }
        default:
            contentFlow.run.appendRaw(text, range: range)
        }
        position = max(position, range.upperBound)
    }

    mutating func tag(_ tag: ReadingHTMLTag, range: Range<Int>) {
        if tag.isClosing { position = max(position, range.upperBound) }
        if tag.name == "br" {
            // A browser reads `</br>` as `<br>`.
            appendInline(ReadingInline(kind: .lineBreak, range: range, isRawHTMLBreak: true))
        } else if let wrapper = tag.inlineWrapper {
            withInlineRun { $0.wrap(wrapper, closing: tag.isClosing, range: range) }
        } else if tag.name == "pre" {
            preTag(tag, start: range.lowerBound)
        } else {
            tableTag(tag, start: range.lowerBound)
        }
        if case let .pre(pre) = frames.last, range.lowerBound > pre.start { pre.isAtStart = false }
        position = max(position, range.upperBound)
    }

    mutating func finish() -> [ReadingBlock] {
        while frames.count > 1 { popFrame() }
        guard case let .flow(root) = frames[0] else { return [] }
        flush(root)
        return root.blocks
    }

    /// The flow that receives content now. Content directly inside a table goes before the table.
    private var contentFlow: Flow {
        for frame in frames.reversed() {
            if case let .flow(flow) = frame { return flow }
        }
        preconditionFailure("The root flow is always present.")
    }

    private func appendInline(_ inline: ReadingInline) {
        if case let .pre(pre) = frames.last {
            pre.run.append(inline)
        } else {
            contentFlow.run.append(inline)
        }
    }

    private func withInlineRun(_ body: (inout ReadingInlineRun) -> Void) {
        if case let .pre(pre) = frames.last {
            body(&pre.run)
        } else {
            body(&contentFlow.run)
        }
    }

    private func flush(_ flow: Flow) {
        guard !flow.run.isEmpty else { return }
        let inlines = flow.run.finish()
        guard let first = inlines.first, let last = inlines.last else { return }
        flow.blocks.append(ReadingBlock(
            kind: .plain(inlines), range: first.range.lowerBound..<max(first.range.lowerBound, last.range.upperBound)
        ))
    }

    private func append(_ block: ReadingBlock, to flow: Flow) {
        flush(flow)
        flow.blocks.append(block)
    }

    private mutating func preTag(_ tag: ReadingHTMLTag, start: Int) {
        if tag.isClosing {
            if case .pre = frames.last { popFrame() }
        } else if case let .flow(flow) = frames.last {
            flush(flow)
            frames.append(.pre(Pre(start: start)))
        }
    }

    private var tableIndex: Int? {
        frames.lastIndex { if case .table = $0 { true } else { false } }
    }

    private mutating func tableTag(_ tag: ReadingHTMLTag, start: Int) {
        if tag.name == "table" {
            if tag.isClosing {
                if let index = tableIndex { pop(to: index) }
            } else {
                openTable(at: start)
            }
            return
        }
        guard let index = tableIndex, case let .table(table) = frames[index] else { return }
        switch tag.name {
        case "caption":
            captionTag(tag, start: start, table: table, index: index)
        case "tr", "thead", "tbody", "tfoot":
            pop(to: index + 1)
            table.finishRow(end: position)
            if let section = Self.sections[tag.name] { table.section = tag.isClosing ? .body : section }
            if tag.name == "tr", !tag.isClosing { table.row = Row(section: table.section, start: start) }
        case "td", "th":
            cellTag(tag, start: start, table: table, index: index)
        default:
            // `col` and `colgroup` only describe columns.
            break
        }
    }

    private mutating func captionTag(_ tag: ReadingHTMLTag, start: Int, table: Table, index: Int) {
        if tag.isClosing {
            if case let .flow(flow) = frames.last, case .caption = flow.role { popFrame() }
        } else {
            pop(to: index + 1)
            table.finishRow(end: position)
            frames.append(.flow(Flow(role: .caption, start: start)))
        }
    }

    private mutating func cellTag(_ tag: ReadingHTMLTag, start: Int, table: Table, index: Int) {
        let hasCell = frames.count > index + 1
            && { if case let .flow(flow) = frames[index + 1], case .cell = flow.role { true } else { false } }()
        if tag.isClosing {
            if hasCell { pop(to: index + 1) }
            return
        }
        pop(to: index + 1)
        if table.row == nil { table.row = Row(section: table.section, start: start) }
        let rowSpan = min(tag.rowSpan ?? 1, 65_534)
        let columnSpan = min(max(tag.columnSpan ?? 1, 1), 1_000)
        let role = Role.cell(isHeader: tag.name == "th", rowSpan: rowSpan, columnSpan: columnSpan)
        frames.append(.flow(Flow(role: role, start: start)))
    }

    private mutating func openTable(at start: Int) {
        // A table start tag directly inside a table closes that table.
        if case .table = frames.last { popFrame() }
        if case .pre = frames.last { popFrame() }
        guard case let .flow(flow) = frames.last else { return }
        flush(flow)
        frames.append(.table(Table(start: start)))
    }

    private mutating func pop(to count: Int) {
        while frames.count > max(count, 1) { popFrame() }
    }

    private mutating func popFrame() {
        guard frames.count > 1 else { return }
        switch frames.removeLast() {
        case let .pre(pre):
            let block = ReadingBlock(kind: .preformatted(pre.run.finish()), range: pre.start..<max(pre.start, position))
            append(block, to: contentFlow)
        case let .flow(flow):
            flush(flow)
            guard case let .table(table) = frames.last else { return }
            switch flow.role {
            case .caption:
                table.caption = flow.blocks
            case let .cell(isHeader, rowSpan, columnSpan):
                if table.row == nil { table.row = Row(section: table.section, start: flow.start) }
                table.row?.cells.append(ReadingTableCell(
                    isHeader: isHeader, rowSpan: rowSpan, columnSpan: columnSpan, alignment: nil,
                    blocks: flow.blocks, range: flow.start..<max(flow.start, position)
                ))
            case .root:
                break
            }
        case let .table(table):
            table.finishRow(end: position)
            let model = ReadingTable(source: .html, caption: table.caption, rows: table.rows)
            append(ReadingBlock(kind: .table(model), range: table.start..<max(table.start, position)), to: contentFlow)
        }
    }
}
