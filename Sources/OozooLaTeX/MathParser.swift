import Foundation

public enum MathParser {
    private static let maximumLength = 4_000

    /// Parses the source carried by a reading block or inline, excluding Markdown delimiters.
    /// The limits are 4,000 Unicode scalars and 40 nested groups or arguments.
    public static func parse(_ source: String) -> MathParseResult {
        let scalars = source.unicodeScalars.prefix(maximumLength + 1)
        guard scalars.count <= maximumLength else { return .fallback(source: source, reason: .tooLong) }

        do {
            var parser = TeXParser(tokens: try TeXToken.lex(scalars)[...])
            let tree = MathNode.row(try parser.sequence(until: [], depth: 0))
            guard tree.hasContent else { return .fallback(source: source, reason: .empty) }
            return .parsed(tree)
        } catch {
            return .fallback(source: source, reason: error)
        }
    }
}

private enum TeXToken: Equatable {
    case character(Unicode.Scalar)
    case command(String)

    var digit: Unicode.Scalar? {
        guard case let .character(scalar) = self, ("0"..."9").contains(scalar) else { return nil }
        return scalar
    }

    var isWhitespace: Bool {
        guard case let .character(scalar) = self else { return false }
        return scalar.properties.isWhitespace
    }

    static func lex(_ source: String.UnicodeScalarView.SubSequence) throws(MathParseFailure) -> [Self] {
        var scalars = source
        var tokens: [Self] = []
        while let scalar = scalars.popFirst() {
            if scalar == "\\" {
                tokens.append(.command(try readCommand(from: &scalars)))
            } else {
                tokens.append(.character(scalar))
            }
        }
        return tokens
    }

    private static func readCommand(
        from scalars: inout String.UnicodeScalarView.SubSequence
    ) throws(MathParseFailure) -> String {
        guard let first = scalars.popFirst() else { throw .malformed }
        guard isCommandLetter(first) else {
            return first.properties.isWhitespace ? " " : String(first)
        }
        var command = String(first)
        while let next = scalars.first, isCommandLetter(next) {
            command.unicodeScalars.append(next)
            scalars.removeFirst()
        }
        return command
    }

    private static func isCommandLetter(_ scalar: Unicode.Scalar) -> Bool {
        ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar)
    }
}

private struct TeXParser {
    private static let maximumDepth = 40

    var tokens: ArraySlice<TeXToken>

    mutating func sequence(until stops: [TeXToken], depth: Int) throws(MathParseFailure) -> [MathNode] {
        guard depth <= Self.maximumDepth else { throw .tooDeep }
        var nodes: [MathNode] = []
        while let token = nextInMath(), !stops.contains(token) {
            let base = try atom(depth: depth, combineDigits: true)
            nodes.append(try postfix(to: base, depth: depth))
        }
        return nodes
    }

    mutating func nextInMath() -> TeXToken? {
        while tokens.first?.isWhitespace == true { tokens.removeFirst() }
        return tokens.first
    }

    mutating func take(_ token: TeXToken) -> Bool {
        guard tokens.first == token else { return false }
        tokens.removeFirst()
        return true
    }

    mutating func require(_ token: TeXToken) throws(MathParseFailure) {
        guard take(token) else { throw .malformed }
    }

    mutating func argument(depth: Int) throws(MathParseFailure) -> MathNode {
        _ = nextInMath()
        if take(.character("{")) {
            return try group(ending: .character("}"), depth: depth)
        }
        return try atom(depth: depth, combineDigits: false)
    }

    mutating func group(ending: TeXToken, depth: Int) throws(MathParseFailure) -> MathNode {
        let nodes = try sequence(until: [ending], depth: depth)
        try require(ending)
        return .row(nodes)
    }

    mutating func atom(depth: Int, combineDigits: Bool) throws(MathParseFailure) -> MathNode {
        guard depth <= Self.maximumDepth else { throw .tooDeep }
        guard let token = tokens.popFirst() else { throw .malformed }
        switch token {
        case .character("{"):
            return try group(ending: .character("}"), depth: depth + 1)
        case .character("}"), .character("&"), .character("^"), .character("_"), .character("'"),
             .command("right"), .command("end"), .command("\\"), .command("limits"), .command("nolimits"):
            throw .malformed
        case let .command(name):
            return try command(name, depth: depth + 1)
        case let .character(scalar):
            if combineDigits, token.digit != nil || (scalar == "." && tokens.first?.digit != nil) {
                return number(startingWith: scalar)
            }
            return MathSymbols.literal(scalar)
        }
    }

    mutating func number(startingWith first: Unicode.Scalar) -> MathNode {
        var value = String(first)
        var hasDecimalPoint = first == "."
        while let token = tokens.first {
            if let digit = token.digit {
                value.unicodeScalars.append(digit)
            } else if !hasDecimalPoint, token == .character("."), tokens.dropFirst().first?.digit != nil {
                value.append(".")
                hasDecimalPoint = true
            } else {
                break
            }
            tokens.removeFirst()
        }
        return .symbol(value, kind: .number)
    }

    mutating func postfix(to atom: MathNode, depth: Int) throws(MathParseFailure) -> MathNode {
        let base = operatorWithLimits(atom)
        var superscript: MathNode?
        var subscriptNode: MathNode?
        while let token = nextInMath() {
            switch token {
            case .character("^"):
                guard superscript == nil else { throw .malformed }
                tokens.removeFirst()
                superscript = try argument(depth: depth + 1)
            case .character("_"):
                guard subscriptNode == nil else { throw .malformed }
                tokens.removeFirst()
                subscriptNode = try argument(depth: depth + 1)
            case .character("'"):
                guard superscript == nil else { throw .malformed }
                guard depth < Self.maximumDepth else { throw .tooDeep }
                var primes = ""
                while take(.character("'")) { primes.append("′") }
                superscript = .symbol(primes, kind: .ordinary)
            default:
                return scripted(base, superscript: superscript, subscriptNode: subscriptNode)
            }
        }
        return scripted(base, superscript: superscript, subscriptNode: subscriptNode)
    }

    private mutating func operatorWithLimits(_ atom: MathNode) -> MathNode {
        guard case let .mathOperator(glyph, large, _) = atom else { return atom }
        switch nextInMath() {
        case .command("limits"):
            tokens.removeFirst()
            return .mathOperator(glyph, large: large, limits: .aboveAndBelow)
        case .command("nolimits"):
            tokens.removeFirst()
            return .mathOperator(glyph, large: large, limits: .side)
        default:
            return atom
        }
    }

    private func scripted(_ base: MathNode, superscript: MathNode?, subscriptNode: MathNode?) -> MathNode {
        guard superscript != nil || subscriptNode != nil else { return base }
        return .scripts(base: base, superscript: superscript, subscript: subscriptNode)
    }
}

private extension TeXParser {
    mutating func command(_ name: String, depth: Int) throws(MathParseFailure) -> MathNode {
        if let node = MathSymbols.commands[name] { return node }
        if let font = MathSymbols.fonts[name] {
            return .font(font, body: try argument(depth: depth))
        }
        if let (mark, stretchy) = MathSymbols.accents[name] {
            return .accent(mark, stretchy: stretchy, body: try argument(depth: depth))
        }

        switch name {
        case "frac", "binom":
            let numerator = try argument(depth: depth)
            let denominator = try argument(depth: depth)
            let fraction = MathNode.fraction(numerator: numerator, denominator: denominator, hasRule: name == "frac")
            return name == "frac" ? fraction : .delimited(left: "(", body: fraction, right: ")")
        case "sqrt":
            _ = nextInMath()
            let index = take(.character("[")) ? try group(ending: .character("]"), depth: depth) : nil
            return .radical(index: index, radicand: try argument(depth: depth))
        case "left":
            let left = try delimiter()
            let body = try group(ending: .command("right"), depth: depth)
            return .delimited(left: left, body: body, right: try delimiter())
        case "text":
            return .text(try textGroup(depth: depth))
        case "operatorname":
            return .mathOperator(try textGroup(depth: depth), large: false, limits: .side)
        case "begin":
            return try grid(depth: depth)
        default:
            throw .unsupportedCommand(name)
        }
    }

    mutating func delimiter() throws(MathParseFailure) -> String? {
        switch nextInMath() {
        case .character("."):
            tokens.removeFirst()
            return nil
        case let .character(scalar) where "()[]|/⟨⟩".unicodeScalars.contains(scalar):
            tokens.removeFirst()
            return String(scalar)
        case let .command(name):
            guard let (glyph, _) = MathSymbols.delimiters[name] else { throw .unsupportedCommand(name) }
            tokens.removeFirst()
            return glyph
        default:
            throw .malformed
        }
    }

    mutating func textGroup(depth: Int) throws(MathParseFailure) -> String {
        guard depth <= Self.maximumDepth else { throw .tooDeep }
        _ = nextInMath()
        try require(.character("{"))
        var level = depth
        var text = ""
        while let token = tokens.popFirst() {
            switch token {
            case .character("{"):
                level += 1
                guard level <= Self.maximumDepth else { throw .tooDeep }
            case .character("}"):
                if level == depth { return text }
                level -= 1
            case let .character(scalar):
                text.unicodeScalars.append(scalar)
            case let .command(name):
                guard let literal = MathSymbols.textEscapes[name] else { throw .unsupportedCommand(name) }
                text.append(literal)
            }
        }
        throw .malformed
    }

    mutating func grid(depth: Int) throws(MathParseFailure) -> MathNode {
        let name = try textGroup(depth: depth)
        guard let environment = MathSymbols.environments[name] else { throw .unsupportedCommand("begin{\(name)}") }
        let rowBreak = TeXToken.command("\\")
        let end = TeXToken.command("end")
        var rows: [[MathNode]] = []
        var row: [MathNode] = []
        while true {
            let cell = try sequence(until: [.character("&"), rowBreak, end], depth: depth)
            row.append(.row(cell))
            if take(.character("&")) { continue }
            rows.append(row)
            if !take(rowBreak) { break }
            _ = nextInMath()
            if tokens.first == end { break }
            row = []
        }
        try require(end)
        guard try textGroup(depth: depth) == name else { throw .malformed }
        let body = MathNode.grid(rows: rows, alignment: environment.alignment)
        guard let fence = environment.fence else { return body }
        return .delimited(left: fence.left, body: body, right: fence.right)
    }
}
