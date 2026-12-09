import Foundation

/// Marks a run of `ReadingTranslationUnit.text` with the index of its piece in `ReadingTranslationUnit.pieces`.
public enum ReadingTranslationPieceAttribute: AttributedStringKey {
    public typealias Value = Int
    public static let name = "FrolothMarkdown.translationPiece"
}

/// One run of inline content that a translator receives as a whole, such as a paragraph or a table cell.
///
/// Images and hard line breaks end a unit. Code blocks, display math, and link addresses are never in a unit.
public struct ReadingTranslationUnit: Sendable, Equatable {
    public struct Piece: Sendable, Equatable {
        /// The text that the translator sees for this piece.
        public let text: String
        /// A fixed piece is a code span, inline math, or a footnote reference. Its text must come back unchanged.
        public let isFixed: Bool
        let source: ReadingInline
        let wrappers: [ReadingTranslationWrapper]
    }

    /// The position of the unit in the document, starting at 0.
    public let id: Int
    public let pieces: [Piece]

    /// The source text without formatting. Fixed pieces appear as their literal text.
    public var plainText: String { pieces.map(\.text).joined() }

    /// The source text with one run for each piece. Each run carries `ReadingTranslationPieceAttribute`.
    public var text: AttributedString {
        var result = AttributedString()
        for (index, piece) in pieces.enumerated() {
            var run = AttributedString(piece.text)
            run[ReadingTranslationPieceAttribute.self] = index
            result += run
        }
        return result
    }

    /// The pieces whose runs must be excluded from translation.
    public var fixedPieces: [Int] { pieces.indices.filter { pieces[$0].isFixed } }

    /// The UTF-8 source range from the first piece to the last. A reader uses it to translate visible units first.
    public var sourceRange: Range<Int> {
        let ranges = pieces.map(\.source.range)
        guard let lower = ranges.map(\.lowerBound).min(), let upper = ranges.map(\.upperBound).max() else {
            return 0..<0
        }
        return lower..<upper
    }
}

public extension ReadingTranslationUnit {
    /// A unit for plain text that is not part of the model, such as the document title.
    /// It returns `nil` when the text has no letter to translate.
    /// A single Latin word, such as the title "Markdown", is left out. It is usually a name, and the translator
    /// guesses its meaning without context ("Markdown" became "가격 인하", a price cut).
    init?(text: String, id: Int) {
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard word.wholeMatch(of: #/[\p{Latin}\d][\p{Latin}\d.'’-]*/#) == nil else { return nil }
        let source = ReadingInline(kind: .text(text), range: 0..<0)
        self.init(id: id, pieces: Self.pieces(of: [source]))
        guard hasText else { return nil }
    }

    /// The translated text of a unit that `init(text:id:)` made.
    func text(of translation: ReadingTranslatedUnit) -> String? {
        guard accepts(translation) else { return nil }
        let text = translation.segments.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

/// The translation of one unit, as text segments that refer back to the pieces of the unit.
public struct ReadingTranslatedUnit: Sendable, Equatable, Codable {
    public struct Segment: Sendable, Equatable, Codable {
        /// The piece that this text belongs to, or `nil` when the translator did not attribute it.
        public let piece: Int?
        public let text: String

        public init(piece: Int?, text: String) {
            self.piece = piece
            self.text = text
        }
    }

    public let segments: [Segment]

    public init(segments: [Segment]) {
        self.segments = segments
    }

    /// Reads a formatted translation whose runs kept `ReadingTranslationPieceAttribute`.
    public init(attributed text: AttributedString) {
        var segments: [Segment] = []
        for run in text.runs {
            let piece = run[ReadingTranslationPieceAttribute.self]
            let part = String(text[run.range].characters)
            if let last = segments.last, last.piece == piece {
                segments[segments.count - 1] = Segment(piece: piece, text: last.text + part)
            } else {
                segments.append(Segment(piece: piece, text: part))
            }
        }
        self.init(segments: segments)
    }

    /// Reads an unformatted translation of `unit.plainText`.
    ///
    /// It returns `nil` unless the text of each fixed piece occurs in `text` as often as the unit has it.
    public init?(plain text: String, of unit: ReadingTranslationUnit) {
        var found: [(piece: Int, range: Range<String.Index>)] = []
        // Pieces with the same text, such as two references to one footnote, take its occurrences in order.
        let groups = Dictionary(grouping: unit.fixedPieces) { unit.pieces[$0].text }
        for (literal, pieces) in groups {
            guard !literal.isEmpty else { return nil }
            var ranges: [Range<String.Index>] = []
            var start = text.startIndex
            while let range = text.range(of: literal, options: .caseInsensitive, range: start..<text.endIndex) {
                ranges.append(range)
                start = range.upperBound
            }
            guard ranges.count == pieces.count else { return nil }
            found += zip(pieces, ranges).map { ($0, $1) }
        }
        found.sort { $0.range.lowerBound < $1.range.lowerBound }
        var segments: [Segment] = []
        var position = text.startIndex
        for item in found {
            guard item.range.lowerBound >= position else { return nil }
            if position < item.range.lowerBound {
                segments.append(Segment(piece: nil, text: String(text[position..<item.range.lowerBound])))
            }
            segments.append(Segment(piece: item.piece, text: unit.pieces[item.piece].text))
            position = item.range.upperBound
        }
        if position < text.endIndex { segments.append(Segment(piece: nil, text: String(text[position...]))) }
        self.init(segments: segments)
    }
}

/// A style or link around a piece, from the outermost to the innermost.
enum ReadingTranslationWrapper: Sendable, Equatable {
    case styled(ReadingInline.Style, Range<Int>)
    case link(URL?, Range<Int>)

    func wrap(_ inline: ReadingInline) -> ReadingInline {
        switch self {
        case let .styled(style, range): ReadingInline(kind: .styled(style, [inline]), range: range)
        case let .link(url, range): ReadingInline(kind: .link(url: url, [inline]), range: range)
        }
    }
}

extension ReadingTranslationUnit {
    /// Whether an inline ends a unit: an image or a hard line break at any depth.
    static func isSeparator(_ inline: ReadingInline) -> Bool {
        switch inline.kind {
        case .image, .lineBreak: true
        case let .styled(_, children), let .link(_, children): children.contains(where: isSeparator)
        case .text, .softBreak, .code, .math, .footnoteReference: false
        }
    }

    /// The pieces of a run of inlines without separators.
    static func pieces(of inlines: [ReadingInline], wrappers: [ReadingTranslationWrapper] = []) -> [Piece] {
        inlines.flatMap { inline -> [Piece] in
            switch inline.kind {
            case let .text(text):
                [Piece(text: text, isFixed: isAddress(text.trimmingCharacters(in: .whitespaces)), source: inline,
                       wrappers: wrappers)]
            case .softBreak:
                [Piece(text: " ", isFixed: false, source: inline, wrappers: wrappers)]
            case let .code(text), let .math(text):
                [Piece(text: text, isFixed: true, source: inline, wrappers: wrappers)]
            case let .footnoteReference(reference):
                // The translator copies the first character of "[1]" into the text before it. It keeps "⟦1⟧" whole.
                [Piece(text: "\u{27E6}\(reference.number)\u{27E7}", isFixed: true, source: inline,
                       wrappers: wrappers)]
            case let .styled(.code, children):
                [Piece(text: literal(children), isFixed: true, source: inline, wrappers: wrappers)]
            case let .styled(style, children):
                pieces(of: children, wrappers: wrappers + [.styled(style, inline.range)])
            case let .link(url, children):
                if isAddress(literal(children)) {
                    [Piece(text: literal(children), isFixed: true, source: inline, wrappers: wrappers)]
                } else {
                    pieces(of: children, wrappers: wrappers + [.link(url, inline.range)])
                }
            case .image, .lineBreak:
                []
            }
        }
    }

    /// Link text that is itself a web address or host name, such as `example.org/page`. A translator must not edit it.
    static func isAddress(_ text: String) -> Bool {
        text.wholeMatch(of: #/(?:[a-z][a-z0-9+.-]*:\/\/)?(?:[\w-]+\.)+[a-z]{2,}(?:[\/:?#]\S*)?/#.ignoresCase()) != nil
    }

    private static func literal(_ inlines: [ReadingInline]) -> String {
        pieces(of: inlines).map(\.text).joined()
    }

    /// A unit is worth translating when a piece that is not fixed has a letter.
    var hasText: Bool {
        pieces.contains { piece in
            !piece.isFixed && piece.text.unicodeScalars.contains(where: CharacterSet.letters.contains)
        }
    }

    /// The translated inlines, if they contain prose and keep each fixed piece unchanged and once.
    func inlines(for translation: ReadingTranslatedUnit) -> [ReadingInline]? {
        var seen: Set<Int> = []
        var result: [ReadingInline] = []
        var fallback = pieces.first?.source.range ?? 0..<0
        var hasProse = false
        for segment in translation.segments where !segment.text.isEmpty {
            guard let index = segment.piece, pieces.indices.contains(index) else {
                let range = fallback.upperBound..<fallback.upperBound
                result.append(ReadingInline(kind: .text(segment.text), range: range))
                hasProse = hasProse || segment.text.contains { !$0.isWhitespace }
                continue
            }
            let piece = pieces[index]
            fallback = piece.source.range
            var inline: ReadingInline
            if piece.isFixed {
                // A translator can attach neighbouring punctuation to a fixed run. Keep it as plain text.
                // The translator can capitalize a fixed run at the start of a sentence ("Https://…").
                // The reader shows the original run, so a difference in case is accepted.
                guard let literal = segment.text.range(of: piece.text, options: .caseInsensitive),
                      seen.insert(index).inserted else { return nil }
                let before = String(segment.text[..<literal.lowerBound])
                let after = String(segment.text[literal.upperBound...])
                guard before.range(of: piece.text, options: .caseInsensitive) == nil,
                      after.range(of: piece.text, options: .caseInsensitive) == nil else { return nil }
                hasProse = hasProse || before.contains { !$0.isWhitespace } || after.contains { !$0.isWhitespace }
                var fixed = piece.source
                for wrapper in piece.wrappers.reversed() { fixed = wrapper.wrap(fixed) }
                let edge = piece.source.range
                if !before.isEmpty {
                    result.append(ReadingInline(kind: .text(before), range: edge.lowerBound..<edge.lowerBound))
                }
                result.append(fixed)
                if !after.isEmpty {
                    result.append(ReadingInline(kind: .text(after), range: edge.upperBound..<edge.upperBound))
                }
                continue
            } else {
                inline = ReadingInline(kind: .text(segment.text), range: piece.source.range)
            }
            hasProse = hasProse || segment.text.contains { !$0.isWhitespace }
            for wrapper in piece.wrappers.reversed() { inline = wrapper.wrap(inline) }
            result.append(inline)
        }
        return seen.count == fixedPieces.count && hasProse ? result : nil
    }
}
