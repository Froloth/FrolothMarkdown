import Foundation

enum GFMScanners {
    struct ListMarker: Sendable, Equatable {
        let isOrdered: Bool
        let start: Int
        let delimiter: UInt8
        let markerLength: Int
        let spacesAfterMarker: Int
        let padding: Int
        let isBlankAfterMarker: Bool
    }

    struct FenceOpen: Sendable, Equatable {
        let character: UInt8
        let length: Int
        let info: String?
    }

    static let blockHTMLTags: Set<String> = [
        "address", "article", "aside", "base", "basefont", "blockquote", "body",
        "caption", "center", "col", "colgroup", "dd", "details", "dialog", "dir",
        "div", "dl", "dt", "fieldset", "figcaption", "figure", "footer", "form",
        "frame", "frameset", "h1", "h2", "h3", "h4", "h5", "h6", "head",
        "header", "hr", "html", "iframe", "legend", "li", "link", "main", "menu",
        "menuitem", "nav", "noframes", "ol", "optgroup", "option", "p", "param",
        "section", "source", "summary", "table", "tbody", "td", "tfoot", "th",
        "thead", "title", "tr", "track", "ul"
    ]

    static let type1HTMLTags: Set<String> = ["script", "pre", "textarea", "style"]

    // MARK: - Block-level Scanners

    /// Scans an ATX heading at `start` (already stripped of <= 3 leading spaces).
    static func scanATXHeading(in bytes: [UInt8], from start: Int, end: Int) -> (level: Int, contentRange: Range<Int>)? {
        var cursor = start
        var level = 0
        while cursor < end && bytes[cursor] == UInt8(ascii: "#") && level < 7 {
            level += 1
            cursor += 1
        }
        guard level >= 1, level <= 6 else { return nil }
        if cursor < end && !GFMUnicode.isSpaceOrTab(bytes[cursor]) {
            return nil
        }
        while cursor < end && GFMUnicode.isSpaceOrTab(bytes[cursor]) {
            cursor += 1
        }
        var contentEnd = end
        while contentEnd > cursor && GFMUnicode.isSpaceOrTab(bytes[contentEnd - 1]) {
            contentEnd -= 1
        }
        var hashTail = contentEnd
        while hashTail > cursor && bytes[hashTail - 1] == UInt8(ascii: "#") {
            hashTail -= 1
        }
        if hashTail < contentEnd {
            if hashTail == cursor {
                contentEnd = cursor
            } else if GFMUnicode.isSpaceOrTab(bytes[hashTail - 1]) {
                contentEnd = hashTail
                while contentEnd > cursor && GFMUnicode.isSpaceOrTab(bytes[contentEnd - 1]) {
                    contentEnd -= 1
                }
            }
        }
        return (level, cursor..<contentEnd)
    }

    /// Scans a setext heading underline (`===` -> 1, `---` -> 2) at `start`.
    static func scanSetextHeadingUnderline(in bytes: [UInt8], from start: Int, end: Int) -> Int? {
        guard start < end else { return nil }
        let marker = bytes[start]
        guard marker == UInt8(ascii: "=") || marker == UInt8(ascii: "-") else { return nil }
        var cursor = start
        while cursor < end && bytes[cursor] == marker {
            cursor += 1
        }
        while cursor < end && GFMUnicode.isSpaceOrTab(bytes[cursor]) {
            cursor += 1
        }
        guard cursor == end else { return nil }
        return marker == UInt8(ascii: "=") ? 1 : 2
    }

    /// Scans a thematic break (`***`, `---`, `___` with optional spaces/tabs) at `start`.
    static func scanThematicBreak(in bytes: [UInt8], from start: Int, end: Int) -> Bool {
        guard start < end else { return false }
        let marker = bytes[start]
        guard marker == UInt8(ascii: "*") || marker == UInt8(ascii: "-") || marker == UInt8(ascii: "_") else {
            return false
        }
        var count = 0
        var cursor = start
        while cursor < end {
            let b = bytes[cursor]
            if b == marker {
                count += 1
            } else if !GFMUnicode.isSpaceOrTab(b) {
                return false
            }
            cursor += 1
        }
        return count >= 3
    }

    /// Scans a fenced code opening line (` ```info ` or `~~~info`) at `start`.
    static func scanCodeFenceOpen(in bytes: [UInt8], from start: Int, end: Int) -> FenceOpen? {
        guard start < end else { return nil }
        let marker = bytes[start]
        guard marker == UInt8(ascii: "`") || marker == UInt8(ascii: "~") else { return nil }
        var cursor = start
        while cursor < end && bytes[cursor] == marker {
            cursor += 1
        }
        let length = cursor - start
        guard length >= 3 else { return nil }
        if marker == UInt8(ascii: "`") {
            var scan = cursor
            while scan < end {
                if bytes[scan] == UInt8(ascii: "`") { return nil }
                scan += 1
            }
        }
        var infoStart = cursor
        var infoEnd = end
        while infoStart < infoEnd && GFMUnicode.isSpaceOrTab(bytes[infoStart]) {
            infoStart += 1
        }
        while infoEnd > infoStart && GFMUnicode.isSpaceOrTab(bytes[infoEnd - 1]) {
            infoEnd -= 1
        }
        let info: String?
        if infoStart < infoEnd {
            let raw = GFMUnicode.decodeTextReplacingNUL(bytes[infoStart..<infoEnd])
            info = GFMEntities.unescapeBackslashesAndEntities(raw)
        } else {
            info = nil
        }
        return FenceOpen(character: marker, length: length, info: info)
    }

    /// Returns `true` if `start..<end` is a valid closing code fence for `character` with at least `minLength`.
    static func scanCodeFenceClose(
        in bytes: [UInt8], from start: Int, end: Int, character: UInt8, minLength: Int
    ) -> Bool {
        var cursor = start
        while cursor < end && bytes[cursor] == character {
            cursor += 1
        }
        guard cursor - start >= minLength else { return false }
        while cursor < end && GFMUnicode.isSpaceOrTab(bytes[cursor]) {
            cursor += 1
        }
        return cursor == end
    }

    /// Scans a list marker starting at `start` (after indentation check).
    static func scanListMarker(
        in bytes: [UInt8], from start: Int, end: Int, startColumn: Int, interruptsParagraph: Bool
    ) -> ListMarker? {
        guard start < end else { return nil }
        let first = bytes[start]
        let isOrdered: Bool
        let startNumber: Int
        let delimiter: UInt8
        var cursor = start

        if first == UInt8(ascii: "-") || first == UInt8(ascii: "+") || first == UInt8(ascii: "*") {
            isOrdered = false
            startNumber = 1
            delimiter = first
            cursor += 1
        } else if GFMUnicode.isASCIIDigit(first) {
            isOrdered = true
            var num = 0
            var digits = 0
            while cursor < end && GFMUnicode.isASCIIDigit(bytes[cursor]) {
                digits += 1
                if digits > 9 { return nil }
                num = num * 10 + Int(bytes[cursor] - UInt8(ascii: "0"))
                cursor += 1
            }
            guard cursor < end else { return nil }
            let delim = bytes[cursor]
            guard delim == UInt8(ascii: ".") || delim == UInt8(ascii: ")") else { return nil }
            if interruptsParagraph && num != 1 { return nil }
            startNumber = num
            delimiter = delim
            cursor += 1
        } else {
            return nil
        }

        let markerLength = cursor - start
        if cursor < end && !GFMUnicode.isSpaceOrTab(bytes[cursor]) {
            return nil
        }

        // Measure column spaces after marker (expanding tabs against column).
        var col = startColumn + markerLength
        var spaces = 0
        var scan = cursor
        while scan < end {
            let b = bytes[scan]
            if b == 0x20 {
                spaces += 1
                col += 1
            } else if b == 0x09 {
                let advance = 4 - (col % 4)
                spaces += advance
                col += advance
            } else {
                break
            }
            scan += 1
        }

        let isBlank = scan == end
        if interruptsParagraph && isBlank {
            return nil
        }

        let padding: Int
        if isBlank || spaces >= 5 {
            padding = markerLength + 1
        } else if spaces >= 1 {
            padding = markerLength + spaces
        } else {
            padding = markerLength + 1
        }

        return ListMarker(
            isOrdered: isOrdered,
            start: startNumber,
            delimiter: delimiter,
            markerLength: markerLength,
            spacesAfterMarker: spaces,
            padding: padding,
            isBlankAfterMarker: isBlank
        )
    }

    /// Scans a GFM tasklist marker (`[ ]`, `[x]`, `[X]`) at the exact start of item content.
    /// Does NOT search past the leading marker so `[x]` later in the label cannot flip an unchecked item.
    static func scanTaskListMarker(in bytes: [UInt8], from start: Int, end: Int) -> GFMListItem.TaskState? {
        guard start + 3 < end,
              bytes[start] == UInt8(ascii: "["),
              bytes[start + 2] == UInt8(ascii: "]"),
              GFMUnicode.isSpaceOrTab(bytes[start + 3]) else {
            return nil
        }
        switch bytes[start + 1] {
        case UInt8(ascii: " "): return .unchecked
        case UInt8(ascii: "x"), UInt8(ascii: "X"): return .checked
        default: return nil
        }
    }

    /// Scans a footnote definition opener `[^label]:` at `start`.
    static func scanFootnoteDefinition(
        in bytes: [UInt8], from start: Int, end: Int
    ) -> (label: String, contentStart: Int)? {
        guard start + 4 <= end,
              bytes[start] == UInt8(ascii: "["),
              bytes[start + 1] == UInt8(ascii: "^") else {
            return nil
        }
        var cursor = start + 2
        while cursor < end {
            let b = bytes[cursor]
            if b == UInt8(ascii: "]") {
                break
            }
            if GFMUnicode.isASCIIWhitespace(b) || b == 0 {
                return nil
            }
            cursor += 1
        }
        let labelLength = cursor - (start + 2)
        guard labelLength >= 1, cursor + 1 < end,
              bytes[cursor] == UInt8(ascii: "]"),
              bytes[cursor + 1] == UInt8(ascii: ":") else {
            return nil
        }
        let label = GFMUnicode.decodeTextReplacingNUL(bytes[(start + 2)..<cursor])
        var after = cursor + 2
        while after < end && GFMUnicode.isSpaceOrTab(bytes[after]) {
            after += 1
        }
        return (label, after)
    }

    // MARK: - HTML Block Scanners

    /// Returns HTML block type (1...7) starting at `start`, or `nil`.
    static func scanHTMLBlockStart(
        in bytes: [UInt8], from start: Int, end: Int, canInterruptParagraph: Bool
    ) -> Int? {
        guard start + 1 < end, bytes[start] == UInt8(ascii: "<") else { return nil }
        if startsWith(bytes, at: start, end: end, ascii: "<!--") {
            return 2
        }
        if startsWith(bytes, at: start, end: end, ascii: "<?") {
            return 3
        }
        if start + 2 < end, bytes[start + 1] == UInt8(ascii: "!") {
            let third = bytes[start + 2]
            if third >= UInt8(ascii: "A") && third <= UInt8(ascii: "Z") {
                return 4
            }
            if startsWith(bytes, at: start, end: end, ascii: "<![CDATA[") {
                return 5
            }
        }

        // Check type 1 and type 6 tag names.
        var cursor = start + 1
        let isClosing = cursor < end && bytes[cursor] == UInt8(ascii: "/")
        if isClosing { cursor += 1 }
        let nameStart = cursor
        while cursor < end && (GFMUnicode.isASCIIAlpha(bytes[cursor]) || GFMUnicode.isASCIIDigit(bytes[cursor])) {
            cursor += 1
        }
        if cursor > nameStart {
            let tagName = String(decoding: bytes[nameStart..<cursor], as: UTF8.self).lowercased()
            if !isClosing && type1HTMLTags.contains(tagName) {
                if cursor == end || GFMUnicode.isSpaceOrTab(bytes[cursor]) || bytes[cursor] == UInt8(ascii: ">") {
                    return 1
                }
            }
            if blockHTMLTags.contains(tagName) {
                if cursor == end || GFMUnicode.isSpaceOrTab(bytes[cursor]) || bytes[cursor] == UInt8(ascii: ">")
                    || (cursor + 1 <= end && startsWith(bytes, at: cursor, end: end, ascii: "/>")) {
                    return 6
                }
            }
        }

        // Type 7: single complete open or closing tag followed only by spaces/tabs (cannot interrupt paragraph).
        if canInterruptParagraph, let tagLen = scanHTMLOpenOrClosingTag(in: bytes, from: start, end: end) {
            var tail = start + tagLen
            while tail < end && GFMUnicode.isSpaceOrTab(bytes[tail]) {
                tail += 1
            }
            if tail == end {
                // Exclude type 1 tags when closing tag was written alone? Type 1 only checks open tag; closing </pre> is type 6!
                return 7
            }
        }
        return nil
    }

    static func matchesHTMLBlockEnd(type: Int, in bytes: [UInt8], from start: Int, end: Int) -> Bool {
        switch type {
        case 1:
            return containsType1EndTag(in: bytes, from: start, end: end)
        case 2:
            return containsASCII(bytes, from: start, end: end, pattern: [0x2D, 0x2D, 0x3E]) // -->
        case 3:
            return containsASCII(bytes, from: start, end: end, pattern: [0x3F, 0x3E]) // ?>
        case 4:
            return bytes[start..<end].contains(UInt8(ascii: ">"))
        case 5:
            return containsASCII(bytes, from: start, end: end, pattern: [0x5D, 0x5D, 0x3E]) // ]]>
        default:
            return false
        }
    }

    private static func containsType1EndTag(in bytes: [UInt8], from start: Int, end: Int) -> Bool {
        var i = start
        while i + 5 < end {
            if bytes[i] == UInt8(ascii: "<") && bytes[i + 1] == UInt8(ascii: "/") {
                let nameStart = i + 2
                var j = nameStart
                while j < end && GFMUnicode.isASCIIAlpha(bytes[j]) {
                    j += 1
                }
                if j < end && bytes[j] == UInt8(ascii: ">") && j > nameStart {
                    let name = String(decoding: bytes[nameStart..<j], as: UTF8.self).lowercased()
                    if type1HTMLTags.contains(name) {
                        return true
                    }
                }
            }
            i += 1
        }
        return false
    }

    // MARK: - Inline HTML & Autolink Scanners

    /// Scans an inline HTML tag/comment/PI/declaration/CDATA starting with `<` at `start`.
    /// Returns total length including `<` and `>`, or `nil`.
    static func scanInlineHTML(in bytes: [UInt8], from start: Int, end: Int) -> Int? {
        guard start + 2 < end, bytes[start] == UInt8(ascii: "<") else { return nil }
        let next = bytes[start + 1]
        if GFMUnicode.isASCIIAlpha(next) || next == UInt8(ascii: "/") {
            return scanHTMLOpenOrClosingTag(in: bytes, from: start, end: end)
        }
        if next == UInt8(ascii: "!") {
            if startsWith(bytes, at: start, end: end, ascii: "<!--") {
                return scanHTMLComment(in: bytes, from: start, end: end)
            }
            if startsWith(bytes, at: start, end: end, ascii: "<![CDATA[") {
                return scanHTMLCDATA(in: bytes, from: start, end: end)
            }
            return scanHTMLDeclaration(in: bytes, from: start, end: end)
        }
        if next == UInt8(ascii: "?") {
            return scanHTMLPI(in: bytes, from: start, end: end)
        }
        return nil
    }

    static func scanHTMLOpenOrClosingTag(in bytes: [UInt8], from start: Int, end: Int) -> Int? {
        guard start + 2 < end, bytes[start] == UInt8(ascii: "<") else { return nil }
        var cursor = start + 1
        if bytes[cursor] == UInt8(ascii: "/") {
            cursor += 1
            guard cursor < end, GFMUnicode.isASCIIAlpha(bytes[cursor]) else { return nil }
            cursor += 1
            while cursor < end && (GFMUnicode.isASCIIAlnum(bytes[cursor]) || bytes[cursor] == UInt8(ascii: "-")) {
                cursor += 1
            }
            while cursor < end && GFMUnicode.isASCIIWhitespace(bytes[cursor]) {
                cursor += 1
            }
            guard cursor < end, bytes[cursor] == UInt8(ascii: ">") else { return nil }
            return cursor + 1 - start
        }

        guard GFMUnicode.isASCIIAlpha(bytes[cursor]) else { return nil }
        cursor += 1
        while cursor < end && (GFMUnicode.isASCIIAlnum(bytes[cursor]) || bytes[cursor] == UInt8(ascii: "-")) {
            cursor += 1
        }

        // Attributes: (whitespace+ attrName attrValueSpec?)*
        while cursor < end {
            let wsStart = cursor
            while cursor < end && GFMUnicode.isASCIIWhitespace(bytes[cursor]) {
                cursor += 1
            }
            if cursor < end {
                if bytes[cursor] == UInt8(ascii: ">") {
                    return cursor + 1 - start
                }
                if cursor + 1 < end && bytes[cursor] == UInt8(ascii: "/") && bytes[cursor + 1] == UInt8(ascii: ">") {
                    return cursor + 2 - start
                }
            }
            guard cursor > wsStart, cursor < end else { return nil }
            // Attribute name: [a-zA-Z_:][a-zA-Z0-9:._-]*
            let a0 = bytes[cursor]
            guard GFMUnicode.isASCIIAlpha(a0) || a0 == UInt8(ascii: "_") || a0 == UInt8(ascii: ":") else {
                return nil
            }
            cursor += 1
            while cursor < end {
                let b = bytes[cursor]
                if GFMUnicode.isASCIIAlnum(b) || b == UInt8(ascii: ":") || b == UInt8(ascii: ".")
                    || b == UInt8(ascii: "_") || b == UInt8(ascii: "-") {
                    cursor += 1
                } else {
                    break
                }
            }
            // Optional = value
            var scan = cursor
            while scan < end && GFMUnicode.isASCIIWhitespace(bytes[scan]) {
                scan += 1
            }
            if scan < end && bytes[scan] == UInt8(ascii: "=") {
                scan += 1
                while scan < end && GFMUnicode.isASCIIWhitespace(bytes[scan]) {
                    scan += 1
                }
                guard scan < end else { return nil }
                let q = bytes[scan]
                if q == UInt8(ascii: "\"") || q == UInt8(ascii: "'") {
                    scan += 1
                    while scan < end && bytes[scan] != q && bytes[scan] != 0 {
                        scan += 1
                    }
                    guard scan < end && bytes[scan] == q else { return nil }
                    scan += 1
                } else {
                    let valStart = scan
                    while scan < end {
                        let b = bytes[scan]
                        if GFMUnicode.isASCIIWhitespace(b) || b == UInt8(ascii: "\"") || b == UInt8(ascii: "'")
                            || b == UInt8(ascii: "=") || b == UInt8(ascii: "<") || b == UInt8(ascii: ">")
                            || b == UInt8(ascii: "`") || b == 0 {
                            break
                        }
                        scan += 1
                    }
                    guard scan > valStart else { return nil }
                }
                cursor = scan
            }
        }
        return nil
    }

    static func scanHTMLComment(in bytes: [UInt8], from start: Int, end: Int) -> Int? {
        guard start + 4 <= end, startsWith(bytes, at: start, end: end, ascii: "<!--") else { return nil }
        let after = start + 4
        if after < end && bytes[after] == UInt8(ascii: ">") {
            return 5 // <!-->
        }
        if after + 1 < end && bytes[after] == UInt8(ascii: "-") && bytes[after + 1] == UInt8(ascii: ">") {
            return 6 // <!--->
        }
        var cursor = after
        while cursor + 2 < end {
            if bytes[cursor] == 0 { return nil }
            if bytes[cursor] == UInt8(ascii: "-") && bytes[cursor + 1] == UInt8(ascii: "-") {
                if bytes[cursor + 2] == UInt8(ascii: ">") {
                    return cursor + 3 - start
                }
            }
            cursor += 1
        }
        return nil
    }

    static func scanHTMLPI(in bytes: [UInt8], from start: Int, end: Int) -> Int? {
        guard start + 4 <= end, bytes[start] == UInt8(ascii: "<"), bytes[start + 1] == UInt8(ascii: "?") else {
            return nil
        }
        var cursor = start + 2
        while cursor + 1 < end {
            if bytes[cursor] == 0 { return nil }
            if bytes[cursor] == UInt8(ascii: "?") && bytes[cursor + 1] == UInt8(ascii: ">") {
                return cursor + 2 - start
            }
            cursor += 1
        }
        return nil
    }

    static func scanHTMLDeclaration(in bytes: [UInt8], from start: Int, end: Int) -> Int? {
        guard start + 4 <= end, bytes[start] == UInt8(ascii: "<"), bytes[start + 1] == UInt8(ascii: "!") else {
            return nil
        }
        var cursor = start + 2
        while cursor < end && bytes[cursor] >= UInt8(ascii: "A") && bytes[cursor] <= UInt8(ascii: "Z") {
            cursor += 1
        }
        guard cursor > start + 2, cursor < end, GFMUnicode.isASCIIWhitespace(bytes[cursor]) else { return nil }
        while cursor < end {
            if bytes[cursor] == 0 { return nil }
            if bytes[cursor] == UInt8(ascii: ">") {
                return cursor + 1 - start
            }
            cursor += 1
        }
        return nil
    }

    static func scanHTMLCDATA(in bytes: [UInt8], from start: Int, end: Int) -> Int? {
        guard start + 12 <= end, startsWith(bytes, at: start, end: end, ascii: "<![CDATA[") else { return nil }
        var cursor = start + 9
        while cursor + 2 < end {
            if bytes[cursor] == 0 { return nil }
            if bytes[cursor] == UInt8(ascii: "]") && bytes[cursor + 1] == UInt8(ascii: "]")
                && bytes[cursor + 2] == UInt8(ascii: ">") {
                return cursor + 3 - start
            }
            cursor += 1
        }
        return nil
    }

    /// Scans `<scheme:uri>` or `<user@domain>` starting with `<` at `start`.
    static func scanAngleAutolink(in bytes: [UInt8], from start: Int, end: Int) -> (length: Int, isEmail: Bool)? {
        guard start + 3 < end, bytes[start] == UInt8(ascii: "<") else { return nil }
        // Try URI autolink: scheme = [A-Za-z][A-Za-z0-9.+-]{1,31} followed by ':'
        if GFMUnicode.isASCIIAlpha(bytes[start + 1]) {
            var cursor = start + 2
            while cursor < end {
                let b = bytes[cursor]
                if GFMUnicode.isASCIIAlnum(b) || b == UInt8(ascii: ".") || b == UInt8(ascii: "+") || b == UInt8(ascii: "-") {
                    cursor += 1
                    if cursor - (start + 1) > 32 { break }
                } else {
                    break
                }
            }
            let schemeLen = cursor - (start + 1)
            if schemeLen >= 2, schemeLen <= 32, cursor < end, bytes[cursor] == UInt8(ascii: ":") {
                cursor += 1
                while cursor < end {
                    let b = bytes[cursor]
                    if b == UInt8(ascii: ">") {
                        return (cursor + 1 - start, false)
                    }
                    if b <= 0x20 || b == UInt8(ascii: "<") {
                        break
                    }
                    cursor += 1
                }
            }
        }

        // Try email autolink.
        var cursor = start + 1
        let localStart = cursor
        while cursor < end && isEmailLocalByte(bytes[cursor]) {
            cursor += 1
        }
        guard cursor > localStart, cursor < end, bytes[cursor] == UInt8(ascii: "@") else { return nil }
        cursor += 1
        guard let domainEnd = scanEmailDomain(in: bytes, from: cursor, end: end),
              domainEnd < end, bytes[domainEnd] == UInt8(ascii: ">") else {
            return nil
        }
        return (domainEnd + 1 - start, true)
    }

    static func scanEmailDomain(in bytes: [UInt8], from start: Int, end: Int) -> Int? {
        var cursor = start
        var labels = 0
        while cursor < end {
            let labelStart = cursor
            guard GFMUnicode.isASCIIAlnum(bytes[cursor]) else { return nil }
            var lastWasAlnum = true
            cursor += 1
            while cursor < end {
                let b = bytes[cursor]
                if GFMUnicode.isASCIIAlnum(b) {
                    lastWasAlnum = true
                    cursor += 1
                } else if b == UInt8(ascii: "-") {
                    lastWasAlnum = false
                    cursor += 1
                } else {
                    break
                }
                if cursor - labelStart > 63 { return nil }
            }
            guard lastWasAlnum else { return nil }
            labels += 1
            if cursor < end && bytes[cursor] == UInt8(ascii: ".") {
                cursor += 1
                if cursor == end { return nil }
                continue
            }
            break
        }
        return labels >= 1 ? cursor : nil
    }

    static func isEmailLocalByte(_ b: UInt8) -> Bool {
        if GFMUnicode.isASCIIAlnum(b) { return true }
        switch b {
        case UInt8(ascii: "."), UInt8(ascii: "!"), UInt8(ascii: "#"), UInt8(ascii: "$"),
             UInt8(ascii: "%"), UInt8(ascii: "&"), UInt8(ascii: "'"), UInt8(ascii: "*"),
             UInt8(ascii: "+"), UInt8(ascii: "/"), UInt8(ascii: "="), UInt8(ascii: "?"),
             UInt8(ascii: "^"), UInt8(ascii: "_"), UInt8(ascii: "`"), UInt8(ascii: "{"),
             UInt8(ascii: "|"), UInt8(ascii: "}"), UInt8(ascii: "~"), UInt8(ascii: "-"):
            return true
        default:
            return false
        }
    }

    // MARK: - GFM Table Scanners

    private static func isTableSpace(_ b: UInt8) -> Bool {
        b == 0x20 || b == 0x09 || b == 0x0B || b == 0x0C
    }

    /// Parses a table delimiter row (`| :--- | :---: | ---: | --- |`). Returns alignments or `nil`.
    static func parseTableDelimiterRow(in bytes: [UInt8], start: Int, end: Int) -> [GFMTableAlignment]? {
        var cursor = start
        while cursor < end && isTableSpace(bytes[cursor]) {
            cursor += 1
        }
        guard cursor < end else { return nil }
        if bytes[cursor] == UInt8(ascii: "|") {
            cursor += 1
        }
        var alignments: [GFMTableAlignment] = []
        while true {
            while cursor < end && isTableSpace(bytes[cursor]) {
                cursor += 1
            }
            if cursor == end {
                return !alignments.isEmpty ? alignments : nil
            }
            var left = false
            if bytes[cursor] == UInt8(ascii: ":") {
                left = true
                cursor += 1
            }
            var dashes = 0
            while cursor < end && bytes[cursor] == UInt8(ascii: "-") {
                dashes += 1
                cursor += 1
            }
            guard dashes >= 1 else { return nil }
            var right = false
            if cursor < end && bytes[cursor] == UInt8(ascii: ":") {
                right = true
                cursor += 1
            }
            while cursor < end && isTableSpace(bytes[cursor]) {
                cursor += 1
            }
            let alignment: GFMTableAlignment = switch (left, right) {
            case (true, true): .center
            case (true, false): .left
            case (false, true): .right
            case (false, false): .none
            }
            alignments.append(alignment)

            if cursor == end {
                return alignments
            }
            guard bytes[cursor] == UInt8(ascii: "|") else { return nil }
            cursor += 1
            while cursor < end && isTableSpace(bytes[cursor]) {
                cursor += 1
            }
            if cursor == end {
                return alignments
            }
        }
    }

    /// Splits a GFM table row into trimmed cell byte ranges (and whether the row had a pipe).
    static func splitTableRowCells(
        in bytes: [UInt8], start: Int, end: Int
    ) -> (cells: [Range<Int>], hasPipe: Bool) {
        var cursor = start
        while cursor < end && isTableSpace(bytes[cursor]) {
            cursor += 1
        }
        var hasPipe = false
        if cursor < end && bytes[cursor] == UInt8(ascii: "|") {
            hasPipe = true
            cursor += 1
        }
        var cells: [Range<Int>] = []
        var cellStart = cursor
        var backslashes = 0
        while cursor < end {
            let b = bytes[cursor]
            if b == UInt8(ascii: "\\") {
                backslashes += 1
                cursor += 1
                continue
            }
            if b == UInt8(ascii: "|") && (backslashes % 2 == 0) {
                hasPipe = true
                cells.append(trimmedTableRange(in: bytes, start: cellStart, end: cursor))
                cursor += 1
                cellStart = cursor
                backslashes = 0
                continue
            }
            backslashes = 0
            cursor += 1
        }
        let trailing = trimmedTableRange(in: bytes, start: cellStart, end: end)
        if !(hasPipe && trailing.isEmpty) {
            cells.append(trailing)
        }
        return (cells, hasPipe)
    }

    static func trimmedTableRange(in bytes: [UInt8], start: Int, end: Int) -> Range<Int> {
        var lo = start
        var hi = end
        while lo < hi && isTableSpace(bytes[lo]) { lo += 1 }
        while hi > lo && isTableSpace(bytes[hi - 1]) { hi -= 1 }
        return lo..<hi
    }

    /// Rejects `javascript:`, `vbscript:`, `file:`, and `data:`
    /// except `data:image/{png,gif,jpeg,webp}` (case-insensitive).
    static func isDangerousURL(_ url: String) -> Bool {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.hasPrefix("javascript:") || trimmed.hasPrefix("vbscript:") || trimmed.hasPrefix("file:") {
            return true
        }
        if trimmed.hasPrefix("data:") {
            if trimmed.hasPrefix("data:image/png")
                || trimmed.hasPrefix("data:image/gif")
                || trimmed.hasPrefix("data:image/jpeg")
                || trimmed.hasPrefix("data:image/webp") {
                return false
            }
            return true
        }
        return false
    }

    static func startsWith(_ bytes: [UInt8], at start: Int, end: Int, ascii: String) -> Bool {
        let pattern = Array(ascii.utf8)
        guard start + pattern.count <= end else { return false }
        for idx in pattern.indices where bytes[start + idx] != pattern[idx] {
            return false
        }
        return true
    }

    private static func containsASCII(_ bytes: [UInt8], from start: Int, end: Int, pattern: [UInt8]) -> Bool {
        guard end - start >= pattern.count else { return false }
        let limit = end - pattern.count
        var i = start
        while i <= limit {
            var matched = true
            for j in pattern.indices where bytes[i + j] != pattern[j] {
                matched = false
                break
            }
            if matched { return true }
            i += 1
        }
        return false
    }
}
