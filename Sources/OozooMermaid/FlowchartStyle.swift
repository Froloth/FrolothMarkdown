extension MermaidCursor {
    mutating func discardStyle(_ keyword: Substring) throws(MermaidParseFailure) {
        if keyword == "linkStyle" {
            try discardLinkStyle()
        } else if keyword == "click" {
            try discardClick()
        } else {
            _ = try identifier()
            while take(",") { _ = try identifier() }
            let separated = rest.first?.isWhitespace == true
            spaces()
            guard separated else { throw .malformed }
            if keyword == "class" {
                _ = try identifier()
                guard isEmpty else { throw .malformed }
            } else {
                try discardProperties()
            }
        }
    }

    private mutating func discardLinkStyle() throws(MermaidParseFailure) {
        if !take("default") {
            repeat {
                spaces()
                guard !read(while: { $0.isASCII && $0.isNumber }).isEmpty else { throw .malformed }
            } while take(",")
        }
        guard rest.first?.isWhitespace == true else { throw .malformed }
        spaces()
        try discardProperties()
    }

    private mutating func discardProperties() throws(MermaidParseFailure) {
        repeat {
            _ = try identifier()
            spaces()
            try require(":")
            let value = rest
            var parentheses = 0
            while let first = rest.first, first != "," || parentheses > 0 {
                if first == "\"" {
                    _ = try quote()
                    continue
                }
                rest.removeFirst()
                switch first {
                case "(": parentheses += 1
                case ")": parentheses -= 1
                case "\\": if !isEmpty { rest.removeFirst() }
                default: break
                }
                guard parentheses >= 0 else { throw .malformed }
            }
            guard parentheses == 0, !value[..<rest.startIndex].mermaidTrimmed.isEmpty else { throw .malformed }
        } while take(",")
    }

    private mutating func discardClick() throws(MermaidParseFailure) {
        _ = try identifier()
        spaces()
        let actionStart = self
        let action = word()
        if action == "href" {
            spaces()
            _ = try quote()
        } else if action == "call" {
            try discardCallback()
        } else {
            self = actionStart
            if rest.first == "\"" {
                _ = try quote()
            } else {
                _ = try identifier()
            }
        }
        spaces()
        if rest.first == "\"" {
            _ = try quote()
        }
        let target = word()
        guard isEmpty, ["", "_self", "_blank", "_parent", "_top"].contains(target) else { throw .malformed }
    }

    private mutating func discardCallback() throws(MermaidParseFailure) {
        _ = try identifier()
        spaces()
        try require("(")
        while let first = rest.first, first != ")" {
            if first == "\"" {
                _ = try quote()
            } else {
                rest.removeFirst()
            }
        }
        try require(")")
    }
}
