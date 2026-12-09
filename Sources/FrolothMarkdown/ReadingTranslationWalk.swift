import Foundation

public extension ReadingBlocks {
    /// The translation units of the document in reading order. Unit `id` values count from 0.
    var translationUnits: [ReadingTranslationUnit] {
        var walk = ReadingTranslationWalk(translations: nil)
        _ = walk.document(self)
        return walk.units
    }

    /// The model with the given units replaced by their translations.
    ///
    /// The result has the same blocks, block kinds, and source ranges. A unit without a translation, or with a
    /// translation that lost a code span, inline math, or footnote reference, keeps its original inlines.
    func translated(_ translations: [Int: ReadingTranslatedUnit]) -> ReadingBlocks {
        var walk = ReadingTranslationWalk(translations: translations)
        return walk.document(self)
    }
}

public extension ReadingTranslationUnit {
    /// Whether `translated(_:)` shows this translation instead of the original inlines.
    func accepts(_ translation: ReadingTranslatedUnit) -> Bool {
        inlines(for: translation) != nil
    }
}

/// Visits every inline container in a fixed order. It collects the units and, with translations, replaces them.
struct ReadingTranslationWalk {
    let translations: [Int: ReadingTranslatedUnit]?
    private(set) var units: [ReadingTranslationUnit] = []
    /// The source ranges of the translated units and their new inlines, for `translatedMarkdown(_:)`.
    private(set) var replacements: [ReadingTranslationReplacement] = []
    /// Whether the walk is inside a raw HTML table, whose cells are HTML rather than Markdown.
    private var inHTMLTable = false

    init(translations: [Int: ReadingTranslatedUnit]?) {
        self.translations = translations
    }

    mutating func document(_ model: ReadingBlocks) -> ReadingBlocks {
        let body = blocks(model.blocks)
        let footnotes = model.footnotes.map { note in
            ReadingFootnote(label: note.label, number: note.number, blocks: blocks(note.blocks),
                            backReferences: note.backReferences, range: note.range)
        }
        return ReadingBlocks(markdown: model.markdown, blocks: body, footnotes: footnotes)
    }

    private mutating func blocks(_ blocks: [ReadingBlock]) -> [ReadingBlock] {
        // Raw HTML can join out-of-cell text into a single run whose source spans other blocks.
        let markupRanges: [Range<Int>] = translations == nil ? [] : blocks.compactMap { block in
            switch block.kind {
            case .table(let table) where table.source == .html: block.range
            case .preformatted: block.range
            default: nil
            }
        }
        var result: [ReadingBlock] = []
        for block in blocks {
            let translatedKind = kind(block.kind, preserving: markupRanges)
            result.append(ReadingBlock(kind: translatedKind, range: block.range, imageCaption: block.imageCaption))
        }
        return result
    }

    private mutating func kind(_ kind: ReadingBlock.Kind, preserving markupRanges: [Range<Int>]) -> ReadingBlock.Kind {
        switch kind {
        case let .heading(level, children): .heading(level: level, inlines(children))
        case let .paragraph(children): .paragraph(inlines(children))
        case let .plain(children): .plain(inlines(children, preserving: markupRanges))
        case let .list(list): .list(self.list(list))
        case let .quote(children): .quote(blocks(children))
        case let .table(table): .table(self.table(table))
        case .code, .preformatted, .math, .rule: kind
        }
    }

    private mutating func list(_ list: ReadingList) -> ReadingList {
        var items: [ReadingListItem] = []
        for item in list.items {
            items.append(ReadingListItem(task: item.task, blocks: blocks(item.blocks), range: item.range))
        }
        return ReadingList(isOrdered: list.isOrdered, start: list.start, isTight: list.isTight, items: items)
    }

    private mutating func table(_ table: ReadingTable) -> ReadingTable {
        let outer = inHTMLTable
        inHTMLTable = outer || table.source == .html
        defer { inHTMLTable = outer }
        var caption: [ReadingBlock]?
        if let blocks = table.caption { caption = self.blocks(blocks) }
        var rows: [ReadingTableRow] = []
        for row in table.rows {
            var cells: [ReadingTableCell] = []
            for cell in row.cells {
                cells.append(ReadingTableCell(
                    isHeader: cell.isHeader, rowSpan: cell.rowSpan, columnSpan: cell.columnSpan,
                    alignment: cell.alignment, blocks: blocks(cell.blocks), range: cell.range))
            }
            rows.append(ReadingTableRow(section: row.section, cells: cells, range: row.range))
        }
        return ReadingTable(source: table.source, caption: caption, rows: rows)
    }

    /// Splits the inlines at images and hard line breaks and handles each run between them as one unit.
    private mutating func inlines(_ inlines: [ReadingInline], preserving markupRanges: [Range<Int>] = [])
        -> [ReadingInline] {
        var result: [ReadingInline] = []
        var run: [ReadingInline] = []
        for inline in inlines {
            if ReadingTranslationUnit.isSeparator(inline) {
                result += unit(run, preserving: markupRanges)
                run = []
                result.append(separator(inline))
            } else {
                run.append(inline)
            }
        }
        return result + unit(run, preserving: markupRanges)
    }

    private mutating func unit(_ inlines: [ReadingInline], preserving markupRanges: [Range<Int>]) -> [ReadingInline] {
        let unit = ReadingTranslationUnit(id: units.count, pieces: ReadingTranslationUnit.pieces(of: inlines))
        guard unit.hasText else { return inlines }
        units.append(unit)
        guard let translation = translations?[unit.id], let translated = unit.inlines(for: translation),
              let first = inlines.first, let last = inlines.last else { return inlines }
        let range = first.range.lowerBound..<last.range.upperBound
        if !markupRanges.contains(where: { $0.overlaps(range) }) {
            replacements.append(ReadingTranslationReplacement(range: range, inlines: translated, html: inHTMLTable))
        }
        return translated
    }

    /// Keeps a separator and translates the description of each image in it.
    private mutating func separator(_ inline: ReadingInline) -> ReadingInline {
        switch inline.kind {
        case let .image(image):
            return ReadingInline(kind: .image(self.image(image, range: inline.range)), range: inline.range)
        case let .styled(style, children):
            var mapped: [ReadingInline] = []
            for child in children { mapped.append(separator(child)) }
            return ReadingInline(kind: .styled(style, mapped), range: inline.range)
        case let .link(url, children):
            var mapped: [ReadingInline] = []
            for child in children { mapped.append(separator(child)) }
            return ReadingInline(kind: .link(url: url, mapped), range: inline.range)
        case .text, .softBreak, .lineBreak, .code, .math, .footnoteReference:
            return inline
        }
    }

    private mutating func image(_ image: ReadingImage, range: Range<Int>) -> ReadingImage {
        let source = ReadingInline(kind: .text(image.alt), range: range)
        let piece = ReadingTranslationUnit.Piece(text: image.alt, isFixed: false, source: source, wrappers: [])
        let unit = ReadingTranslationUnit(id: units.count, pieces: [piece])
        guard unit.hasText else { return image }
        units.append(unit)
        guard let translation = translations?[unit.id] else { return image }
        let alt = translation.segments.map(\.text).joined()
        guard !alt.isEmpty else { return image }
        return ReadingImage(alt: alt, path: image.path, status: image.status, link: image.link)
    }
}
