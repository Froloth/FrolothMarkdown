import cmark_gfm
import cmark_gfm_extensions
import Foundation

typealias ReadingNode = UnsafeMutablePointer<cmark_node>

/// Parses Markdown the way `ReadingMarkdown.html` does and converts the tree to `ReadingBlocks`.
struct ReadingBlocksBuilder {
    let markdown: String
    let baseURL: URL?
    let confirmedCaptions: Set<String>?
    let locateImage: (String) -> ReadingImage.Location?

    func build() -> ReadingBlocks {
        _ = ReadingMarkdown.extensionsRegistered
        let protected = ReadingMarkdown.protectingMath(markdown)
        let options = Int32(CMARK_OPT_UNSAFE | CMARK_OPT_FOOTNOTES | CMARK_OPT_SOURCEPOS)
        guard let parser = Self.parser(options: options, extensions: ReadingMarkdown.readingExtensions) else {
            return fallback
        }
        defer { cmark_parser_free(parser) }
        protected.text.withCString { cmark_parser_feed(parser, $0, protected.text.utf8.count) }
        guard let root = cmark_parser_finish(parser) else { return fallback }
        defer { cmark_node_free(root) }
        ReadingMarkdown.correctTaskStates(in: root, markdown: protected.text)
        let converter = ReadingNodeConverter(
            math: protected, locateImage: locateImage, baseURL: baseURL,
            rawHTML: ReadingHTML(root: root, baseURL: baseURL),
            imageCaptions: confirmedCaptions.map { ReadingImageCaptions(root: root, confirmed: $0).paragraphs } ?? [:]
        )
        let content = converter.document(root)
        return ReadingBlocks(markdown: markdown, blocks: content.blocks, footnotes: content.footnotes)
    }

    private var fallback: ReadingBlocks {
        let range = 0..<markdown.utf8.count
        let text = ReadingInline(kind: .text(markdown), range: range)
        let block = ReadingBlock(kind: .plain([text]), range: range)
        return ReadingBlocks(markdown: markdown, blocks: [block], footnotes: [])
    }

    static func parser(options: Int32, extensions: [String]) -> UnsafeMutablePointer<cmark_parser>? {
        guard let parser = cmark_parser_new(options) else { return nil }
        for name in extensions {
            cmark_parser_attach_syntax_extension(parser, cmark_find_syntax_extension(name))
        }
        return parser
    }
}

/// Converts a parsed cmark tree. Ranges are computed in the parsed text and mapped back to the original Markdown.
final class ReadingNodeConverter {
    /// An allow-listed tag, or decoded text, with its source range.
    struct HTMLPiece {
        let tag: ReadingHTMLTag?
        let text: String
        let range: Range<Int>
    }

    /// The first line of a block that holds inlines and the containers around it.
    struct Leaf {
        let line: Int
        let blockOffset: Int
        let containers: [ReadingNode]
    }

    let lines: ReadingLines
    private let mathMap: ReadingSourceMap
    private let math: [ProtectedMath.Edit]
    private let mathRanges: [Range<Int>]
    let locateImage: (String) -> ReadingImage.Location?
    let baseURL: URL?
    let rawHTML: ReadingHTML
    let imageCaptions: [ReadingNode: ReadingImageCaptions.Caption]
    private var entities: [Substring: String] = [:]

    init(math: ProtectedMath,
         locateImage: @escaping (String) -> ReadingImage.Location?, baseURL: URL?, rawHTML: ReadingHTML,
         imageCaptions: [ReadingNode: ReadingImageCaptions.Caption]) {
        lines = ReadingLines(math.text)
        mathMap = math.map
        self.math = math.edits
        mathRanges = mathMap.rewrittenRanges
        self.locateImage = locateImage
        self.baseURL = baseURL
        self.rawHTML = rawHTML
        self.imageCaptions = imageCaptions
    }

    func original(_ range: Range<Int>) -> Range<Int> {
        mathMap.original(range)
    }

    /// The raw TeX when a code node at `offset` of the parsed text came from a math span.
    func mathTeX(at offset: Int, isDisplay: Bool) -> String? {
        guard let index = mathRanges.firstIndex(where: { $0.contains(offset) }),
              math[index].isDisplay == isDisplay else { return nil }
        return math[index].tex
    }

    func document(_ root: ReadingNode) -> (blocks: [ReadingBlock], footnotes: [ReadingFootnote]) {
        var footnotes: [ReadingFootnote] = []
        for node in children(of: root) where cmark_node_get_type(node) == CMARK_NODE_FOOTNOTE_DEFINITION {
            let label = String(cString: cmark_node_get_literal(node))
            let count = max(Int(node.pointee.footnote.def_count), 1)
            let anchors = ["fnref-" + label] + (1..<count).map { "fnref-\(label)-\($0 + 1)" }
            footnotes.append(ReadingFootnote(
                label: label, number: footnotes.count + 1, blocks: blocks(of: node, containers: [root, node]),
                backReferences: anchors, range: footnoteRange(node, label: label)
            ))
        }
        return (blocks(of: root, containers: [root]), footnotes)
    }

    func children(of node: ReadingNode) -> [ReadingNode] {
        var result: [ReadingNode] = []
        var child = cmark_node_first_child(node)
        while let current = child {
            result.append(current)
            child = cmark_node_next(current)
        }
        return result
    }

    func typeName(_ node: ReadingNode) -> String {
        String(cString: cmark_node_get_type_string(node))
    }

    // MARK: - Positions

    /// cmark records a footnote definition from its content. Start the range at its `[^label]:` marker.
    private func footnoteRange(_ node: ReadingNode, label: String) -> Range<Int> {
        let line = Int(cmark_node_get_start_line(node))
        let content = lines.offset(line: line, column: Int(cmark_node_get_start_column(node)))
        let marker = Array("[^\(label)]:".utf8)
        let start = lines.start(of: line)
        let found = stride(from: content - marker.count, through: start, by: -1).first { index in
            index + marker.count <= lines.bytes.count && Array(lines.bytes[index..<(index + marker.count)]) == marker
        }
        let range = blockRange(node)
        guard let found else { return range }
        return original(found..<found).lowerBound..<range.upperBound
    }

    /// The source range of a block. cmark end columns are inclusive.
    func blockRange(_ node: ReadingNode) -> Range<Int> {
        let start = lines.offset(line: Int(cmark_node_get_start_line(node)),
                                 column: Int(cmark_node_get_start_column(node)))
        var end = lines.offset(line: Int(cmark_node_get_end_line(node)),
                               column: Int(cmark_node_get_end_column(node)) + 1)
        while end > start, [10, 13].contains(lines.bytes[end - 1]) { end -= 1 }
        return original(start..<max(start, end))
    }

    /// The range of an inline in the parsed text, or `nil` when cmark did not record one.
    func parsedRange(_ node: ReadingNode, leaf: Leaf) -> Range<Int>? {
        let startLine = Int(cmark_node_get_start_line(node))
        guard startLine > 0 else { return nil }
        var start = offset(line: startLine, column: Int(cmark_node_get_start_column(node)), leaf: leaf)
        var end = offset(line: Int(cmark_node_get_end_line(node)), column: Int(cmark_node_get_end_column(node)) + 1,
                         leaf: leaf)
        if let length = autolinkLength(node) {
            // The autolink extension records a wrong start column. Its end column is right.
            start = max(end - length, lines.start(of: Int(cmark_node_get_end_line(node))))
        }
        if cmark_node_get_type(node) == CMARK_NODE_CODE {
            // cmark records the code span content. Include the backtick fences.
            let fence = Int(cmark_node_get_backtick_count(node))
            start = max(start - fence, 0)
            end = min(end + fence, lines.bytes.count)
        }
        return start..<max(start, end)
    }

    /// The source byte length of a link from the autolink extension, or of its text.
    /// Such a link and its only text child share their recorded columns, and the text is the source.
    private func autolinkLength(_ node: ReadingNode) -> Int? {
        let link: ReadingNode
        switch cmark_node_get_type(node) {
        case CMARK_NODE_LINK: link = node
        case CMARK_NODE_TEXT:
            guard let parent = cmark_node_parent(node), cmark_node_get_type(parent) == CMARK_NODE_LINK else {
                return nil
            }
            link = parent
        default: return nil
        }
        guard let text = cmark_node_first_child(link), text == cmark_node_last_child(link),
              cmark_node_get_type(text) == CMARK_NODE_TEXT,
              cmark_node_get_start_column(text) == cmark_node_get_start_column(link),
              cmark_node_get_end_column(text) == cmark_node_get_end_column(link),
              let literal = cmark_node_get_literal(text) else { return nil }
        return strlen(literal)
    }

    /// Converts a cmark inline position. Lines after the first are relative to the content after the container markers.
    private func offset(line: Int, column: Int, leaf: Leaf) -> Int {
        guard line > leaf.line else { return lines.offset(line: line, column: column) }
        let position = contentStart(line: line, containers: leaf.containers) + column - 1 - leaf.blockOffset
        return min(max(position, lines.start(of: line)), lines.end(of: line))
    }

    /// The byte where cmark starts the leaf content on a continuation line.
    private func contentStart(line: Int, containers: [ReadingNode]) -> Int {
        let bytes = lines.bytes
        let end = lines.end(of: line)
        var position = lines.start(of: line)
        for container in containers {
            switch cmark_node_get_type(container) {
            case CMARK_NODE_BLOCK_QUOTE:
                // A lazy continuation line keeps the offset where container matching stopped.
                guard let next = quoteMarker(position, end: end) else { return position }
                position = next
            case CMARK_NODE_ITEM:
                let list = container.pointee.as.list
                guard let next = advance(position, columns: Int(list.marker_offset + list.padding), end: end) else {
                    return position
                }
                position = next
            case CMARK_NODE_FOOTNOTE_DEFINITION:
                guard let next = advance(position, columns: 4, end: end) else { return position }
                position = next
            default:
                continue
            }
        }
        while position < end, bytes[position] == 32 || bytes[position] == 9 { position += 1 }
        return position
    }

    /// The byte after a block quote marker (up to three spaces, `>`, and one optional space or tab).
    private func quoteMarker(_ position: Int, end: Int) -> Int? {
        let bytes = lines.bytes
        var cursor = position
        while cursor < end, cursor - position < 3, bytes[cursor] == 32 { cursor += 1 }
        guard cursor < end, bytes[cursor] == 62 else { return nil }
        cursor += 1
        if cursor < end, bytes[cursor] == 32 || bytes[cursor] == 9 { cursor += 1 }
        return cursor
    }

    private func advance(_ position: Int, columns: Int, end: Int) -> Int? {
        var cursor = position
        var width = 0
        while width < columns, cursor < end, lines.bytes[cursor] == 32 || lines.bytes[cursor] == 9 {
            width += lines.bytes[cursor] == 9 ? 4 - width % 4 : 1
            cursor += 1
        }
        return width >= columns ? cursor : nil
    }

    // MARK: - Raw HTML

    /// Decodes HTML character references with cmark's entity table.
    func decodeEntities(_ text: Substring) -> String {
        guard text.contains("&") else { return String(text) }
        return String(text).replacing(#/&(?:#[xX][0-9A-Fa-f]{1,6}|#[0-9]{1,7}|[A-Za-z][A-Za-z0-9]{1,31});/#) { match in
            let entity = match.output
            if let decoded = entities[entity] { return decoded }
            let decoded = Self.decodeEntity(String(entity))
            entities[entity] = decoded
            return decoded
        }
    }

    private static func decodeEntity(_ entity: String) -> String {
        guard let root = cmark_parse_document(entity, entity.utf8.count, 0) else { return entity }
        defer { cmark_node_free(root) }
        guard let paragraph = cmark_node_first_child(root), let text = cmark_node_first_child(paragraph),
              cmark_node_get_type(text) == CMARK_NODE_TEXT, cmark_node_next(text) == nil,
              let literal = cmark_node_get_literal(text) else { return entity }
        return String(cString: literal)
    }

    /// Maps raw HTML tokens to source ranges. `location` maps a literal byte to the parsed text.
    func htmlTokens(_ html: ReadingHTML.Literal, location: (Int) -> Int) -> [HTMLPiece] {
        let literal = html.text
        return html.tokens.compactMap { token in
            if case .omitted = token.content { return nil }
            let start = literal.utf8.distance(from: literal.startIndex, to: token.range.lowerBound)
            let end = literal.utf8.distance(from: literal.startIndex, to: token.range.upperBound)
            let range = original(location(start)..<max(location(start), location(end)))
            return HTMLPiece(tag: token.tag, text: token.tag == nil ? decodeEntities(literal[token.range]) : "",
                             range: range)
        }
    }
}
