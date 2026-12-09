import Foundation

extension ReadingMarkdown {
    /// The text of `markdown` without its formatting. White space runs become one space.
    public static func plainText(_ markdown: String) -> String {
        plainTexts(markdown, excludingLeadingHeading: false).search
    }

    /// Search text and the prose used to estimate reading time, from one parse.
    public static func plainTexts(
        _ markdown: String, excludingLeadingHeading: Bool
    ) -> (search: String, prose: String) {
        guard !markdown.isEmpty else { return ("", "") }
        let document = GFMParser.parse(markdown, options: [.table, .strikethrough, .autolink, .tasklist, .footnotes])
        var search = ""
        var prose = ""

        func emit(_ text: String, isCodeBlock: Bool = false, excluded: Bool) {
            search += text
            if !excluded {
                prose += isCodeBlock ? " " : text
            }
        }

        func walkInlines(_ inlines: [GFMInline], excluded: Bool) {
            for inline in inlines {
                switch inline.kind {
                case let .text(s), let .code(s):
                    emit(s, excluded: excluded)
                case let .htmlInline(raw):
                    emit(ReadingHTML.plainText(raw), excluded: excluded)
                case .softBreak, .lineBreak:
                    emit(" ", excluded: excluded)
                case let .emphasis(ch), let .strong(ch), let .strikethrough(ch),
                     let .link(_, _, ch), let .image(_, _, ch, _):
                    walkInlines(ch, excluded: excluded)
                case .footnoteReference:
                    break
                }
            }
        }

        func walkBlocks(_ blocks: [GFMBlock], excludeFirstHeading: Bool) {
            for (index, block) in blocks.enumerated() {
                switch block.kind {
                case let .paragraph(inlines):
                    walkInlines(inlines, excluded: false)
                    emit(" ", excluded: false)
                case let .heading(_, inlines):
                    let excluded = excludeFirstHeading && index == 0
                    walkInlines(inlines, excluded: excluded)
                    emit(" ", excluded: false)
                case let .blockQuote(children):
                    walkBlocks(children, excludeFirstHeading: false)
                case let .list(list):
                    for item in list.items {
                        walkBlocks(item.blocks, excludeFirstHeading: false)
                    }
                case let .codeBlock(_, literal, _):
                    emit(" " + literal + " ", isCodeBlock: true, excluded: false)
                case let .htmlBlock(literal, _):
                    let isPre = literal.prefixMatch(of: #/(?i)\s*<pre(?=[\s>])/#) != nil
                    emit(" " + ReadingHTML.plainText(literal) + " ", isCodeBlock: isPre, excluded: false)
                case .thematicBreak:
                    break
                case let .table(table):
                    for row in table.rows {
                        for cell in row.cells {
                            walkInlines(cell.inlines, excluded: false)
                            emit(" ", excluded: false)
                        }
                    }
                }
            }
        }

        walkBlocks(document.blocks, excludeFirstHeading: excludingLeadingHeading)
        for footnote in document.footnotes {
            walkBlocks(footnote.blocks, excludeFirstHeading: false)
        }
        return (search.split(whereSeparator: \.isWhitespace).joined(separator: " "), prose)
    }

    static func captionText(from inlines: ArraySlice<GFMInline>) -> (text: String, hasLink: Bool)? {
        var text = ""
        var hasLink = false

        func walk(_ slice: ArraySlice<GFMInline>) -> Bool {
            for inline in slice {
                switch inline.kind {
                case .image, .htmlInline:
                    return false
                case let .text(s), let .code(s):
                    text += s
                case .softBreak, .lineBreak:
                    text += " "
                case let .emphasis(ch), let .strong(ch), let .strikethrough(ch):
                    if !walk(ch[...]) { return false }
                case let .link(_, _, ch):
                    hasLink = true
                    if !walk(ch[...]) { return false }
                case .footnoteReference:
                    hasLink = true
                }
            }
            return true
        }

        guard walk(inlines) else { return nil }
        return (normalizedCaption(text), hasLink)
    }

    static func normalizedCaption(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // ICU scanned a 1.6 MB saved page about nine times faster than Swift Regex with the same patterns.
    // ICU also compares the closing tag of a credit without case, as HTML does.
    private static let figureCaption = captionPattern(#"<figcaption\b[^>]*>([\s\S]*?)</figcaption\s*>"#)
    private static let creditCaption = captionPattern(#"""
        <(p|div|span)\b[^>]*?\sclass\s*=\s*
        (?:"(?:[^"]*\s)?(?:caption|Image-styles__CreditStyled-[^"\s]+)(?:\s[^"]*)?"
        | '(?:[^']*\s)?(?:caption|Image-styles__CreditStyled-[^'\s]+)(?:\s[^']*)?')
        [^>]*>([\s\S]*?)</\1\s*>
        """#)

    private static func captionPattern(_ pattern: String) -> NSRegularExpression {
        // The patterns are constant.
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .allowCommentsAndWhitespace])
    }

    /// The normalized caption texts that a saved HTML page marks with `figcaption` or a caption class.
    public static func imageCaptionTexts(in cachedHTML: String) -> Set<String> {
        let html = cachedHTML as NSString
        let whole = NSRange(location: 0, length: html.length)
        let figures = figureCaption.matches(in: cachedHTML, range: whole).map { html.substring(with: $0.range(at: 1)) }
        let credits = creditCaption.matches(in: cachedHTML, range: whole).map { html.substring(with: $0.range(at: 2)) }
        return Set((figures + credits).map { normalizedCaption(html: $0) }.filter { !$0.isEmpty })
    }

    /// Produces the text used to match an HTML caption against a Markdown image caption.
    public static func normalizedCaption(html: String) -> String {
        normalizedCaption(ReadingHTML.plainText(html))
    }

    /// The step of `rewritingImages` that failed.
    public enum RewriteFailure: Error, Sendable, Equatable {
        /// The parser or the tree iterator could not be created.
        case allocate
        /// The parser returned no document.
        case parse
        /// The document could not be written as Markdown.
        case render
    }

    /// Changes image destinations while preserving unrelated Markdown syntax.
    /// - Parameter destination: Receives each image destination as written. It returns the new destination,
    ///   or `nil` to keep the image.
    /// - Returns: The rewritten Markdown, or `nil` when no destination changed.
    public static func rewritingImages(
        in markdown: String, destination: (String) -> String?
    ) throws(RewriteFailure) -> String? {
        let document = GFMParser.parse(markdown, options: [.table, .strikethrough, .autolink, .tasklist, .footnotes])
        let sourceBytes = Array(markdown.utf8)
        var edits: [(range: Range<Int>, replacement: String)] = []

        func visitInlines(_ inlines: [GFMInline]) {
            for inline in inlines {
                switch inline.kind {
                case let .image(currentDest, title, children, syntax):
                    if let newDest = destination(currentDest) {
                        switch syntax {
                        case let .inline(destRange, isAngleBracketed):
                            let formatted = formatInlineDestination(newDest, insideExistingAngles: isAngleBracketed)
                            edits.append((destRange, formatted))
                        case .reference:
                            let alt = extractAltSource(in: sourceBytes, imageRange: inline.range)
                                ?? flattenedPlainAlt(children)
                            let formattedDest = formatInlineDestination(newDest, insideExistingAngles: false)
                            let titlePart = title.map {
                                " \"\($0.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\""
                            } ?? ""
                            edits.append((inline.range, "![\(alt)](\(formattedDest)\(titlePart))"))
                        }
                    }
                    visitInlines(children)
                case let .emphasis(ch), let .strong(ch), let .strikethrough(ch), let .link(_, _, ch):
                    visitInlines(ch)
                case .text, .softBreak, .lineBreak, .code, .htmlInline, .footnoteReference:
                    break
                }
            }
        }

        func visitBlocks(_ blocks: [GFMBlock]) {
            for block in blocks {
                switch block.kind {
                case let .paragraph(ins), let .heading(_, ins):
                    visitInlines(ins)
                case let .blockQuote(ch):
                    visitBlocks(ch)
                case let .list(list):
                    list.items.forEach { visitBlocks($0.blocks) }
                case let .table(table):
                    table.rows.forEach { $0.cells.forEach { visitInlines($0.inlines) } }
                case .codeBlock, .htmlBlock, .thematicBreak:
                    break
                }
            }
        }

        visitBlocks(document.blocks)
        for footnote in document.footnotes {
            visitBlocks(footnote.blocks)
        }
        guard !edits.isEmpty else { return nil }

        // Sort descending by lowerBound and skip nested edits contained within an enclosing replacement.
        edits.sort { lhs, rhs in
            if lhs.range.lowerBound != rhs.range.lowerBound {
                return lhs.range.lowerBound > rhs.range.lowerBound
            }
            return lhs.range.upperBound > rhs.range.upperBound
        }
        var nonOverlapping: [(range: Range<Int>, replacement: String)] = []
        var fullReplacements: [Range<Int>] = []
        for edit in edits {
            if fullReplacements.contains(where: {
                $0.lowerBound <= edit.range.lowerBound && edit.range.upperBound <= $0.upperBound
            }) {
                continue
            }
            nonOverlapping.append(edit)
            fullReplacements.append(edit.range)
        }

        var outputBytes = sourceBytes
        for edit in nonOverlapping {
            outputBytes.replaceSubrange(edit.range, with: edit.replacement.utf8)
        }
        return String(decoding: outputBytes, as: UTF8.self)
    }

    private static func formatInlineDestination(_ value: String, insideExistingAngles: Bool) -> String {
        if insideExistingAngles {
            return escapeAngleDestination(value)
        }
        if needsAngleBrackets(value) {
            return "<" + escapeAngleDestination(value) + ">"
        }
        return value
    }

    private static func escapeAngleDestination(_ value: String) -> String {
        var out = ""
        for ch in value {
            if ch == "<" || ch == ">" || ch == "\\" {
                out.append("\\")
                out.append(ch)
            } else if ch == "\r" || ch == "\n" {
                out.append(" ")
            } else {
                out.append(ch)
            }
        }
        return out
    }

    private static func needsAngleBrackets(_ value: String) -> Bool {
        guard !value.isEmpty else { return true }
        var parenDepth = 0
        for b in value.utf8 {
            if b <= 0x20 || b == 0x7F || b == UInt8(ascii: "<") || b == UInt8(ascii: ">") {
                return true
            }
            if b == UInt8(ascii: "(") {
                parenDepth += 1
            } else if b == UInt8(ascii: ")") {
                parenDepth -= 1
                if parenDepth < 0 { return true }
            }
        }
        return parenDepth != 0
    }

    private static func extractAltSource(in bytes: [UInt8], imageRange: Range<Int>) -> String? {
        let start = imageRange.lowerBound
        let end = min(imageRange.upperBound, bytes.count)
        guard start + 2 < end, bytes[start] == UInt8(ascii: "!"), bytes[start + 1] == UInt8(ascii: "[") else {
            return nil
        }
        let altStart = start + 2
        var cursor = altStart
        var depth = 1
        while cursor < end {
            let b = bytes[cursor]
            if b == UInt8(ascii: "\\") && cursor + 1 < end {
                cursor += 2
            } else if b == UInt8(ascii: "[") {
                depth += 1
                cursor += 1
            } else if b == UInt8(ascii: "]") {
                depth -= 1
                if depth == 0 {
                    return String(decoding: bytes[altStart..<cursor], as: UTF8.self)
                }
                cursor += 1
            } else {
                cursor += 1
            }
        }
        return nil
    }

    private static func flattenedPlainAlt(_ inlines: [GFMInline]) -> String {
        inlines.map { inline in
            switch inline.kind {
            case let .text(s), let .code(s): s
            case .softBreak, .lineBreak: " "
            case let .emphasis(ch), let .strong(ch), let .strikethrough(ch),
                 let .link(_, _, ch), let .image(_, _, ch, _):
                flattenedPlainAlt(ch)
            case .htmlInline, .footnoteReference: ""
            }
        }.joined()
    }
}
