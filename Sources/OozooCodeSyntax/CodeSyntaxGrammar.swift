public struct CodeSyntaxGrammar: Sendable {
    public enum KeywordCase: Sendable {
        case sensitive, insensitive
    }

    public enum Escape: Sendable {
        case none, doubled, backslash(allowNewline: Bool = true)
    }

    public struct StringRule: Sendable {
        let opening: Delimiter
        let closing: Delimiter
        let escape: Escape
        let singleLine: Bool
        let kind: CodeSyntaxHighlighter.Kind?

        /// Delimiters must be nonempty. Forms with a longer opening must precede any form that matches its prefix.
        public static func quoted(
            _ delimiters: [String], prefixes: [String] = [""], escape: Escape = .none,
            singleLine: Bool = false, kind: CodeSyntaxHighlighter.Kind? = .string
        ) -> [Self] {
            delimiters.flatMap { delimiter in
                let closing = Delimiter(delimiter)
                return prefixes.map { prefix in
                    Self(opening: Delimiter(prefix + delimiter), closing: closing, escape: escape,
                         singleLine: singleLine, kind: kind)
                }
            }
        }
    }

    public struct LineComment: Sendable {
        let opening: Delimiter
        let requiresWordStart: Bool

        /// The opening delimiter must be nonempty.
        public init(_ opening: String, requiresWordStart: Bool = false) {
            self.opening = Delimiter(opening)
            self.requiresWordStart = requiresWordStart
        }
    }

    public struct BlockComment: Sendable {
        let opening: Delimiter
        let closing: Delimiter
        let nested: Bool

        /// Both delimiters must be nonempty.
        public init(_ opening: String, _ closing: String, nested: Bool = false) {
            self.opening = Delimiter(opening)
            self.closing = Delimiter(closing)
            self.nested = nested
        }
    }

    public struct NumberRule: Sendable {
        let leadingMinus: Bool
        let leadingPoint: Bool
        let trailingPoint: Bool
        let exponentMarkers: Set<Unicode.Scalar>
        /// Radix markers that can follow a leading zero.
        let integerRadices: [Unicode.Scalar: UInt32]
        let digitSeparators: Bool
        let suffixes: Set<Unicode.Scalar>
        let rejectsWordSuffix: Bool

        public init(
            leadingMinus: Bool = false, leadingPoint: Bool = false, trailingPoint: Bool = false,
            exponentMarkers: Set<Unicode.Scalar> = ["e", "E"], integerRadices: [Unicode.Scalar: UInt32] = [:],
            digitSeparators: Bool = false, suffixes: Set<Unicode.Scalar> = [], rejectsWordSuffix: Bool = false
        ) {
            self.leadingMinus = leadingMinus
            self.leadingPoint = leadingPoint
            self.trailingPoint = trailingPoint
            self.exponentMarkers = exponentMarkers
            self.integerRadices = integerRadices
            self.digitSeparators = digitSeparators
            self.suffixes = suffixes
            self.rejectsWordSuffix = rejectsWordSuffix
        }
    }

    public struct WordRules: Sendable {
        /// When set, keywords must form an entire word bounded by these separators or the input edges.
        let separators: Set<Unicode.Scalar>?
        /// Skips the next scalar and carries the current word across a line break.
        let bareEscape: Unicode.Scalar?
        /// Skips the prefix and the following identifier.
        let expansionPrefix: Unicode.Scalar?

        public init(
            separators: Set<Unicode.Scalar>? = nil, bareEscape: Unicode.Scalar? = nil,
            expansionPrefix: Unicode.Scalar? = nil
        ) {
            self.separators = separators
            self.bareEscape = bareEscape
            self.expansionPrefix = expansionPrefix
        }

        func isBoundary(_ scalar: Unicode.Scalar?) -> Bool {
            guard let scalar, let separators else { return true }
            return separators.contains(scalar)
        }
    }

    struct Delimiter: Sendable {
        let scalars: [Unicode.Scalar]

        init(_ text: String) {
            precondition(!text.isEmpty)
            scalars = Array(text.unicodeScalars)
        }

        var first: Unicode.Scalar { scalars[0] }
        var count: Int { scalars.count }
    }

    let markers: [String]
    let keywords: Set<String>
    let keywordCase: KeywordCase
    let strings: [Unicode.Scalar: [StringRule]]
    let lineComments: [LineComment]
    let blockComments: [BlockComment]
    let numbers: NumberRule?
    let words: WordRules

    public init(
        markers: [String], keywords: String, keywordCase: KeywordCase = .sensitive,
        strings: [StringRule] = [], lineComments: [LineComment] = [], blockComments: [BlockComment] = [],
        numbers: NumberRule? = nil, words: WordRules? = nil
    ) {
        self.markers = markers
        self.keywords = Set(keywords.split(whereSeparator: \.isWhitespace).map { word in
            keywordCase == .insensitive ? word.lowercased() : String(word)
        })
        self.keywordCase = keywordCase
        self.strings = Dictionary(grouping: strings, by: \.opening.first)
        self.lineComments = lineComments
        self.blockComments = blockComments
        self.numbers = numbers
        self.words = words ?? WordRules()
    }
}
