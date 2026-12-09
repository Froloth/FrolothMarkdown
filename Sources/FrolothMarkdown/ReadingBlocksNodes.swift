import Foundation

extension ReadingNodeConverter {
    // MARK: - Blocks

    func blocks(of gfmBlocks: [GFMBlock], start: Int) -> [ReadingBlock] {
        var flow = ReadingFlow(start: start)
        for gfmBlock in gfmBlocks {
            switch gfmBlock.kind {
            case let .htmlBlock(literal, lineRanges):
                for token in htmlBlockTokens(id: gfmBlock.id, literal: literal, lineRanges: lineRanges) {
                    if let tag = token.tag {
                        flow.tag(tag, range: token.range)
                    } else {
                        flow.text(token.text, range: token.range)
                    }
                }
            default:
                if let converted = block(gfmBlock) {
                    flow.append(converted)
                }
            }
        }
        return flow.finish()
    }

    func block(_ gfmBlock: GFMBlock) -> ReadingBlock? {
        let range = original(gfmBlock.range)
        let kind: ReadingBlock.Kind
        switch gfmBlock.kind {
        case let .paragraph(gfmInlines):
            let converted = inlines(gfmInlines)
            let caption = imageCaptions[gfmBlock.id].map { cap in
                ReadingBlock.ImageCaption(
                    start: original(cap.firstInlineRange).lowerBound,
                    repeatsImageDescription: cap.repeatsImageDescription
                )
            }
            return ReadingBlock(kind: .paragraph(converted), range: range, imageCaption: caption)

        case let .heading(level, gfmInlines):
            kind = .heading(level: level, inlines(gfmInlines))

        case let .blockQuote(children):
            kind = .quote(blocks(of: children, start: range.lowerBound))

        case let .list(gfmList):
            kind = .list(list(gfmList))

        case let .codeBlock(info, literal, _):
            kind = code(info: info, literal: literal, start: gfmBlock.range.lowerBound)

        case .thematicBreak:
            kind = .rule

        case let .table(gfmTable):
            kind = .table(table(gfmTable))

        case .htmlBlock:
            return nil
        }
        return ReadingBlock(kind: kind, range: range)
    }

    private func list(_ gfmList: GFMList) -> ReadingList {
        let items = gfmList.items.map { item in
            let task: ReadingListItem.Task? = item.taskState.map {
                $0 == .checked ? .checked : .unchecked
            }
            let itemRange = original(item.range)
            return ReadingListItem(
                task: task,
                blocks: blocks(of: item.blocks, start: itemRange.lowerBound),
                range: itemRange
            )
        }
        return ReadingList(
            isOrdered: gfmList.isOrdered,
            start: gfmList.isOrdered ? gfmList.start : 1,
            isTight: gfmList.isTight,
            items: items
        )
    }

    private func code(info: String?, literal: String, start: Int) -> ReadingBlock.Kind {
        if let tex = mathTeX(at: start, isDisplay: true) { return .math(tex) }
        var text = literal
        if text.hasSuffix("\n") { text.removeLast() }
        let language = info?.split(whereSeparator: \.isWhitespace).first.map { $0.lowercased() }
        return .code(ReadingCode(language: language, text: text))
    }

    private func table(_ gfmTable: GFMTable) -> ReadingTable {
        let alignments: [ReadingTable.Alignment?] = gfmTable.alignments.map { align in
            switch align {
            case .left: .left
            case .center: .center
            case .right: .right
            case .none: nil
            }
        }
        let rows = gfmTable.rows.map { row in
            let cells = row.cells.enumerated().map { index, cell in
                let converted = inlines(cell.inlines)
                let cellRange = original(cell.range)
                return ReadingTableCell(
                    isHeader: row.isHeader,
                    rowSpan: 1,
                    columnSpan: 1,
                    alignment: index < alignments.count ? alignments[index] : nil,
                    blocks: converted.isEmpty ? [] : [ReadingBlock(kind: .plain(converted), range: cellRange)],
                    range: cellRange
                )
            }
            return ReadingTableRow(
                section: row.isHeader ? .head : .body,
                cells: cells,
                range: original(row.range)
            )
        }
        return ReadingTable(source: .markdown, caption: nil, rows: rows)
    }

    /// Raw HTML block tokens mapped line-by-line back to original byte ranges.
    private func htmlBlockTokens(id: Int, literal: String, lineRanges: [Range<Int>]) -> [HTMLPiece] {
        let html = rawHTML.literal(for: id, fallback: literal)
        var literalStarts: [Int] = []
        var offset = 0
        for line in html.text.utf8.split(separator: 10, omittingEmptySubsequences: false) {
            literalStarts.append(offset)
            offset += line.count + 1
        }
        return htmlTokens(html) { byte in
            guard !lineRanges.isEmpty else { return byte }
            let index = min(max((literalStarts.lastIndex { $0 <= byte } ?? 0), 0), lineRanges.count - 1)
            let lineRange = lineRanges[index]
            return min(lineRange.lowerBound + (byte - literalStarts[index]), lineRange.upperBound)
        }
    }

    // MARK: - Inlines

    func inlines(_ gfmInlines: [GFMInline], parentIsStrong: Bool = false) -> [ReadingInline] {
        var run = ReadingInlineRun(trimsWhitespace: false)
        for inline in gfmInlines {
            let parsed = inline.range
            let range = original(parsed)
            switch inline.kind {
            case let .htmlInline(raw):
                for token in htmlTokens(
                    rawHTML.literal(for: inline.id, fallback: raw),
                    location: { parsed.lowerBound + $0 }
                ) {
                    inlineHTML(token.tag, text: token.text, range: token.range, run: &run)
                }

            case let .strong(children) where parentIsStrong:
                // The HTML conversion writes one `<strong>` for strong emphasis directly inside strong emphasis.
                inlines(children, parentIsStrong: true).forEach { run.append($0) }

            default:
                if let kind = inlineKind(inline) {
                    run.append(ReadingInline(kind: kind, range: range))
                }
            }
        }
        return run.finish()
    }

    private func inlineKind(_ inline: GFMInline) -> ReadingInline.Kind? {
        switch inline.kind {
        case let .text(s):
            return .text(s)
        case .softBreak:
            return .softBreak
        case .lineBreak:
            return .lineBreak
        case let .code(s):
            return mathTeX(at: inline.range.lowerBound, isDisplay: false).map { .math($0) } ?? .code(s)
        case let .emphasis(ch):
            return .styled(.emphasis, inlines(ch))
        case let .strong(ch):
            return .styled(.strong, inlines(ch, parentIsStrong: true))
        case let .strikethrough(ch):
            return .styled(.strikethrough, inlines(ch))
        case let .link(destination, _, ch):
            return .link(url: ReadingMarkdown.webURL(destination, relativeTo: baseURL), inlines(ch))
        case let .image(destination, _, ch, _):
            return .image(image(destination: destination, children: ch))
        case let .footnoteReference(label, number, occurrence):
            return .footnoteReference(ReadingFootnoteReference(
                label: label, number: number, occurrence: occurrence
            ))
        case .htmlInline:
            return nil
        }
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

    private func image(destination: String, children: [GFMInline]) -> ReadingImage {
        let alt = ReadingInline.plainText(inlines(children))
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
