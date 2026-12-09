import Foundation

/// Source for the reader’s item menus. Selection copy uses the article’s quote format.
public extension ReadingBlocks {
    /// The source offered by this block’s copy menu.
    ///
    /// - A code block, Mermaid diagram included, copies its literal code with its indentation, tabs and blank lines.
    /// - A raw HTML `<pre>` block copies its literal text.
    /// - A table copies its complete original GFM or HTML source.
    /// - Display math copies the TeX between the delimiters.
    func copySource(of block: ReadingBlock) -> String? {
        switch block.kind {
        case let .code(code):
            code.text
        case let .preformatted(children):
            Self.literalText(of: children).nilIfEmpty
        case .table:
            markdown(in: block.range)
        case let .math(tex):
            tex
        case .heading, .paragraph, .plain, .list, .quote, .rule:
            nil
        }
    }

    /// The TeX of inline math, or `nil` for any other inline.
    func copySource(of inline: ReadingInline) -> String? {
        if case let .math(tex) = inline.kind { tex } else { nil }
    }

    /// Finds the source of a block or inline formula by its UTF-8 range.
    func copySource(at range: Range<Int>) -> String? {
        var found: String?
        func visit(_ blocks: [ReadingBlock]) {
            for block in blocks where found == nil {
                if block.range == range, let source = copySource(of: block) {
                    found = source
                    return
                }
                switch block.kind {
                case let .paragraph(inlines), let .plain(inlines), let .heading(_, inlines):
                    visit(inlines)
                case let .list(list):
                    for item in list.items { visit(item.blocks) }
                case let .quote(children):
                    visit(children)
                case let .table(table):
                    visit((table.caption ?? []) + table.rows.flatMap { $0.cells.flatMap(\.blocks) })
                case .code, .preformatted, .math, .rule:
                    break
                }
            }
        }
        func visit(_ inlines: [ReadingInline]) {
            for inline in inlines where found == nil {
                if inline.range == range, let source = copySource(of: inline) {
                    found = source
                    return
                }
                switch inline.kind {
                case let .styled(_, children), let .link(_, children): visit(children)
                default: break
                }
            }
        }
        visit(blocks)
        for footnote in footnotes where found == nil { visit(footnote.blocks) }
        return found
    }

    /// The original sources in the order that their blocks appear in the web reader.
    public var copyControlSources: [String?] {
        webCopyBlocks.map { $0?.source }
    }

    /// The literal text of raw HTML `<pre>` content.
    private static func literalText(of inlines: [ReadingInline]) -> String {
        var text = ""
        for inline in inlines {
            switch inline.kind {
            case let .text(value), let .code(value), let .math(value): text += value
            case .softBreak, .lineBreak: text += "\n"
            case let .styled(_, children), let .link(_, children): text += literalText(of: children)
            case .image, .footnoteReference: break
            }
        }
        return text
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
