import cmark_gfm
import cmark_gfm_extensions
import Foundation

extension ReadingNodeConverter {
    // MARK: - Blocks

    func blocks(of parent: ReadingNode, containers: [ReadingNode]) -> [ReadingBlock] {
        var flow = ReadingFlow(start: blockRange(parent).lowerBound)
        for node in children(of: parent) {
            switch cmark_node_get_type(node) {
            case CMARK_NODE_FOOTNOTE_DEFINITION:
                continue
            case CMARK_NODE_HTML_BLOCK:
                for token in htmlBlockTokens(node) {
                    if let tag = token.tag {
                        flow.tag(tag, range: token.range)
                    } else {
                        flow.text(token.text, range: token.range)
                    }
                }
            default:
                if let block = block(node, containers: containers) { flow.append(block) }
            }
        }
        return flow.finish()
    }

    func block(_ node: ReadingNode, containers: [ReadingNode]) -> ReadingBlock? {
        let range = blockRange(node)
        let kind: ReadingBlock.Kind
        switch cmark_node_get_type(node) {
        case CMARK_NODE_PARAGRAPH:
            let leaf = leaf(node, containers: containers)
            let children = inlines(of: node, leaf: leaf)
            let caption = imageCaptions[node].flatMap { caption in
                parsedRange(caption.first, leaf: leaf).map {
                    ReadingBlock.ImageCaption(start: original($0).lowerBound,
                                              repeatsImageDescription: caption.repeatsImageDescription)
                }
            }
            return ReadingBlock(kind: .paragraph(children), range: range, imageCaption: caption)
        case CMARK_NODE_HEADING:
            kind = .heading(level: Int(cmark_node_get_heading_level(node)),
                            inlines(of: node, leaf: leaf(node, containers: containers)))
        case CMARK_NODE_BLOCK_QUOTE:
            kind = .quote(blocks(of: node, containers: containers + [node]))
        case CMARK_NODE_LIST:
            kind = .list(list(node, containers: containers + [node]))
        case CMARK_NODE_CODE_BLOCK:
            kind = code(node, start: lines.offset(line: Int(cmark_node_get_start_line(node)),
                                                  column: Int(cmark_node_get_start_column(node))))
        case CMARK_NODE_THEMATIC_BREAK:
            kind = .rule
        default:
            guard typeName(node) == "table" else { return nil }
            kind = .table(table(node, containers: containers + [node]))
        }
        return ReadingBlock(kind: kind, range: range)
    }

    private func leaf(_ node: ReadingNode, containers: [ReadingNode]) -> Leaf {
        Leaf(line: Int(cmark_node_get_start_line(node)),
             blockOffset: Int(cmark_node_get_start_column(node)) - 1 + Int(node.pointee.internal_offset),
             containers: containers)
    }

    private func list(_ node: ReadingNode, containers: [ReadingNode]) -> ReadingList {
        let isOrdered = cmark_node_get_list_type(node) == CMARK_ORDERED_LIST
        let items = children(of: node).map { item in
            let task: ReadingListItem.Task? = typeName(item) == "tasklist"
                ? (cmark_gfm_extensions_get_tasklist_item_checked(item) ? .checked : .unchecked) : nil
            return ReadingListItem(task: task, blocks: blocks(of: item, containers: containers + [item]),
                                   range: blockRange(item))
        }
        return ReadingList(isOrdered: isOrdered, start: isOrdered ? Int(cmark_node_get_list_start(node)) : 1,
                           isTight: cmark_node_get_list_tight(node) != 0, items: items)
    }

    private func code(_ node: ReadingNode, start: Int) -> ReadingBlock.Kind {
        if let tex = mathTeX(at: start, isDisplay: true) { return .math(tex) }
        var text = cmark_node_get_literal(node).map { String(cString: $0) } ?? ""
        if text.hasSuffix("\n") { text.removeLast() }
        let info = cmark_node_get_fence_info(node).map { String(cString: $0) } ?? ""
        let language = info.split(whereSeparator: \.isWhitespace).first.map { $0.lowercased() }
        return .code(ReadingCode(language: language, text: text))
    }

    private func table(_ node: ReadingNode, containers: [ReadingNode]) -> ReadingTable {
        let columns = Int(cmark_gfm_extensions_get_table_columns(node))
        let alignments: [ReadingTable.Alignment?] = (0..<columns).map { index in
            switch cmark_gfm_extensions_get_table_alignments(node)?[index] {
            case UInt8(ascii: "l"): .left
            case UInt8(ascii: "c"): .center
            case UInt8(ascii: "r"): .right
            default: nil
            }
        }
        let rows = children(of: node).map { row in
            let isHeader = typeName(row) == "table_header"
            let cells = children(of: row).enumerated().map { index, cell in
                let inlines = inlines(of: cell, leaf: leaf(cell, containers: containers + [row]))
                let range = blockRange(cell)
                return ReadingTableCell(
                    isHeader: isHeader, rowSpan: 1, columnSpan: 1,
                    alignment: index < alignments.count ? alignments[index] : nil,
                    blocks: inlines.isEmpty ? [] : [ReadingBlock(kind: .plain(inlines), range: range)], range: range
                )
            }
            return ReadingTableRow(section: isHeader ? .head : .body, cells: cells, range: blockRange(row))
        }
        return ReadingTable(source: .markdown, caption: nil, rows: rows)
    }

    /// Raw HTML block tokens. Each literal line is the end of its source line after the container markers.
    private func htmlBlockTokens(_ node: ReadingNode) -> [HTMLPiece] {
        let html = rawHTML[node]
        let firstLine = Int(cmark_node_get_start_line(node))
        var literalStarts: [Int] = []
        var parsedStarts: [Int] = []
        var offset = 0
        for (index, line) in html.text.utf8.split(separator: 10, omittingEmptySubsequences: false).enumerated() {
            literalStarts.append(offset)
            parsedStarts.append(max(lines.end(of: firstLine + index) - line.count, lines.start(of: firstLine + index)))
            offset += line.count + 1
        }
        return htmlTokens(html) { byte in
            let index = max((literalStarts.lastIndex { $0 <= byte } ?? 0), 0)
            return parsedStarts[index] + byte - literalStarts[index]
        }
    }

    // MARK: - Inlines

    func inlines(of parent: ReadingNode, leaf: Leaf) -> [ReadingInline] {
        var run = ReadingInlineRun(trimsWhitespace: false)
        let nodes = children(of: parent)
        let ranges = inlineRanges(nodes, leaf: leaf)
        for (node, located) in zip(nodes, ranges) {
            let parsed = located ?? (run.end..<run.end)
            let range = located.map(original) ?? (run.end..<run.end)
            switch cmark_node_get_type(node) {
            case CMARK_NODE_HTML_INLINE:
                for token in htmlTokens(rawHTML[node], location: { parsed.lowerBound + $0 }) {
                    inlineHTML(token.tag, text: token.text, range: token.range, run: &run)
                }
            case CMARK_NODE_STRONG where cmark_node_get_type(parent) == CMARK_NODE_STRONG:
                // The HTML conversion writes one `<strong>` for strong emphasis directly inside strong emphasis.
                inlines(of: node, leaf: leaf).forEach { run.append($0) }
            default:
                if let kind = inlineKind(node, parsedStart: parsed.lowerBound, leaf: leaf) {
                    run.append(ReadingInline(kind: kind, range: range))
                }
            }
        }
        return run.finish()
    }

    /// Parsed-text ranges of sibling inlines. An inline ends no later than the next one starts, because the
    /// autolink extension shortens the text before a link without updating its recorded end.
    private func inlineRanges(_ nodes: [ReadingNode], leaf: Leaf) -> [Range<Int>?] {
        var ranges = nodes.map { parsedRange($0, leaf: leaf) }
        for index in ranges.indices.dropLast() {
            guard let range = ranges[index], let next = ranges[index + 1]?.lowerBound, next >= range.lowerBound
            else { continue }
            ranges[index] = range.lowerBound..<min(range.upperBound, next)
        }
        return ranges
    }

    private func inlineKind(_ node: ReadingNode, parsedStart: Int, leaf: Leaf) -> ReadingInline.Kind? {
        let literal = { cmark_node_get_literal(node).map { String(cString: $0) } ?? "" }
        switch cmark_node_get_type(node) {
        case CMARK_NODE_TEXT: return .text(literal())
        case CMARK_NODE_SOFTBREAK: return .softBreak
        case CMARK_NODE_LINEBREAK: return .lineBreak
        case CMARK_NODE_CODE: return mathTeX(at: parsedStart, isDisplay: false).map { .math($0) } ?? .code(literal())
        case CMARK_NODE_EMPH: return .styled(.emphasis, inlines(of: node, leaf: leaf))
        case CMARK_NODE_STRONG: return .styled(.strong, inlines(of: node, leaf: leaf))
        case CMARK_NODE_LINK:
            let destination = cmark_node_get_url(node).map { String(cString: $0) } ?? ""
            return .link(url: ReadingMarkdown.webURL(destination, relativeTo: baseURL), inlines(of: node, leaf: leaf))
        case CMARK_NODE_IMAGE: return .image(image(node, leaf: leaf))
        case CMARK_NODE_FOOTNOTE_REFERENCE: return footnoteReference(node)
        default:
            return typeName(node) == "strikethrough" ? .styled(.strikethrough, inlines(of: node, leaf: leaf)) : nil
        }
    }

    private func footnoteReference(_ node: ReadingNode) -> ReadingInline.Kind {
        let literal = cmark_node_get_literal(node).map { String(cString: $0) } ?? ""
        guard let definition = node.pointee.parent_footnote_def else { return .text(literal) }
        return .footnoteReference(ReadingFootnoteReference(
            label: cmark_node_get_literal(definition).map { String(cString: $0) } ?? "",
            number: Int(literal) ?? 0, occurrence: Int(node.pointee.footnote.ref_ix)
        ))
    }

    private func inlineHTML(_ tag: ReadingHTMLTag?, text: String, range: Range<Int>, run: inout ReadingInlineRun) {
        guard let tag else {
            run.appendRaw(text, range: range)
            return
        }
        if tag.name == "br" {
            run.append(ReadingInline(kind: .lineBreak, range: range, isRawHTMLBreak: true))
        } else if let wrapper = tag.inlineWrapper ?? (tag.name == "pre" ? .style(.code) : nil) {
            run.wrap(wrapper, closing: tag.isClosing, range: range)
        }
    }

    private func image(_ node: ReadingNode, leaf: Leaf) -> ReadingImage {
        let destination = cmark_node_get_url(node).map { String(cString: $0) } ?? ""
        let alt = ReadingInline.plainText(inlines(of: node, leaf: leaf))
        let location = locateImage(destination)
        let status: ReadingImage.Status = if let location {
            location.isAvailable ? .available : .missing
        } else {
            .blocked
        }
        let link = status == .available ? nil : ReadingMarkdown.webURL(destination, relativeTo: baseURL)
        return ReadingImage(alt: alt, path: location?.path, status: status, link: link)
    }
}

extension ReadingInline {
    static func plainText(_ inlines: [ReadingInline], hardBreak: String = "") -> String {
        inlines.map { inline in
            switch inline.kind {
            case let .text(text), let .code(text), let .math(text): text
            case .softBreak: "\n"
            case let .styled(_, children), let .link(_, children): plainText(children, hardBreak: hardBreak)
            case let .image(image): image.alt
            case .lineBreak: hardBreak
            case .footnoteReference: ""
            }
        }.joined()
    }
}
