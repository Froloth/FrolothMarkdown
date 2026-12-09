import Foundation

/// Parses Markdown the way `ReadingMarkdown.html` does and converts the AST to `ReadingBlocks`.
struct ReadingBlocksBuilder {
    let markdown: String
    let baseURL: URL?
    let confirmedCaptions: Set<String>?
    let locateImage: (String) -> ReadingImage.Location?

    func build() -> ReadingBlocks {
        let protected = ReadingMarkdown.protectingMath(markdown)
        let document = GFMParser.parse(protected.text, options: .reading)
        let rawHTML = ReadingHTML(document: document, baseURL: baseURL)
        let captions = confirmedCaptions.map { ReadingImageCaptions(document: document, confirmed: $0).paragraphs } ?? [:]
        let converter = ReadingNodeConverter(
            math: protected,
            locateImage: locateImage,
            baseURL: baseURL,
            rawHTML: rawHTML,
            imageCaptions: captions
        )
        let content = converter.document(document)
        return ReadingBlocks(markdown: markdown, blocks: content.blocks, footnotes: content.footnotes)
    }
}

/// Converts a parsed `GFMDocument`. Ranges are computed in the parsed text and mapped back to the original Markdown.
final class ReadingNodeConverter {
    /// An allow-listed tag, or decoded text, with its source range.
    struct HTMLPiece {
        let tag: ReadingHTMLTag?
        let text: String
        let range: Range<Int>
    }

    private let mathMap: ReadingSourceMap
    private let math: [ProtectedMath.Edit]
    private let mathRanges: [Range<Int>]
    let locateImage: (String) -> ReadingImage.Location?
    let baseURL: URL?
    let rawHTML: ReadingHTML
    let imageCaptions: [Int: ReadingImageCaptions.Caption]

    init(
        math: ProtectedMath,
        locateImage: @escaping (String) -> ReadingImage.Location?,
        baseURL: URL?,
        rawHTML: ReadingHTML,
        imageCaptions: [Int: ReadingImageCaptions.Caption]
    ) {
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

    func document(_ document: GFMDocument) -> (blocks: [ReadingBlock], footnotes: [ReadingFootnote]) {
        let footnotes = document.footnotes.map { fn in
            let count = max(fn.referenceCount, 1)
            let anchors = ["fnref-" + fn.label] + (1..<count).map { "fnref-\(fn.label)-\($0 + 1)" }
            let range = original(fn.range)
            return ReadingFootnote(
                label: fn.label,
                number: fn.number,
                blocks: blocks(of: fn.blocks, start: range.lowerBound),
                backReferences: anchors,
                range: range
            )
        }
        return (blocks(of: document.blocks, start: 0), footnotes)
    }

    // MARK: - Raw HTML

    /// Decodes HTML character references with the WHATWG entity table.
    func decodeEntities(_ text: Substring) -> String {
        guard text.contains("&") else { return String(text) }
        return GFMEntities.unescapeHTML(String(text))
    }

    /// Maps raw HTML tokens to source ranges. `location` maps a literal byte to the parsed text.
    func htmlTokens(_ html: ReadingHTML.Literal, location: (Int) -> Int) -> [HTMLPiece] {
        let literal = html.text
        return html.tokens.compactMap { token in
            if case .omitted = token.content { return nil }
            let start = literal.utf8.distance(from: literal.startIndex, to: token.range.lowerBound)
            let end = literal.utf8.distance(from: literal.startIndex, to: token.range.upperBound)
            let range = original(location(start)..<max(location(start), location(end)))
            return HTMLPiece(
                tag: token.tag,
                text: token.tag == nil ? decodeEntities(literal[token.range]) : "",
                range: range
            )
        }
    }
}
