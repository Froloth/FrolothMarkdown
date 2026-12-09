import Foundation

enum GFMParser {
    static func parse(_ markdown: String, options: GFMOptions = .reading) -> GFMDocument {
        let bytes = Array(markdown.utf8)
        let blockParser = GFMBlockParser.parse(bytes: bytes, options: options)
        return assemble(blockResult: blockParser, options: options)
    }

    private static func assemble(blockResult: GFMBlockParseResult, options: GFMOptions) -> GFMDocument {
        var ids = GFMIDGenerator()
        var footnoteNumbers: [String: Int] = [:]
        var footnoteOccurrences: [String: Int] = [:]
        var orderedFootnoteKeys: [String] = []
        var parsedFootnoteBlocks: [String: [GFMBlock]] = [:]

        func resolveFootnote(_ rawLabel: String) -> GFMInline.Kind {
            guard options.contains(.footnotes),
                  let norm = GFMUnicode.normalizeReferenceLabel(rawLabel),
                  let def = blockResult.footnoteDefinitions[norm],
                  case let .footnoteDefinition(defLabel) = def.kind else {
                return .text("[^" + rawLabel + "]")
            }
            let number: Int
            if let existing = footnoteNumbers[norm] {
                number = existing
            } else {
                number = orderedFootnoteKeys.count + 1
                footnoteNumbers[norm] = number
                orderedFootnoteKeys.append(norm)
            }
            let occ = (footnoteOccurrences[norm] ?? 0) + 1
            footnoteOccurrences[norm] = occ
            return .footnoteReference(label: defLabel, number: number, occurrence: occ)
        }

        func convertChildren(_ parent: GFMBlockParser.MutableBlock, excludingFootnotes: Bool) -> [GFMBlock] {
            var blocks: [GFMBlock] = []
            for child in parent.children {
                if excludingFootnotes, case .footnoteDefinition = child.kind {
                    continue
                }
                if let converted = convertBlock(child) {
                    blocks.append(converted)
                }
            }
            return blocks
        }

        func convertBlock(_ block: GFMBlockParser.MutableBlock) -> GFMBlock? {
            let id = ids.next()
            let range = block.startOffset..<max(block.startOffset, block.endOffset)
            switch block.kind {
            case .paragraph:
                let inlines = GFMInlineParser.parse(
                    buffer: block.buffer,
                    references: blockResult.references,
                    options: options,
                    ids: &ids,
                    onTentativeFootnote: resolveFootnote
                )
                return GFMBlock(id: id, kind: .paragraph(inlines), range: range)

            case let .heading(level):
                let inlines = GFMInlineParser.parse(
                    buffer: block.buffer,
                    references: blockResult.references,
                    options: options,
                    ids: &ids,
                    onTentativeFootnote: resolveFootnote
                )
                return GFMBlock(id: id, kind: .heading(level: level, inlines), range: range)

            case .blockQuote:
                return GFMBlock(
                    id: id,
                    kind: .blockQuote(convertChildren(block, excludingFootnotes: false)),
                    range: range
                )

            case let .list(isOrdered, start, delimiter):
                let isTight = computeListTightness(block)
                let items = block.children.map { item in
                    let itemRange = item.startOffset..<max(item.startOffset, item.endOffset)
                    let task: GFMListItem.TaskState? = if case let .listItem(_, _, t, _, _, _) = item.kind {
                        t
                    } else {
                        nil
                    }
                    return GFMListItem(
                        id: ids.next(),
                        taskState: task,
                        blocks: convertChildren(item, excludingFootnotes: false),
                        range: itemRange
                    )
                }
                return GFMBlock(
                    id: id,
                    kind: .list(GFMList(
                        isOrdered: isOrdered, start: start, delimiter: delimiter, isTight: isTight, items: items
                    )),
                    range: range
                )

            case .indentedCodeBlock:
                var literal = GFMUnicode.decodeTextReplacingNUL(block.buffer.bytes[...])
                if !literal.hasSuffix("\n") { literal.append("\n") }
                return GFMBlock(id: id, kind: .codeBlock(info: nil, literal: literal, isFenced: false), range: range)

            case let .fencedCodeBlock(_, _, _, info, _):
                let literal = GFMUnicode.decodeTextReplacingNUL(block.buffer.bytes[...])
                return GFMBlock(id: id, kind: .codeBlock(info: info, literal: literal, isFenced: true), range: range)

            case .htmlBlock:
                var literal = GFMUnicode.decodeTextReplacingNUL(block.buffer.bytes[...])
                if !literal.isEmpty && !literal.hasSuffix("\n") { literal.append("\n") }
                return GFMBlock(id: id, kind: .htmlBlock(literal: literal, lineRanges: block.htmlLineRanges), range: range)

            case .thematicBreak:
                return GFMBlock(id: id, kind: .thematicBreak, range: range)

            case let .table(alignments, _):
                let gfmRows = block.tableRows.map { row in
                    let gfmCells = row.cells.map { cell in
                        let inlines = GFMInlineParser.parse(
                            buffer: cell.buffer,
                            references: blockResult.references,
                            options: options,
                            ids: &ids,
                            onTentativeFootnote: resolveFootnote
                        )
                        return GFMTableCell(id: ids.next(), inlines: inlines, range: cell.range)
                    }
                    return GFMTableRow(id: ids.next(), isHeader: row.isHeader, cells: gfmCells, range: row.range)
                }
                return GFMBlock(id: id, kind: .table(GFMTable(alignments: alignments, rows: gfmRows)), range: range)

            case .document, .listItem, .footnoteDefinition:
                return nil
            }
        }

        let bodyBlocks = convertChildren(blockResult.root, excludingFootnotes: true)

        var idx = 0
        while idx < orderedFootnoteKeys.count {
            let norm = orderedFootnoteKeys[idx]
            idx += 1
            if let def = blockResult.footnoteDefinitions[norm] {
                parsedFootnoteBlocks[norm] = convertChildren(def, excludingFootnotes: false)
            }
        }

        let footnotes: [GFMFootnoteDefinition] = orderedFootnoteKeys.compactMap { norm in
            guard let def = blockResult.footnoteDefinitions[norm],
                  case let .footnoteDefinition(label) = def.kind,
                  let number = footnoteNumbers[norm] else {
                return nil
            }
            let range = def.startOffset..<max(def.startOffset, def.endOffset)
            return GFMFootnoteDefinition(
                id: ids.next(),
                label: label,
                number: number,
                referenceCount: footnoteOccurrences[norm] ?? 0,
                blocks: parsedFootnoteBlocks[norm] ?? [],
                range: range
            )
        }

        return GFMDocument(blocks: bodyBlocks, footnotes: footnotes)
    }

    private static func computeListTightness(_ list: GFMBlockParser.MutableBlock) -> Bool {
        for (idx, item) in list.children.enumerated() {
            if item.lastLineBlank && idx + 1 < list.children.count {
                return false
            }
            for (cIdx, subitem) in item.children.enumerated() {
                if (idx + 1 < list.children.count || cIdx + 1 < item.children.count) && endsWithBlankLine(subitem) {
                    return false
                }
            }
        }
        return true
    }

    private static func endsWithBlankLine(_ node: GFMBlockParser.MutableBlock) -> Bool {
        if node.lastLineChecked {
            return node.lastLineBlank
        }
        switch node.kind {
        case .list, .listItem:
            if let last = node.children.last {
                node.lastLineChecked = true
                return endsWithBlankLine(last)
            }
        default:
            break
        }
        node.lastLineChecked = true
        return node.lastLineBlank
    }
}
