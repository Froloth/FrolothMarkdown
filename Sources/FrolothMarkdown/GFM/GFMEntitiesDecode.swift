import Foundation

extension GFMEntities {
    /// Decodes one HTML character reference starting at `ampIndex` (`&`).
    ///
    /// Returns the decoded string and the number of UTF-8 bytes consumed (including `&` and `;`),
    /// or `nil` when the bytes do not form a recognized reference.
    static func decodeEntity(
        in bytes: [UInt8], at ampIndex: Int, maxDecimalDigits: Int = 7, maxHexDigits: Int = 6
    ) -> (value: String, consumed: Int)? {
        let count = bytes.count
        guard ampIndex >= 0, ampIndex + 2 < count, bytes[ampIndex] == UInt8(ascii: "&") else {
            return nil
        }

        if bytes[ampIndex + 1] == UInt8(ascii: "#") {
            let marker = bytes[ampIndex + 2]
            if marker == UInt8(ascii: "x") || marker == UInt8(ascii: "X") {
                return decodeNumericEntity(
                    in: bytes, ampIndex: ampIndex, digitStart: ampIndex + 3,
                    radix: 16, maxDigits: maxHexDigits
                )
            }
            return decodeNumericEntity(
                in: bytes, ampIndex: ampIndex, digitStart: ampIndex + 2,
                radix: 10, maxDigits: maxDecimalDigits
            )
        }

        // All 2,125 semicolon-terminated WHATWG keys match `[A-Za-z][A-Za-z0-9]{1,30}`.
        guard GFMUnicode.isASCIIAlpha(bytes[ampIndex + 1]) else { return nil }
        let maxNameEnd = min(count, ampIndex + 1 + 32)
        var cursor = ampIndex + 2
        while cursor < maxNameEnd, GFMUnicode.isASCIIAlnum(bytes[cursor]) {
            cursor += 1
        }
        let nameLen = cursor - (ampIndex + 1)
        guard nameLen >= 2, nameLen <= 31, cursor < count, bytes[cursor] == UInt8(ascii: ";") else {
            return nil
        }
        let name = String(decoding: bytes[(ampIndex + 1)..<cursor], as: UTF8.self)
        guard let value = table[name] else { return nil }
        return (value, cursor + 1 - ampIndex)
    }

    private static func decodeNumericEntity(
        in bytes: [UInt8], ampIndex: Int, digitStart: Int, radix: UInt32, maxDigits: Int
    ) -> (value: String, consumed: Int)? {
        let count = bytes.count
        var cursor = digitStart
        var codepoint: UInt32 = 0
        var digits = 0
        while cursor < count {
            let byte = bytes[cursor]
            let digit: UInt32?
            if byte >= UInt8(ascii: "0"), byte <= UInt8(ascii: "9") {
                digit = UInt32(byte - UInt8(ascii: "0"))
            } else if radix == 16, byte >= UInt8(ascii: "a"), byte <= UInt8(ascii: "f") {
                digit = UInt32(byte - UInt8(ascii: "a") + 10)
            } else if radix == 16, byte >= UInt8(ascii: "A"), byte <= UInt8(ascii: "F") {
                digit = UInt32(byte - UInt8(ascii: "A") + 10)
            } else {
                digit = nil
            }
            guard let digit else { break }
            digits += 1
            if digits > maxDigits { return nil }
            if codepoint < 0x110000 {
                codepoint = min(codepoint * radix + digit, 0x110000)
            }
            cursor += 1
        }
        guard digits >= 1, cursor < count, bytes[cursor] == UInt8(ascii: ";") else {
            return nil
        }
        let resolved: UInt32
        if codepoint == 0 || (0xD800...0xDFFF).contains(codepoint) || codepoint >= 0x110000 {
            resolved = 0xFFFD
        } else {
            resolved = codepoint
        }
        let scalar = Unicode.Scalar(resolved) ?? "\u{FFFD}"
        return (String(scalar), cursor + 1 - ampIndex)
    }

    /// Unescapes HTML character references in raw HTML text and attributes.
    static func unescapeHTML(
        _ text: String, maxDecimalDigits: Int = 8, maxHexDigits: Int = 8
    ) -> String {
        guard text.utf8.contains(UInt8(ascii: "&")) else { return text }
        let bytes = Array(text.utf8)
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var cursor = 0
        while cursor < bytes.count {
            if bytes[cursor] == UInt8(ascii: "&"),
               let decoded = decodeEntity(
                   in: bytes, at: cursor,
                   maxDecimalDigits: maxDecimalDigits, maxHexDigits: maxHexDigits
               ) {
                out.append(contentsOf: decoded.value.utf8)
                cursor += decoded.consumed
            } else {
                let nextAmp = bytes[cursor...].dropFirst().firstIndex(of: UInt8(ascii: "&")) ?? bytes.count
                out.append(contentsOf: bytes[cursor..<nextAmp])
                cursor = nextAmp
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// Unescapes CommonMark backslash escapes and HTML character references in one left-to-right pass.
    /// Used for link destinations, link titles, and fenced code info strings.
    static func unescapeBackslashesAndEntities(_ text: String) -> String {
        let bytes = Array(text.utf8)
        guard bytes.contains(UInt8(ascii: "\\")) || bytes.contains(UInt8(ascii: "&")) else {
            return text
        }
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var cursor = 0
        while cursor < bytes.count {
            let byte = bytes[cursor]
            if byte == UInt8(ascii: "\\"), cursor + 1 < bytes.count,
               GFMUnicode.isASCIIPunctuation(bytes[cursor + 1]) {
                out.append(bytes[cursor + 1])
                cursor += 2
            } else if byte == UInt8(ascii: "&"),
                      let decoded = decodeEntity(in: bytes, at: cursor) {
                out.append(contentsOf: decoded.value.utf8)
                cursor += decoded.consumed
            } else {
                out.append(byte)
                cursor += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }
}
