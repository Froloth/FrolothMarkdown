import Foundation

/// A position in displayed text, as the run that holds it records it (ADR-0001 decision 7).
public struct ReadingSelectionEdge: Sendable, Equatable {
    /// The UTF-8 source range that the run records.
    public let source: Range<Int>
    /// The displayed text of the run.
    public let text: String
    /// The UTF-16 offset of the position in `text`.
    public let offset: Int

    public init(source: Range<Int>, text: String, offset: Int) {
        self.source = source
        self.text = text
        self.offset = offset
    }
}

public extension ReadingBlocks {
    /// The Markdown of the displayed text between two positions, in display order: the body, then the footnotes.
    ///
    /// Fully selected elements keep their source. A cut inline style, link, list item, quote, or code keeps
    /// its markers around the selected part. A run whose text differs from its source is taken whole.
    /// It returns an empty string when a position matches no element.
    func markdown(from start: ReadingSelectionEdge, to end: ReadingSelectionEdge) -> String {
        let tree = SelectionTree(self)
        guard let lower = tree.cut(start, isEnd: false, notBefore: 0),
              let upper = tree.cut(end, isEnd: true, notBefore: lower.leaf),
              lower.leaf < upper.leaf || lower.offset < upper.offset else { return "" }
        if let cells = cellRange(from: (start, lower), to: (end, upper), in: tree) { return cells }
        return tree.emit(tree.root, from: lower, to: upper)
    }

    /// The Markdown of the cell rectangle when the two ends lie in different cells of one table.
    /// An end that holds a table slot stands for the first cell, or for the last cell when it is the end.
    private func cellRange(
        from start: (edge: ReadingSelectionEdge, cut: SelectionTree.Cut),
        to end: (edge: ReadingSelectionEdge, cut: SelectionTree.Cut), in tree: SelectionTree
    ) -> String? {
        let startRange = tree.leafRange(start.cut.leaf)
        let endRange = tree.leafRange(end.cut.leaf)
        for table in tables.sorted(by: { $0.range.count < $1.range.count }) {
            guard let first = cell(of: start.edge, in: startRange, table: table, isEnd: false),
                  let last = cell(of: end.edge, in: endRange, table: table, isEnd: true), first != last else {
                continue
            }
            return tableMarkdown(table.model, range: table.range, cells: table.model.cellRange(from: first, to: last))
        }
        return nil
    }

    /// The grid position of the cell that holds a displayed position, or nil when the position is not in a cell
    /// of the table. It is the first grid position of the cell, so two positions in one merged cell are equal.
    /// A slot of the whole table is the first grid corner at a start and the last grid corner at an end.
    private func cell(
        of edge: ReadingSelectionEdge, in leaf: Range<Int>, table: (range: Range<Int>, model: ReadingTable),
        isEnd: Bool
    ) -> (row: Int, column: Int)? {
        let rows = table.model.rows
        if edge.source == table.range {
            guard !rows.isEmpty, table.model.columnCount > 0 else { return nil }
            return isEnd ? (rows.count - 1, table.model.columnCount - 1) : (0, 0)
        }
        guard table.range.contains(leaf.lowerBound), leaf.upperBound <= table.range.upperBound else { return nil }
        let placements = table.model.placements
        for (row, model) in rows.enumerated() {
            if let index = model.cells.firstIndex(where: {
                $0.range.lowerBound <= leaf.lowerBound && leaf.upperBound <= $0.range.upperBound
            }) { return (placements[row][index].row, placements[row][index].column) }
        }
        return nil
    }
}

/// The model as nested source ranges whose leaves are numbered in display order.
private struct SelectionTree {
    enum Role {
        /// It has no syntax of its own. Its children are separate blocks.
        case group
        /// Its syntax is dropped when it holds both ends of the selection, as the web reader drops it.
        case plain
        /// Its syntax is kept around a selected part.
        case wrapper
        /// Displayed text. Its source can hold backslash escapes and character references.
        case text(String)
        /// Displayed code between the fences of its source.
        case code(String, isBlock: Bool)
        /// It is always taken whole.
        case atom
    }

    struct Node {
        let range: Range<Int>
        let role: Role
        var children: [Node] = []
        var leaves = 0..<0
    }

    struct Cut {
        let leaf: Int
        let offset: Int
    }

    private let source: [UInt8]
    private var leaves: [Node] = []

    func leafRange(_ leaf: Int) -> Range<Int> { leaves[leaf].range }
    private(set) var root = Node(range: 0..<0, role: .group)

    init(_ model: ReadingBlocks) {
        source = Array(model.markdown.utf8)
        let footnotes = model.footnotes.map { node($0.range, .wrapper, blocks($0.blocks)) }
        root = numbered(node(0..<source.count, .group, blocks(model.blocks) + footnotes))
    }

    // MARK: - Tree

    private func node(_ range: Range<Int>, _ role: Role, _ children: [Node] = []) -> Node {
        if children.isEmpty, case .text = role { return Node(range: range, role: role) }
        if children.isEmpty, case .code = role { return Node(range: range, role: role) }
        return Node(range: range, role: children.isEmpty ? .atom : role, children: children)
    }

    private func blocks(_ blocks: [ReadingBlock]) -> [Node] {
        blocks.map { block in
            switch block.kind {
            case let .heading(_, children), let .paragraph(children), let .plain(children):
                node(block.range, .plain, inlines(children))
            case let .list(list):
                node(block.range, .wrapper, list.items.map { node($0.range, .wrapper, self.blocks($0.blocks)) })
            case let .quote(children): node(block.range, .wrapper, self.blocks(children))
            case let .code(code): node(block.range, .code(code.text, isBlock: true))
            case let .preformatted(children): node(block.range, .wrapper, inlines(children))
            case let .table(table):
                node(block.range, .group, self.blocks((table.caption ?? [])
                    + table.rows.flatMap { $0.cells.flatMap(\.blocks) }))
            case .math, .rule: node(block.range, .atom)
            }
        }
    }

    private func inlines(_ inlines: [ReadingInline]) -> [Node] {
        inlines.map { inline in
            switch inline.kind {
            case let .text(text): node(inline.range, .text(text))
            case let .code(text): node(inline.range, .code(text, isBlock: false))
            case let .styled(style, children):
                node(inline.range, style == .superscript || style == .subscript ? .plain : .wrapper,
                     self.inlines(children))
            case let .link(_, children): node(inline.range, .wrapper, self.inlines(children))
            case .softBreak, .lineBreak, .math, .image, .footnoteReference: node(inline.range, .atom)
            }
        }
    }

    private mutating func numbered(_ node: Node) -> Node {
        var node = node
        let first = leaves.count
        if node.children.isEmpty {
            leaves.append(node)
        } else {
            node.children = node.children.map { numbered($0) }
        }
        node.leaves = first..<leaves.count
        if node.children.isEmpty { leaves[first] = node }
        return node
    }

    // MARK: - Positions

    /// The leaf and source offset of a displayed position.
    func cut(_ edge: ReadingSelectionEdge, isEnd: Bool, notBefore first: Int) -> Cut? {
        if let leaf = leaves[first...].first(where: { $0.range == edge.source }) {
            return Cut(leaf: leaf.leaves.lowerBound, offset: offset(of: edge, in: leaf, isEnd: isEnd))
        }
        // A slot stands for a whole block.
        guard let block = container(edge.source, in: root), !block.leaves.isEmpty else { return nil }
        let leaf = leaves[isEnd ? block.leaves.upperBound - 1 : block.leaves.lowerBound]
        return Cut(leaf: leaf.leaves.lowerBound, offset: isEnd ? leaf.range.upperBound : leaf.range.lowerBound)
    }

    private func container(_ range: Range<Int>, in node: Node) -> Node? {
        if node.range == range { return node }
        for child in node.children where !child.children.isEmpty {
            if let found = container(range, in: child) { return found }
        }
        return nil
    }

    private func offset(of edge: ReadingSelectionEdge, in leaf: Node, isEnd: Bool) -> Int {
        let whole = isEnd ? leaf.range.upperBound : leaf.range.lowerBound
        let displayed: String
        switch leaf.role {
        case let .text(text), let .code(text, _): displayed = text
        default: return whole
        }
        guard displayed == edge.text else { return whole }
        let position = Self.utf8Offset(utf16: edge.offset, in: displayed, roundingUp: isEnd)
        if position <= 0 { return leaf.range.lowerBound }
        if position >= displayed.utf8.count { return leaf.range.upperBound }
        if case .code = leaf.role {
            return content(of: leaf).map { $0.lowerBound + position } ?? whole
        }
        guard let map = alignment(of: Array(displayed.utf8), with: leaf.range) else { return whole }
        return leaf.range.lowerBound + (isEnd ? map.ends[position - 1] : map.starts[position])
    }

    /// A UTF-16 offset inside a surrogate pair moves to the scalar boundary before it, or after it for an end.
    private static func utf8Offset(utf16 offset: Int, in text: String, roundingUp: Bool) -> Int {
        let units = text.utf16
        var index = units.index(units.startIndex, offsetBy: min(max(offset, 0), units.count))
        if index.samePosition(in: text.unicodeScalars) == nil {
            index = roundingUp ? units.index(after: index) : units.index(before: index)
        }
        return text.utf8.distance(from: text.startIndex, to: index)
    }

    /// Where each displayed byte starts and ends in the source of a text run, relative to the run.
    /// It follows backslash escapes and character references, and gives `nil` for any other difference.
    private func alignment(of displayed: [UInt8], with range: Range<Int>) -> (starts: [Int], ends: [Int])? {
        let text = Array(source[range])
        var starts: [Int] = []
        var ends: [Int] = []
        var index = 0
        var position = 0
        while position < displayed.count {
            guard index < text.count else { return nil }
            var length = 1
            let start = index
            if let end = reference(in: text, at: index),
               !displayed[position...].starts(with: text[index...end]) {
                // A character reference stands for one character.
                let lead = displayed[position]
                length = lead < 0x80 ? 1 : (lead < 0xE0 ? 2 : (lead < 0xF0 ? 3 : 4))
                index = end + 1
            } else if text[index] == displayed[position] {
                index += 1
            } else if text[index] == UInt8(ascii: "\\"), index + 1 < text.count,
                      text[index + 1] == displayed[position] {
                index += 2
            } else {
                return nil
            }
            starts += Array(repeating: start, count: length)
            ends += Array(repeating: index, count: length)
            position += length
        }
        return index == text.count && position == displayed.count ? (starts, ends) : nil
    }

    /// The index of the `;` that ends a character reference at `index`.
    private func reference(in text: [UInt8], at index: Int) -> Int? {
        guard text[index] == UInt8(ascii: "&") else { return nil }
        let name = text[(index + 1)..<min(text.count, index + 34)].prefix {
            $0 == UInt8(ascii: "#") || ($0 < 0x80 && Character(Unicode.Scalar($0)).isLetter)
                || ($0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9"))
        }
        guard !name.isEmpty, name.endIndex < text.count, text[name.endIndex] == UInt8(ascii: ";") else { return nil }
        return name.endIndex
    }

    /// The source range of the displayed code of a code span or a code block, when the source holds it unchanged.
    private func content(of leaf: Node) -> Range<Int>? {
        guard case let .code(text, isBlock) = leaf.role, !text.isEmpty else { return nil }
        let bytes = Array(text.utf8)
        let range = leaf.range
        let fence = source[range].prefix { $0 == UInt8(ascii: "`") || $0 == UInt8(ascii: "~") }.count
        var candidates = [range.lowerBound + fence, range.lowerBound + fence + 1]
        if isBlock {
            let firstLine = source[range].firstIndex(of: 10).map { $0 + 1 }
            candidates = fence > 0 ? [firstLine].compactMap { $0 } : [range.lowerBound]
        }
        return candidates.map { $0..<($0 + bytes.count) }
            .first { $0.upperBound <= range.upperBound && source[$0].elementsEqual(bytes) }
    }

    // MARK: - Markdown

    private func text(_ range: Range<Int>) -> String {
        String(bytes: source[range], encoding: .utf8) ?? ""
    }

    /// The source of a node. Inline text without markers leaves out the white space around it, as in a table cell.
    private func whole(_ node: Node) -> String {
        guard case .plain = node.role, let first = node.children.first, let last = node.children.last else {
            return text(node.range)
        }
        let inner = first.range.lowerBound..<max(first.range.lowerBound, last.range.upperBound)
        let markers = text(node.range.lowerBound..<inner.lowerBound) + text(inner.upperBound..<node.range.upperBound)
        return markers.allSatisfy(\.isWhitespace) && inner.clamped(to: node.range) == inner
            ? text(inner) : text(node.range)
    }

    func emit(_ node: Node, from lower: Cut, to upper: Cut) -> String {
        let holdsStart = node.leaves.contains(lower.leaf)
        let holdsEnd = node.leaves.contains(upper.leaf)
        let cutAtStart = holdsStart
            && !(lower.leaf == node.leaves.lowerBound && lower.offset <= leaves[lower.leaf].range.lowerBound)
        let cutAtEnd = holdsEnd
            && !(upper.leaf == node.leaves.upperBound - 1 && upper.offset >= leaves[upper.leaf].range.upperBound)
        guard cutAtStart || cutAtEnd, !node.range.isEmpty else { return whole(node) }
        let start = holdsStart ? lower.offset : node.range.lowerBound
        let end = holdsEnd ? upper.offset : node.range.upperBound
        switch node.role {
        case .text:
            return text(start..<max(start, end))
        case .code:
            guard let content = content(of: node) else { return text(node.range) }
            let first = min(max(start, content.lowerBound), content.upperBound)
            let last = min(max(end, first), content.upperBound)
            return text(node.range.lowerBound..<content.lowerBound) + text(first..<last)
                + text(content.upperBound..<node.range.upperBound)
        case .atom:
            return text(node.range)
        case .group, .plain, .wrapper:
            return emitChildren(of: node, from: lower, to: upper, holdsBoth: holdsStart && holdsEnd)
        }
    }

    private func emitChildren(of node: Node, from lower: Cut, to upper: Cut, holdsBoth: Bool) -> String {
        var result = ""
        var previous: Node?
        var isGroup = false
        var keepsSyntax = !holdsBoth
        switch node.role {
        case .group:
            isGroup = true
            keepsSyntax = false
        case .wrapper: keepsSyntax = true
        default: break
        }
        for child in node.children where child.leaves.upperBound > lower.leaf && child.leaves.lowerBound <= upper.leaf {
            if let previous {
                let gap = previous.range.upperBound <= child.range.lowerBound
                    ? text(previous.range.upperBound..<child.range.lowerBound) : ""
                let isBlank = !gap.isEmpty && gap.allSatisfy(\.isWhitespace)
                result += isGroup && !isBlank ? "\n\n" : gap
            }
            result += emit(child, from: lower, to: upper)
            previous = child
        }
        guard keepsSyntax, let first = node.children.first, let last = node.children.last,
              node.range.lowerBound <= first.range.lowerBound, last.range.upperBound <= node.range.upperBound else {
            return result
        }
        return text(node.range.lowerBound..<first.range.lowerBound) + result
            + text(last.range.upperBound..<node.range.upperBound)
    }
}
