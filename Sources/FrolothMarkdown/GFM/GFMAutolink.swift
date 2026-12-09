import Foundation

enum GFMAutolink {
    struct Segment {
        var bytes: [UInt8]
        var parts: [(decodedCount: Int, sourceRange: Range<Int>)]

        func sourceRange(forDecodedSlice slice: Range<Int>) -> Range<Int> {
            guard !parts.isEmpty else { return 0..<0 }
            if parts.count == 1 && parts[0].decodedCount == parts[0].sourceRange.count {
                let base = parts[0].sourceRange.lowerBound
                return (base + slice.lowerBound)..<(base + slice.upperBound)
            }
            let lower = sourceOffset(forDecodedOffset: slice.lowerBound, isEnd: false)
            let upper = slice.isEmpty ? lower : sourceOffset(forDecodedOffset: slice.upperBound, isEnd: true)
            return lower..<max(lower, upper)
        }

        func subSegment(forDecodedSlice slice: Range<Int>) -> Segment {
            let subBytes = Array(bytes[slice])
            var subParts: [(decodedCount: Int, sourceRange: Range<Int>)] = []
            var decodedPos = 0
            for part in parts {
                let partRange = decodedPos..<(decodedPos + part.decodedCount)
                decodedPos += part.decodedCount
                let overlapLo = max(partRange.lowerBound, slice.lowerBound)
                let overlapHi = min(partRange.upperBound, slice.upperBound)
                if overlapLo < overlapHi {
                    let count = overlapHi - overlapLo
                    if part.decodedCount == part.sourceRange.count {
                        let dStart = overlapLo - partRange.lowerBound
                        let srcLo = part.sourceRange.lowerBound + dStart
                        subParts.append((count, srcLo..<(srcLo + count)))
                    } else {
                        subParts.append((count, part.sourceRange))
                    }
                }
            }
            if subBytes.isEmpty { subParts = [] }
            return Segment(bytes: subBytes, parts: subParts)
        }

        private func sourceOffset(forDecodedOffset offset: Int, isEnd: Bool) -> Int {
            var pos = 0
            for part in parts {
                let end = pos + part.decodedCount
                if offset <= end {
                    if part.decodedCount == part.sourceRange.count {
                        return part.sourceRange.lowerBound + max(0, offset - pos)
                    }
                    if offset == pos && !isEnd {
                        return part.sourceRange.lowerBound
                    }
                    if offset == end && isEnd {
                        return part.sourceRange.upperBound
                    }
                    return isEnd ? part.sourceRange.upperBound : part.sourceRange.lowerBound
                }
                pos = end
            }
            return parts.last?.sourceRange.upperBound ?? 0
        }
    }

    static func process(
        segment: Segment,
        allowURLAndWWW: Bool,
        ids: inout GFMIDGenerator
    ) -> [GFMInline] {
        let bytes = segment.bytes
        guard !bytes.isEmpty else { return [] }
        // Fast precheck: must contain '.', ':', or '@'
        if allowURLAndWWW {
            if !bytes.contains(UInt8(ascii: ".")) && !bytes.contains(UInt8(ascii: ":")) && !bytes.contains(UInt8(ascii: "@")) {
                return [makeText(segment, ids: &ids)]
            }
        } else if !bytes.contains(UInt8(ascii: "@")) {
            return [makeText(segment, ids: &ids)]
        }

        // Pass 1: find URL (http/https/ftp) and www. matches if allowed, then Pass 2: email matches on remaining text.
        var pieces: [(isLink: Bool, destination: String, slice: Range<Int>)] = []
        if allowURLAndWWW {
            scanURLsAndWWW(in: bytes, into: &pieces)
        } else {
            pieces = [(false, "", 0..<bytes.count)]
        }

        var result: [GFMInline] = []
        for piece in pieces {
            if piece.isLink {
                let sub = segment.subSegment(forDecodedSlice: piece.slice)
                let srcRange = sub.sourceRange(forDecodedSlice: 0..<sub.bytes.count)
                let textNode = GFMInline(
                    id: ids.next(),
                    kind: .text(GFMUnicode.decodeTextReplacingNUL(sub.bytes[...])),
                    range: srcRange
                )
                result.append(GFMInline(
                    id: ids.next(),
                    kind: .link(destination: piece.destination, title: nil, children: [textNode]),
                    range: srcRange
                ))
            } else {
                let sub = segment.subSegment(forDecodedSlice: piece.slice)
                appendWithEmailAutolinks(sub, into: &result, ids: &ids)
            }
        }
        return result
    }

    private static func makeText(_ segment: Segment, ids: inout GFMIDGenerator) -> GFMInline {
        let range = segment.sourceRange(forDecodedSlice: 0..<segment.bytes.count)
        return GFMInline(
            id: ids.next(),
            kind: .text(GFMUnicode.decodeTextReplacingNUL(segment.bytes[...])),
            range: range
        )
    }

    // MARK: - www. and http/https/ftp://

    private static func scanURLsAndWWW(
        in bytes: [UInt8],
        into pieces: inout [(isLink: Bool, destination: String, slice: Range<Int>)]
    ) {
        let count = bytes.count
        var textStart = 0
        var i = 0
        while i < count {
            let b = bytes[i]
            if b == UInt8(ascii: "w"), i + 4 < count,
               bytes[i + 1] == UInt8(ascii: "w"), bytes[i + 2] == UInt8(ascii: "w"), bytes[i + 3] == UInt8(ascii: ".") {
                let prevOK = i == 0 || isAllowedWWWPrefix(bytes[i - 1])
                if prevOK, let matchEnd = matchWWW(in: bytes, from: i) {
                    if i > textStart {
                        pieces.append((false, "", textStart..<i))
                    }
                    let text = GFMUnicode.decodeTextReplacingNUL(bytes[i..<matchEnd])
                    pieces.append((true, "http://" + text, i..<matchEnd))
                    i = matchEnd
                    textStart = i
                    continue
                }
            } else if b == UInt8(ascii: ":"), i + 3 < count,
                      bytes[i + 1] == UInt8(ascii: "/"), bytes[i + 2] == UInt8(ascii: "/") {
                var schemeStart = i
                while schemeStart > textStart && GFMUnicode.isASCIIAlpha(bytes[schemeStart - 1]) {
                    schemeStart -= 1
                }
                if let matchEnd = matchSchemeURL(in: bytes, schemeStart: schemeStart, colonPos: i) {
                    if schemeStart > textStart {
                        pieces.append((false, "", textStart..<schemeStart))
                    }
                    let urlText = GFMUnicode.decodeTextReplacingNUL(bytes[schemeStart..<matchEnd])
                    pieces.append((true, urlText, schemeStart..<matchEnd))
                    i = matchEnd
                    textStart = i
                    continue
                }
            }
            i += 1
        }
        if textStart < count {
            pieces.append((false, "", textStart..<count))
        }
    }

    private static func isAllowedWWWPrefix(_ b: UInt8) -> Bool {
        GFMUnicode.isASCIIWhitespace(b)
            || b == UInt8(ascii: "*") || b == UInt8(ascii: "_")
            || b == UInt8(ascii: "~") || b == UInt8(ascii: "(")
    }

    static func matchWWW(in bytes: [UInt8], from start: Int) -> Int? {
        let prevOK = start == 0 || isAllowedWWWPrefix(bytes[start - 1])
        guard prevOK, start + 4 < bytes.count,
              bytes[start] == UInt8(ascii: "w"),
              bytes[start + 1] == UInt8(ascii: "w"),
              bytes[start + 2] == UInt8(ascii: "w"),
              bytes[start + 3] == UInt8(ascii: ".") else {
            return nil
        }
        guard let domainLen = checkDomain(in: bytes, from: start, allowShort: false), domainLen > 0 else {
            return nil
        }
        var end = start + domainLen
        while end < bytes.count && !GFMUnicode.isASCIIWhitespace(bytes[end]) && bytes[end] != UInt8(ascii: "<") {
            end += 1
        }
        let trimmedLen = trimTrailingAutolinkDelim(in: bytes, start: start, end: end)
        guard trimmedLen > 0 else { return nil }
        return start + trimmedLen
    }

    static func matchSchemeURL(in bytes: [UInt8], schemeStart: Int, colonPos: Int) -> Int? {
        let schemeLen = colonPos - schemeStart
        guard schemeLen >= 3, schemeLen <= 5 else { return nil }
        let scheme = String(decoding: bytes[schemeStart..<colonPos], as: UTF8.self).lowercased()
        guard scheme == "http" || scheme == "https" || scheme == "ftp" else { return nil }
        let hostStart = colonPos + 3
        guard hostStart < bytes.count, isValidHostChar(in: bytes, at: hostStart) else { return nil }
        guard let domainLen = checkDomain(in: bytes, from: hostStart, allowShort: true), domainLen > 0 else {
            return nil
        }
        var end = hostStart + domainLen
        while end < bytes.count && !GFMUnicode.isASCIIWhitespace(bytes[end]) && bytes[end] != UInt8(ascii: "<") {
            end += 1
        }
        let trimmedLen = trimTrailingAutolinkDelim(in: bytes, start: colonPos, end: end)
        guard trimmedLen > 0 else { return nil }
        return colonPos + trimmedLen
    }

    private static func isValidHostChar(in bytes: [UInt8], at index: Int) -> Bool {
        let (scalar, _) = GFMUnicode.scalar(in: bytes, at: index)
        return !GFMUnicode.isUnicodeWhitespace(scalar) && !GFMUnicode.isUnicodePunctuation(scalar)
    }

    private static func checkDomain(in bytes: [UInt8], from start: Int, allowShort: Bool) -> Int? {
        let size = bytes.count - start
        guard size >= 2 else { return nil }
        var i = 1
        var np = 0
        var uscore1 = 0
        var uscore2 = 0
        while i < size - 1 {
            let b = bytes[start + i]
            if b == UInt8(ascii: "_") {
                uscore2 += 1
                i += 1
            } else if b == UInt8(ascii: ".") {
                uscore1 = uscore2
                uscore2 = 0
                np += 1
                i += 1
            } else if b == UInt8(ascii: "-") {
                i += 1
            } else {
                let (scalar, len) = GFMUnicode.scalar(in: bytes, at: start + i)
                if !GFMUnicode.isUnicodeWhitespace(scalar) && !GFMUnicode.isUnicodePunctuation(scalar) {
                    i += len
                } else {
                    break
                }
            }
        }
        if i == size - 1 {
            let last = bytes[start + i]
            if last == UInt8(ascii: "_") {
                uscore2 += 1
                i += 1
            } else if last == UInt8(ascii: "-") {
                i += 1
            } else if last == UInt8(ascii: ".") {
                // Do not include trailing dot in domain end.
            } else {
                let (scalar, _) = GFMUnicode.scalar(in: bytes, at: start + i)
                if !GFMUnicode.isUnicodeWhitespace(scalar) && !GFMUnicode.isUnicodePunctuation(scalar) {
                    i += 1
                }
            }
        }
        if uscore1 > 0 || uscore2 > 0 {
            return nil
        }
        if allowShort {
            return i > 0 ? i : nil
        }
        return np > 0 ? i : nil
    }

    private static func trimTrailingAutolinkDelim(in bytes: [UInt8], start: Int, end: Int) -> Int {
        var limit = end - start
        var opening = 0
        var closing = 0
        for offset in 0..<limit {
            let b = bytes[start + offset]
            if b == UInt8(ascii: "<") {
                limit = offset
                break
            } else if b == UInt8(ascii: "(") {
                opening += 1
            } else if b == UInt8(ascii: ")") {
                closing += 1
            }
        }
        while limit > 0 {
            let last = bytes[start + limit - 1]
            switch last {
            case UInt8(ascii: ")"):
                if closing <= opening {
                    return limit
                }
                closing -= 1
                limit -= 1
            case UInt8(ascii: "?"), UInt8(ascii: "!"), UInt8(ascii: "."), UInt8(ascii: ","),
                 UInt8(ascii: ":"), UInt8(ascii: "*"), UInt8(ascii: "_"), UInt8(ascii: "~"),
                 UInt8(ascii: "'"), UInt8(ascii: "\""):
                limit -= 1
            case UInt8(ascii: ";"):
                var amp = limit - 2
                while amp > 0 && GFMUnicode.isASCIIAlpha(bytes[start + amp]) {
                    amp -= 1
                }
                if amp < limit - 2 && bytes[start + amp] == UInt8(ascii: "&") {
                    limit = amp
                } else {
                    limit -= 1
                }
            default:
                return limit
            }
        }
        return limit
    }

    // MARK: - Email Autolinks

    private static func appendWithEmailAutolinks(
        _ segment: Segment,
        into result: inout [GFMInline],
        ids: inout GFMIDGenerator
    ) {
        let bytes = segment.bytes
        let count = bytes.count
        var start = 0
        var offset = 0

        while offset < count - start {
            guard let atRel = bytes[(start + offset)..<count].firstIndex(of: UInt8(ascii: "@")) else {
                break
            }
            var maxRewind = atRel - (start + offset)
            var matchedEmail = false

            retryAt: while true {
                var rewind = 0
                var autoMailto = true
                var isXMPP = false
                while rewind < maxRewind {
                    let idx = start + offset + maxRewind - rewind - 1
                    let c = bytes[idx]
                    if GFMUnicode.isASCIIAlnum(c) || c == UInt8(ascii: ".") || c == UInt8(ascii: "+")
                        || c == UInt8(ascii: "-") || c == UInt8(ascii: "_") {
                        rewind += 1
                        continue
                    }
                    if c == UInt8(ascii: ":") {
                        if matchesProtocol("mailto:", in: bytes, before: idx, lowerBound: start + offset) {
                            autoMailto = false
                            rewind += 1
                            continue
                        }
                        if matchesProtocol("xmpp:", in: bytes, before: idx, lowerBound: start + offset) {
                            autoMailto = false
                            isXMPP = true
                            rewind += 1
                            continue
                        }
                    }
                    break
                }

                if rewind == 0 {
                    offset += maxRewind + 1
                    break retryAt
                }

                let atAbs = start + offset + maxRewind
                var linkEnd = 1
                var np = 0
                var foundSecondAt = false
                while atAbs + linkEnd < count {
                    let c = bytes[atAbs + linkEnd]
                    if GFMUnicode.isASCIIAlnum(c) {
                        linkEnd += 1
                    } else if c == UInt8(ascii: "@") {
                        offset += maxRewind + 1
                        maxRewind = linkEnd - 1
                        foundSecondAt = true
                        break
                    } else if c == UInt8(ascii: "."), atAbs + linkEnd + 1 < count,
                              GFMUnicode.isASCIIAlnum(bytes[atAbs + linkEnd + 1]) {
                        np += 1
                        linkEnd += 1
                    } else if c == UInt8(ascii: "/") && isXMPP {
                        linkEnd += 1
                    } else if c == UInt8(ascii: "-") || c == UInt8(ascii: "_") {
                        linkEnd += 1
                    } else {
                        break
                    }
                }
                if foundSecondAt {
                    continue retryAt
                }

                guard linkEnd >= 2, np > 0 else {
                    offset += maxRewind + linkEnd
                    break retryAt
                }
                let tailByte = bytes[atAbs + linkEnd - 1]
                guard GFMUnicode.isASCIIAlpha(tailByte) || tailByte == UInt8(ascii: ".") else {
                    offset += maxRewind + linkEnd
                    break retryAt
                }
                let finalEnd = trimTrailingAutolinkDelim(in: bytes, start: atAbs, end: atAbs + linkEnd)
                guard finalEnd > 0 else {
                    offset += maxRewind + 1
                    break retryAt
                }

                let linkSlice = (atAbs - rewind)..<(atAbs + finalEnd)
                if linkSlice.lowerBound > start {
                    let prefix = segment.subSegment(forDecodedSlice: start..<linkSlice.lowerBound)
                    result.append(makeText(prefix, ids: &ids))
                }
                let linkSub = segment.subSegment(forDecodedSlice: linkSlice)
                let linkRange = linkSub.sourceRange(forDecodedSlice: 0..<linkSub.bytes.count)
                let emailText = GFMUnicode.decodeTextReplacingNUL(linkSub.bytes[...])
                let destination = autoMailto ? "mailto:" + emailText : emailText
                let childText = GFMInline(id: ids.next(), kind: .text(emailText), range: linkRange)
                result.append(GFMInline(
                    id: ids.next(),
                    kind: .link(destination: destination, title: nil, children: [childText]),
                    range: linkRange
                ))
                start = linkSlice.upperBound
                offset = 0
                matchedEmail = true
                break retryAt
            }
            if matchedEmail { continue }
        }

        if start < count {
            let tail = segment.subSegment(forDecodedSlice: start..<count)
            result.append(makeText(tail, ids: &ids))
        }
    }

    private static func matchesProtocol(
        _ proto: String, in bytes: [UInt8], before colonIndex: Int, lowerBound: Int
    ) -> Bool {
        let pBytes = Array(proto.utf8) // includes ':'
        let prefixLen = pBytes.count - 1
        guard colonIndex - lowerBound >= prefixLen else { return false }
        let start = colonIndex - prefixLen
        for idx in 0..<prefixLen where bytes[start + idx] != pBytes[idx] {
            return false
        }
        if start == lowerBound { return true }
        return !GFMUnicode.isASCIIAlnum(bytes[start - 1])
    }
}
