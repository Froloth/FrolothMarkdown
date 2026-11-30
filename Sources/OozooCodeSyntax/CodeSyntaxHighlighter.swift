import Foundation

public enum CodeSyntaxHighlighter {
    public enum Kind: Equatable, Sendable {
        case keyword, string, comment, number
    }

    public struct Token: Equatable, Sendable {
        public let kind: Kind
        /// The zero-based UTF-16 range in the exact input string, suitable for `NSAttributedString`.
        public let range: NSRange
    }

    private static let grammarsByMarker = Dictionary(uniqueKeysWithValues: [
        CodeSyntaxGrammar.python,
        .bash,
        .sql,
        .json
    ].flatMap { grammar in
        grammar.markers.map { ($0.lowercased(), grammar) }
    })

    /// Returns non-overlapping tokens in source order. Pass the code block's language marker.
    /// Missing and unsupported markers return no tokens.
    public static func tokens(in code: String, language marker: String?) -> [Token] {
        guard let marker, let grammar = grammarsByMarker[marker.lowercased()] else { return [] }
        return tokens(in: code, grammar: grammar)
    }

    public static func tokens(in code: String, grammar: CodeSyntaxGrammar) -> [Token] {
        var scanner = Scanner(code, grammar: grammar)
        var tokens: [Token] = []
        while let scalar = scanner.peek() {
            let start = scanner.utf16Offset
            guard let kind = scanner.scanToken(startingWith: scalar) else { continue }
            tokens.append(Token(kind: kind, range: NSRange(location: start, length: scanner.utf16Offset - start)))
        }
        return tokens
    }
}

private struct Scanner {
    private let source: String.UnicodeScalarView
    private let grammar: CodeSyntaxGrammar
    private var index: String.Index
    private var wordStart = true
    private(set) var utf16Offset = 0

    init(_ code: String, grammar: CodeSyntaxGrammar) {
        source = code.unicodeScalars
        index = source.startIndex
        self.grammar = grammar
    }

    func peek(_ distance: Int = 0) -> Unicode.Scalar? {
        guard let lookahead = source.index(index, offsetBy: distance, limitedBy: source.endIndex),
              lookahead != source.endIndex else { return nil }
        return source[lookahead]
    }

    private mutating func advance(_ count: Int = 1) {
        for _ in 0..<count {
            utf16Offset += source[index].value > 0xFFFF ? 2 : 1
            source.formIndex(after: &index)
        }
    }

    private func matches(_ delimiter: CodeSyntaxGrammar.Delimiter) -> Bool {
        peek() == delimiter.first && source[index...].starts(with: delimiter.scalars)
    }

    mutating func scanToken(startingWith scalar: Unicode.Scalar) -> CodeSyntaxHighlighter.Kind? {
        let startsWord = wordStart
        wordStart = grammar.words.isBoundary(scalar)

        if consumeComment(startsWord: startsWord) { return .comment }
        if let rule = grammar.strings[scalar]?.first(where: { matches($0.opening) }) {
            consumeQuoted(rule)
            return rule.kind
        }
        if consumePlainSyntax(startingWith: scalar, startsWord: startsWord) { return nil }
        if let rule = grammar.numbers, consumeNumber(startingWith: scalar, rule: rule) {
            if rule.rejectsWordSuffix, isWord(peek()) {
                while isWord(peek()) { advance() }
                return nil
            }
            return .number
        }
        if isWord(scalar) { return consumeWord(startsWord: startsWord) }
        advance()
        return nil
    }

    private mutating func consumeComment(startsWord: Bool) -> Bool {
        if let rule = grammar.blockComments.first(where: { matches($0.opening) }) {
            consumeBlockComment(rule)
            return true
        }
        for rule in grammar.lineComments where !rule.requiresWordStart || startsWord {
            guard matches(rule.opening) else { continue }
            advance(rule.opening.count)
            while let next = peek(), !isNewline(next) { advance() }
            return true
        }
        return false
    }

    private mutating func consumeBlockComment(_ rule: CodeSyntaxGrammar.BlockComment) {
        advance(rule.opening.count)
        var depth = 1
        while depth > 0, peek() != nil {
            if matches(rule.closing) {
                depth -= 1
                advance(rule.closing.count)
            } else if rule.nested, matches(rule.opening) {
                depth += 1
                advance(rule.opening.count)
            } else {
                advance()
            }
        }
    }

    private mutating func consumeQuoted(_ rule: CodeSyntaxGrammar.StringRule) {
        advance(rule.opening.count)
        while let scalar = peek(), !rule.singleLine || !isNewline(scalar) {
            if matches(rule.closing) {
                advance(rule.closing.count)
                guard case .doubled = rule.escape, matches(rule.closing) else { return }
                advance(rule.closing.count)
            } else if scalar == "\\", case .backslash(let allowNewline) = rule.escape {
                consumeEscape(allowNewline: allowNewline)
            } else {
                advance()
            }
        }
    }

    private mutating func consumeEscape(allowNewline: Bool = true) {
        advance()
        guard let escaped = peek(), allowNewline || !isNewline(escaped) else { return }
        advance()
        if escaped == "\r", peek() == "\n" { advance() }
    }

    private mutating func consumePlainSyntax(startingWith scalar: Unicode.Scalar, startsWord: Bool) -> Bool {
        if scalar == grammar.words.bareEscape {
            if isNewline(peek(1)) { wordStart = startsWord }
            consumeEscape()
            return true
        }
        if scalar == grammar.words.expansionPrefix, isWord(peek(1)) {
            advance()
            while isWord(peek()) { advance() }
            return true
        }
        return false
    }

    private mutating func consumeNumber(
        startingWith scalar: Unicode.Scalar, rule: CodeSyntaxGrammar.NumberRule
    ) -> Bool {
        let negative = scalar == "-" && rule.leadingMinus && isDigit(peek(1))
        let leadingPoint = scalar == "." && rule.leadingPoint && isDigit(peek(1))
        guard isDigit(scalar) || negative || leadingPoint else { return false }
        if negative { advance() }

        if consumeBasedInteger(rule) { return true }
        consumeDigits(separators: rule.digitSeparators)
        if peek() == ".", rule.trailingPoint || isDigit(peek(1)) {
            advance()
            consumeDigits(separators: rule.digitSeparators)
        }
        if let next = peek(), rule.exponentMarkers.contains(next) {
            let signed = peek(1) == "+" || peek(1) == "-"
            if isDigit(peek(signed ? 2 : 1)) {
                advance(signed ? 2 : 1)
                consumeDigits(separators: rule.digitSeparators)
            }
        }
        if let next = peek(), rule.suffixes.contains(next) { advance() }
        return true
    }

    private mutating func consumeBasedInteger(_ rule: CodeSyntaxGrammar.NumberRule) -> Bool {
        guard peek() == "0", let marker = peek(1), let radix = rule.integerRadices[marker] else { return false }
        let prefix = rule.digitSeparators && peek(2) == "_" ? 3 : 2
        guard isDigit(peek(prefix), radix: radix) else { return false }
        advance(prefix)
        consumeDigits(radix: radix, separators: rule.digitSeparators)
        return true
    }

    private mutating func consumeDigits(radix: UInt32 = 10, separators: Bool) {
        while isDigit(peek(), radix: radix) {
            advance()
            if separators, peek() == "_", isDigit(peek(1), radix: radix) { advance() }
        }
    }

    private mutating func consumeWord(startsWord: Bool) -> CodeSyntaxHighlighter.Kind? {
        let start = index
        var isASCII = true
        while let scalar = peek(), isWord(scalar) {
            isASCII = isASCII && scalar.value < 128
            advance()
        }
        guard isASCII, startsWord, grammar.words.isBoundary(peek()) else { return nil }
        let word = String(source[start..<index])
        let keyword = grammar.keywordCase == .insensitive ? word.lowercased() : word
        return grammar.keywords.contains(keyword) ? .keyword : nil
    }

    private func isDigit(_ scalar: Unicode.Scalar?, radix: UInt32 = 10) -> Bool {
        guard let scalar else { return false }
        switch scalar {
        case "0"..."9": return scalar.value - 48 < radix
        case "a"..."f", "A"..."F": return radix == 16
        default: return false
        }
    }

    private func isWord(_ scalar: Unicode.Scalar?) -> Bool {
        guard let scalar else { return false }
        switch scalar {
        case "a"..."z", "A"..."Z", "0"..."9", "_": return true
        default: return scalar.value >= 128
        }
    }

    private func isNewline(_ scalar: Unicode.Scalar?) -> Bool { scalar == "\n" || scalar == "\r" }
}
