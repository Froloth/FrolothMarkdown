struct MermaidCursor {
    var rest: Substring

    init(_ rest: Substring) {
        self.rest = rest
    }

    var isEmpty: Bool { rest.isEmpty }

    mutating func take(_ token: String) -> Bool {
        guard rest.hasPrefix(token) else { return false }
        rest.removeFirst(token.count)
        return true
    }

    mutating func require(_ token: String) throws(MermaidParseFailure) {
        guard take(token) else { throw .malformed }
    }

    mutating func read(while predicate: (Character) -> Bool) -> Substring {
        let value = rest.prefix(while: predicate)
        rest = rest[value.endIndex...]
        return value
    }

    mutating func spaces() {
        _ = read { $0.isWhitespace && !$0.isNewline }
    }

    mutating func word() -> Substring {
        spaces()
        return read { !$0.isWhitespace && $0 != ";" }
    }

    mutating func identifier(stoppingAtCross: Bool = false) throws(MermaidParseFailure) -> String {
        spaces()
        let start = rest
        guard !read(while: Self.isIdentifierCharacter).isEmpty else { throw .malformed }
        while rest.first == "-" || rest.first == "." {
            if stoppingAtCross, rest.hasPrefix("-x") { break }
            guard let next = rest.dropFirst().first, Self.isIdentifierCharacter(next) else { break }
            rest.removeFirst()
            _ = read(while: Self.isIdentifierCharacter)
        }
        return String(start[..<rest.startIndex])
    }

    private static func isIdentifierCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }

    mutating func quote(_ marker: String = "\"", markdown: Bool = true) throws(MermaidParseFailure) -> Substring {
        try require(marker)
        let closing = markdown && take("`") ? "`" + marker : marker
        let start = rest
        while !rest.isEmpty {
            let end = rest.startIndex
            if take(closing) { return start[..<end] }
            if take("\\") {
                if take(marker) || take("\\") { continue }
            } else {
                rest.removeFirst()
            }
        }
        throw .malformed
    }

    mutating func label(until stop: (Substring) -> Bool) throws(MermaidParseFailure) -> String {
        spaces()
        if rest.first == "\"" {
            return try quote().mermaidText
        }
        let start = rest
        while let first = rest.first, !stop(rest) {
            guard first != "\"", !first.isNewline else { throw .malformed }
            rest.removeFirst()
        }
        return start[..<rest.startIndex].mermaidText
    }

    mutating func fields() throws(MermaidParseFailure) -> [String: String] {
        try require("@{")
        var values: [String: String] = [:]
        repeat {
            spaces()
            let key = try rest.first == "\"" ? String(quote()) : identifier()
            spaces()
            try require(":")
            spaces()
            let quoted = rest.first == "\""
            let value = try label { $0.first == "," || $0.first == "}" }
            guard quoted || !value.isEmpty, values.updateValue(value, forKey: key) == nil else {
                throw .malformed
            }
            spaces()
        } while take(",")
        try require("}")
        return values
    }

    mutating func entity() -> Unicode.Scalar? {
        var probe = self
        guard probe.take("#") else { return nil }
        let code = probe.rest.prefix(8).prefix { $0.isASCII && ($0.isLetter || $0.isNumber) }
        probe.rest = probe.rest[code.endIndex...]
        guard probe.take(";") else { return nil }
        let scalar = UInt32(code).flatMap(Unicode.Scalar.init) ?? Self.namedEntities[code]
        guard let scalar else { return nil }
        self = probe
        return scalar
    }

    private static let namedEntities: [Substring: Unicode.Scalar] = [
        "quot": "\"", "apos": "'", "lt": "<", "gt": ">", "amp": "&", "nbsp": "\u{A0}",
        "infin": "∞", "hearts": "♥", "copy": "©", "reg": "®", "trade": "™"
    ]

    mutating func lineBreak() -> Bool {
        var probe = self
        guard probe.take("<br") || probe.take("<BR") || probe.take("<Br") || probe.take("<bR") else { return false }
        probe.spaces()
        if probe.take("/") { probe.spaces() }
        guard probe.take(">") else { return false }
        self = probe
        return true
    }
}

extension Substring {
    var mermaidTrimmed: Substring {
        var value = drop(while: \.isWhitespace)
        while value.last?.isWhitespace == true { value.removeLast() }
        return value
    }

    var mermaidText: String {
        let lines = split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        return lines.map { $0.mermaidTrimmed.decodedMermaidText }.joined(separator: "\n")
    }

    private var decodedMermaidText: String {
        var cursor = MermaidCursor(self)
        var output = ""
        while let character = cursor.rest.first {
            if character == "#", let scalar = cursor.entity() {
                output.unicodeScalars.append(scalar)
            } else if character == "<", cursor.lineBreak() {
                output.append("\n")
            } else if cursor.take("\\\"") {
                output.append("\"")
            } else if cursor.take("\\\\") {
                output.append("\\")
            } else {
                output.append(character)
                cursor.rest.removeFirst()
            }
        }
        return output
    }
}
