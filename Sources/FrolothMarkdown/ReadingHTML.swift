import Foundation

/// An allow-listed raw HTML tag with sanitized attributes.
struct ReadingHTMLTag: Equatable {
    let name: String
    let isClosing: Bool
    let rowSpan: Int?
    let columnSpan: Int?
    var linkURL: URL?

    var html: String {
        if isClosing { return "</\(name)>" }
        if let linkURL { return "<a href=\"\(ReadingMarkdown.escape(linkURL.absoluteString))\">" }
        let row = rowSpan.map { " rowspan=\"\($0)\"" } ?? ""
        let column = columnSpan.map { " colspan=\"\($0)\"" } ?? ""
        return "<\(name)\(row)\(column)>"
    }

    var inlineWrapper: ReadingInlineRun.Wrapper? {
        if let linkURL { return .link(linkURL) }
        return ReadingHTML.inlineStyles[name].map { .style($0) }
    }
}

/// Raw HTML in a parsed document, classified for both the HTML conversion and the document model.
struct ReadingHTML {
    enum TokenContent {
        case text
        case markup(ReadingHTMLTag?)
        case omitted
    }

    struct Token {
        let range: Range<String.Index>
        var content: TokenContent

        var tag: ReadingHTMLTag? {
            if case let .markup(tag) = content { return tag }
            return nil
        }
    }

    struct Literal {
        let text: String
        var tokens: [Token]
    }

    private struct Markup {
        let id: Int
        let index: Int
        let tag: ReadingHTMLTag?
    }

    private struct InlineContext {
        let groupID: Int
        let index: Int
        let insideLinkOrImage: Bool
    }

    private static let tableTags: Set<String> = [
        "table", "caption", "thead", "tbody", "tfoot", "tr", "td", "th", "colgroup", "col"
    ]
    // Consume quoted values before looking for the end of a tag, including in escaped tags.
    // swiftlint:disable:next large_tuple
    private static var tags: Regex<(Substring, Substring?, Substring?, Substring?)> {
        #/
        <!--[\s\S]*?(?:-->|\z)
        | <(\/?) ([A-Za-z][A-Za-z0-9_.:-]*) ((?:[^<>"']|"[^"]*"|'[^']*')*) >
        /#
    }
    private static let textSeparators = tableTags.union([
        "br", "p", "div", "li", "ol", "ul", "blockquote", "pre", "h1", "h2", "h3", "h4", "h5", "h6"
    ])

    static func plainText(_ html: String) -> String {
        // The parser emits script and style elements as separate raw HTML blocks.
        guard html.prefixMatch(of: #/(?i)\s*<(?:script|style)(?=[\s>])/#) == nil else { return "" }
        let text = html.replacing(tags) {
            $0.output.2.map { textSeparators.contains($0.lowercased()) } == true ? " " : ""
        }
        return GFMEntities.unescapeHTML(text)
    }

    private var literals: [Int: Literal] = [:]
    private var inlineContexts: [Int: InlineContext] = [:]
    private var inlineGroups: [Int: [GFMInline]] = [:]

    init(document: GFMDocument, baseURL: URL?) {
        let tokenizer = Tokenizer(baseURL: baseURL)
        var markup: [Markup] = []
        var nextGroupID = 0

        func record(id: Int, html: String) {
            let tokens = tokenizer.tokens(in: html)
            literals[id] = Literal(text: html, tokens: tokens)
            for (index, token) in tokens.enumerated() {
                guard case let .markup(tag) = token.content else { continue }
                markup.append(Markup(id: id, index: index, tag: tag))
            }
        }

        func walkInlines(_ inlines: [GFMInline], insideLinkOrImage: Bool) {
            let groupID = nextGroupID
            nextGroupID += 1
            inlineGroups[groupID] = inlines
            for (index, inline) in inlines.enumerated() {
                switch inline.kind {
                case let .htmlInline(raw):
                    inlineContexts[inline.id] = InlineContext(
                        groupID: groupID, index: index, insideLinkOrImage: insideLinkOrImage
                    )
                    record(id: inline.id, html: raw)
                case let .emphasis(ch), let .strong(ch), let .strikethrough(ch):
                    walkInlines(ch, insideLinkOrImage: insideLinkOrImage)
                case let .link(_, _, ch), let .image(_, _, ch, _):
                    walkInlines(ch, insideLinkOrImage: true)
                case .text, .softBreak, .lineBreak, .code, .footnoteReference:
                    break
                }
            }
        }

        func walkBlocks(_ blocks: [GFMBlock]) {
            for block in blocks {
                switch block.kind {
                case let .htmlBlock(literal, _):
                    record(id: block.id, html: literal)
                case let .paragraph(ins), let .heading(_, ins):
                    walkInlines(ins, insideLinkOrImage: false)
                case let .blockQuote(ch):
                    walkBlocks(ch)
                case let .list(list):
                    for item in list.items {
                        walkBlocks(item.blocks)
                    }
                case let .table(table):
                    for row in table.rows {
                        for cell in row.cells {
                            walkInlines(cell.inlines, insideLinkOrImage: false)
                        }
                    }
                case .codeBlock, .thematicBreak:
                    break
                }
            }
        }

        walkBlocks(document.blocks)
        for footnote in document.footnotes {
            walkBlocks(footnote.blocks)
        }
        classifyTableMarkup(markup)
    }

    func literal(for id: Int, fallback: String) -> Literal {
        if let literal = literals[id] { return literal }
        return Literal(text: fallback, tokens: [Token(range: fallback.startIndex..<fallback.endIndex, content: .text)])
    }

    func sanitizeHTML(id: Int, fallback: String) -> String {
        let html = literal(for: id, fallback: fallback)
        return html.tokens.map { token in
            if case .omitted = token.content { return "" }
            return token.tag?.html ?? html.text[token.range].replacingOccurrences(of: "<", with: "&lt;")
        }.joined()
    }

    /// A pair can span HTML blocks separated by Markdown. A nested pair still counts if its outer opener is unmatched.
    private static func pairedTableOpeners(_ markup: [Markup]) -> Set<Int> {
        var openTables: [Int] = []
        var paired: Set<Int> = []
        for (index, token) in markup.enumerated() {
            guard let tag = token.tag, tag.name == "table" else { continue }
            if tag.isClosing {
                if let start = openTables.popLast() { paired.insert(start) }
            } else {
                openTables.append(index)
            }
        }
        return paired
    }

    private mutating func classifyTableMarkup(_ markup: [Markup]) {
        let paired = Self.pairedTableOpeners(markup)
        // Each recognized table tracks whether its current flow is a cell.
        var cells: [Bool] = []
        var anchor: Markup?
        for (index, token) in markup.enumerated() {
            let name = token.tag?.name
            if let tag = token.tag, Self.tableTags.contains(tag.name) {
                anchor = nil
                updateTableContext(token, tag: tag, matchedOpener: paired.contains(index), cells: &cells)
            } else if name == "pre" {
                anchor = nil
            } else if !cells.isEmpty, name == nil || name == "a" {
                set(.omitted, for: token)
                if let tag = token.tag, cells.last == true {
                    if tag.isClosing { keepAnchor(from: anchor, to: token) }
                    anchor = tag.isClosing ? nil : token
                }
            } else if name == "a" {
                set(.text, for: token)
            }
        }
    }

    private mutating func updateTableContext(
        _ token: Markup, tag: ReadingHTMLTag, matchedOpener: Bool, cells: inout [Bool]
    ) {
        if tag.name == "table" {
            if matchedOpener {
                cells.append(false)
            } else if tag.isClosing {
                _ = cells.popLast()
            } else {
                set(.text, for: token)
            }
        } else if cells.isEmpty {
            if !tag.isClosing { set(.text, for: token) }
        } else {
            cells[cells.count - 1] = !tag.isClosing && (tag.name == "td" || tag.name == "th")
        }
    }

    private mutating func keepAnchor(from start: Markup?, to end: Markup) {
        guard let start, let openingTag = start.tag, let url = openingTag.linkURL, var closingTag = end.tag,
              sharesInlineRun(start.id, end.id) else { return }
        set(.markup(openingTag), for: start)
        closingTag.linkURL = url
        set(.markup(closingTag), for: end)
    }

    private mutating func set(_ content: TokenContent, for markup: Markup) {
        literals[markup.id]?.tokens[markup.index].content = content
    }

    private func sharesInlineRun(_ startID: Int, _ endID: Int) -> Bool {
        if startID == endID { return true }
        guard let start = inlineContexts[startID],
              let end = inlineContexts[endID],
              !start.insideLinkOrImage,
              !end.insideLinkOrImage,
              start.groupID == end.groupID,
              start.index < end.index,
              let group = inlineGroups[start.groupID] else { return false }
        // A Markdown paragraph can split a raw anchor into siblings. Leave its label as text if pairing
        // would cross a block boundary or wrap an interactive Markdown inline.
        for index in (start.index + 1)..<end.index {
            if Self.containsInteractiveInline(group[index]) { return false }
        }
        return true
    }

    private static func containsInteractiveInline(_ inline: GFMInline) -> Bool {
        switch inline.kind {
        case .link, .image, .footnoteReference:
            return true
        case let .emphasis(ch), let .strong(ch), let .strikethrough(ch):
            return ch.contains(where: containsInteractiveInline)
        case .text, .softBreak, .lineBreak, .code, .htmlInline:
            return false
        }
    }

    private struct Tokenizer {
        let baseURL: URL?

        private let attributes = #/
            [\x20\t\n\r\f]+ ([^\x20\t\n\r\f"'<>/=]+)
            (?: [\x20\t\n\r\f]* = [\x20\t\n\r\f]* ("[^"]*"|'[^']*'|[^\x20\t\n\r\f"'<>\x60=]+) )?
            /#
        private let whitespace = CharacterSet(charactersIn: " \t\n\r\u{0C}")

        func tokens(in html: String) -> [Token] {
            var tokens: [Token] = []
            var start = html.startIndex
            for match in html.matches(of: ReadingHTML.tags) {
                if start < match.range.lowerBound {
                    tokens.append(Token(range: start..<match.range.lowerBound, content: .text))
                }
                let tag = match.output.2.flatMap { name in
                    self.tag(named: name.lowercased(), closing: match.output.1 == "/", tail: match.output.3 ?? "")
                }
                tokens.append(Token(range: match.range, content: .markup(tag)))
                start = match.range.upperBound
            }
            if start < html.endIndex { tokens.append(Token(range: start..<html.endIndex, content: .text)) }
            return tokens
        }

        private func tag(named name: String, closing: Bool, tail: Substring) -> ReadingHTMLTag? {
            guard ReadingHTML.tableTags.contains(name) || ReadingHTML.inlineStyles[name] != nil
                || name == "br" || name == "pre" || name == "a" else { return nil }
            if closing {
                guard tail.trimmingCharacters(in: whitespace).isEmpty else { return nil }
                return ReadingHTMLTag(name: name, isClosing: true, rowSpan: nil, columnSpan: nil)
            }
            let isCell = name == "td" || name == "th"
            let keys: Set<String> = isCell ? ["rowspan", "colspan"] : name == "a" ? ["href"] : []
            guard let values = attributeValues(in: tail, keeping: keys) else { return nil }
            return ReadingHTMLTag(
                name: name, isClosing: false, rowSpan: numericSpan(values["rowspan"], limit: 65_534),
                columnSpan: numericSpan(values["colspan"], limit: 1_000), linkURL: linkURL(values["href"])
            )
        }

        private func attributeValues(in tail: Substring, keeping keys: Set<String>) -> [String: Substring]? {
            var end = tail.startIndex
            var values: [String: Substring] = [:]
            for match in tail.matches(of: attributes) {
                guard match.range.lowerBound == end else { return nil }
                end = match.range.upperBound
                let name = match.output.1.lowercased()
                if keys.contains(name), values[name] == nil {
                    // The first spelling wins, even if its value is invalid.
                    values[name] = match.output.2.map(unquoted) ?? ""
                }
            }
            let suffix = tail[end...].trimmingCharacters(in: whitespace)
            guard suffix.isEmpty || (suffix == "/" && tail.hasSuffix("/")) else { return nil }
            return values
        }

        private func unquoted(_ value: Substring) -> Substring {
            if value.first == "\"" || value.first == "'" { return value.dropFirst().dropLast() }
            return value
        }

        private func numericSpan(_ value: Substring?, limit: Int) -> Int? {
            guard let value, !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return min(Int(value) ?? limit, limit)
        }

        private func linkURL(_ value: Substring?) -> URL? {
            guard let value, !value.isEmpty else { return nil }
            var text = String(value)
            if text.contains("&") {
                text = GFMEntities.unescapeHTML(text)
            }
            let address = text.replacing(#/[\t\n\r]/#, with: "").trimmingCharacters(in: whitespace)
            return ReadingMarkdown.webURL(address, relativeTo: baseURL)
        }
    }

    static let inlineStyles: [String: ReadingInline.Style] = [
        "em": .emphasis, "strong": .strong, "sup": .superscript, "sub": .subscript, "code": .code
    ]
}

/// Inline content with open raw HTML formatting tags.
struct ReadingInlineRun {
    enum Wrapper: Equatable {
        case style(ReadingInline.Style)
        case link(URL)
    }

    private struct Level {
        let wrapper: Wrapper?
        let start: Int
        var items: [ReadingInline] = []

        mutating func append(_ inline: ReadingInline) {
            if case let .text(new) = inline.kind, let last = items.last, case let .text(old) = last.kind {
                let upper = max(last.range.upperBound, inline.range.upperBound)
                items[items.count - 1] = ReadingInline(kind: .text(old + new), range: last.range.lowerBound..<upper)
            } else {
                items.append(inline)
            }
        }
    }

    /// Raw HTML text in a flow drops leading and trailing white space, as a browser shows it.
    let trimsWhitespace: Bool
    private var levels: [Level] = [Level(wrapper: nil, start: 0)]
    private(set) var end = 0

    init(trimsWhitespace: Bool) {
        self.trimsWhitespace = trimsWhitespace
    }

    var isEmpty: Bool { levels.count == 1 && levels[0].items.isEmpty }

    mutating func append(_ inline: ReadingInline) {
        end = max(end, inline.range.upperBound)
        levels[levels.count - 1].append(inline)
    }

    /// Appends raw HTML text. White space runs show as one space.
    mutating func appendRaw(_ text: String, range: Range<Int>) {
        var collapsed = text.replacing(#/[ \t\n\r\u{0C}]+/#, with: " ")
        if trimsWhitespace, collapsed.hasPrefix(" ") {
            let previous = levels[levels.count - 1].items.last
            if isEmpty || { if case let .text(text) = previous?.kind { text.hasSuffix(" ") } else { false } }() {
                collapsed.removeFirst()
            }
        }
        guard !collapsed.isEmpty else { return }
        append(ReadingInline(kind: .text(collapsed), range: range))
    }

    mutating func wrap(_ wrapper: Wrapper, closing: Bool, range: Range<Int>) {
        if closing {
            guard let index = levels.lastIndex(where: { $0.wrapper == wrapper }), index > 0 else { return }
            end = max(end, range.upperBound)
            while levels.count > index { closeLast(end: range.upperBound) }
        } else {
            levels.append(Level(wrapper: wrapper, start: range.lowerBound))
            end = max(end, range.lowerBound)
        }
    }

    private mutating func closeLast(end closingEnd: Int) {
        let level = levels.removeLast()
        guard let wrapper = level.wrapper else { return }
        let kind: ReadingInline.Kind = switch wrapper {
        case let .style(style): .styled(style, level.items)
        case let .link(url): .link(url: url, level.items)
        }
        append(ReadingInline(kind: kind, range: level.start..<max(level.start, closingEnd)))
    }

    mutating func finish() -> [ReadingInline] {
        while levels.count > 1 { closeLast(end: end) }
        var items = levels[0].items
        if trimsWhitespace, let last = items.last, case let .text(text) = last.kind, text.hasSuffix(" ") {
            let trimmed = String(text.dropLast())
            if trimmed.isEmpty { items.removeLast() } else {
                items[items.count - 1] = ReadingInline(kind: .text(trimmed), range: last.range)
            }
        }
        levels = [Level(wrapper: nil, start: 0)]
        return items
    }
}
