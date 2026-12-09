import Foundation

final class GFMInlineParser {
    private enum DraftKind {
        case root
        case text(GFMAutolink.Segment)
        case softBreak
        case lineBreak
        case code(String)
        case htmlInline(String)
        case emphasis
        case strong
        case strikethrough
        case link(destination: String, title: String?)
        case image(destination: String, title: String?, syntax: GFMInline.ImageSyntax)
        case tentativeFootnoteReference(rawLabel: String)
    }

    private final class DraftNode {
        var kind: DraftKind
        var bufferRange: Range<Int>
        var overrideSourceRange: Range<Int>?
        weak var parent: DraftNode?
        var firstChild: DraftNode?
        var lastChild: DraftNode?
        var prev: DraftNode?
        var next: DraftNode?

        init(kind: DraftKind, bufferRange: Range<Int>, overrideSourceRange: Range<Int>? = nil) {
            self.kind = kind
            self.bufferRange = bufferRange
            self.overrideSourceRange = overrideSourceRange
        }
    }

    private final class Delimiter {
        let id: Int
        let ch: UInt8
        var length: Int
        let originalLength: Int
        let node: DraftNode
        let canOpen: Bool
        let canClose: Bool
        var prev: Delimiter?
        var next: Delimiter?

        init(
            id: Int, ch: UInt8, length: Int, node: DraftNode,
            canOpen: Bool, canClose: Bool
        ) {
            self.id = id
            self.ch = ch
            self.length = length
            self.originalLength = length
            self.node = node
            self.canOpen = canOpen
            self.canClose = canClose
        }
    }

    private final class Bracket {
        let node: DraftNode
        let isImage: Bool
        let contentBufferStart: Int
        let canBeFootnote: Bool
        var active: Bool = true
        var previous: Bracket?
        let previousDelimiter: Delimiter?

        init(
            node: DraftNode, isImage: Bool, contentBufferStart: Int,
            canBeFootnote: Bool, previous: Bracket?, previousDelimiter: Delimiter?
        ) {
            self.node = node
            self.isImage = isImage
            self.contentBufferStart = contentBufferStart
            self.canBeFootnote = canBeFootnote
            self.previous = previous
            self.previousDelimiter = previousDelimiter
        }
    }

    private struct BottomKey: Hashable {
        let ch: UInt8
        let lengthMod3: Int
        let canOpen: Bool
    }

    private let bytes: [UInt8]
    private let spans: GFMSourceSpans
    private let references: [String: GFMLinkReference]
    private let options: GFMOptions
    private var pos = 0

    private let rootNode = DraftNode(kind: .root, bufferRange: 0..<0)
    private var delimiterHead: Delimiter?
    private var delimiterTail: Delimiter?
    private var nextDelimiterID = 1
    private var bracketTop: Bracket?
    private var openActiveLinkCount = 0
    private var backtickRunsByLength: [Int: [Int]]?
    private var backtickCursor: [Int: Int] = [:]
    private lazy var hasNUL: Bool = bytes.contains(0)
    private var noHTMLCommentFrom: Int = Int.max
    private var noHTMLPIFrom: Int = Int.max
    private var noHTMLDeclFrom: Int = Int.max
    private var noHTMLCDATAFrom: Int = Int.max

    private init(buffer: GFMBlockParser.LeafBuffer, references: [String: GFMLinkReference], options: GFMOptions) {
        self.bytes = buffer.bytes
        self.spans = buffer.spans
        self.references = references
        self.options = options
    }

    static func parse(
        buffer: GFMBlockParser.LeafBuffer,
        references: [String: GFMLinkReference],
        options: GFMOptions,
        ids: inout GFMIDGenerator,
        onTentativeFootnote: (String) -> GFMInline.Kind
    ) -> [GFMInline] {
        guard !buffer.bytes.isEmpty else { return [] }
        let parser = GFMInlineParser(buffer: buffer, references: references, options: options)
        parser.parseAll()
        let result = parser.materializeChildren(
            of: parser.rootNode,
            ids: &ids,
            onTentativeFootnote: onTentativeFootnote
        )
        parser.tearDown()
        return result
    }

    private func parseAll() {
        let count = bytes.count
        while pos < count {
            let b = bytes[pos]
            switch b {
            case 0x0A:
                handleNewline()
            case UInt8(ascii: "\\"):
                handleBackslash()
            case UInt8(ascii: "`"):
                handleBackticks()
            case UInt8(ascii: "*"), UInt8(ascii: "_"):
                handleDelimiter(b)
            case UInt8(ascii: "~"):
                if options.contains(.strikethrough) {
                    handleDelimiter(b)
                } else {
                    appendPlainChar()
                }
            case UInt8(ascii: "["):
                handleOpenBracket()
            case UInt8(ascii: "!"):
                if pos + 1 < count && bytes[pos + 1] == UInt8(ascii: "[") {
                    handleOpenImageBracket()
                } else {
                    appendPlainChar()
                }
            case UInt8(ascii: "]"):
                handleCloseBracket()
            case UInt8(ascii: "<"):
                handleOpenAngle()
            case UInt8(ascii: "&"):
                handleEntity()
            case UInt8(ascii: ":"):
                if options.contains(.autolink) && bracketTop == nil && handleColonAutolink() {
                    break
                }
                appendPlainChar()
            case UInt8(ascii: "w"):
                if options.contains(.autolink) && bracketTop == nil && handleWWWAutolink() {
                    break
                }
                appendPlainChar()
            default:
                appendPlainRun()
            }
        }
        processEmphasis(downTo: nil)
    }

    // MARK: - Linked-List Tree Helpers

    private func appendChild(_ child: DraftNode, to parent: DraftNode) {
        child.parent = parent
        child.next = nil
        if let tail = parent.lastChild {
            tail.next = child
            child.prev = tail
            parent.lastChild = child
        } else {
            child.prev = nil
            parent.firstChild = child
            parent.lastChild = child
        }
    }

    private func insertAfter(_ newNode: DraftNode, after target: DraftNode) {
        guard let parent = target.parent else { return }
        newNode.parent = parent
        newNode.prev = target
        newNode.next = target.next
        if let oldNext = target.next {
            oldNext.prev = newNode
        } else {
            parent.lastChild = newNode
        }
        target.next = newNode
    }

    private func unlinkNode(_ node: DraftNode) {
        guard let parent = node.parent else { return }
        if let prev = node.prev {
            prev.next = node.next
        } else {
            parent.firstChild = node.next
        }
        if let next = node.next {
            next.prev = node.prev
        } else {
            parent.lastChild = node.prev
        }
        node.parent = nil
        node.prev = nil
        node.next = nil
    }

    private func makeLiteralNode(_ sliceBytes: [UInt8], bufferRange: Range<Int>, sourceRange: Range<Int>? = nil) -> DraftNode {
        let src = sourceRange ?? spans.sourceRange(for: bufferRange)
        let segment = GFMAutolink.Segment(bytes: sliceBytes, parts: [(sliceBytes.count, src)])
        return DraftNode(kind: .text(segment), bufferRange: bufferRange, overrideSourceRange: src)
    }

    private func appendPlainChar() {
        let start = pos
        pos += 1
        let decoded = hasNUL
            ? Array(GFMUnicode.decodeTextReplacingNUL(bytes[start..<pos]).utf8)
            : Array(bytes[start..<pos])
        let src = spans.sourceRange(for: start..<pos)
        appendChild(makeLiteralNode(decoded, bufferRange: start..<pos, sourceRange: src), to: rootNode)
    }

    private func appendPlainRun() {
        let start = pos
        let count = bytes.count
        let autolink = options.contains(.autolink)
        while pos < count {
            let b = bytes[pos]
            if b == 0x0A || b == UInt8(ascii: "\\") || b == UInt8(ascii: "`")
                || b == UInt8(ascii: "*") || b == UInt8(ascii: "_")
                || b == UInt8(ascii: "[") || b == UInt8(ascii: "!") || b == UInt8(ascii: "]")
                || b == UInt8(ascii: "<") || b == UInt8(ascii: "&")
                || (b == UInt8(ascii: "~") && options.contains(.strikethrough)) {
                break
            }
            if autolink && b == UInt8(ascii: ":") && pos + 2 < count
                && bytes[pos + 1] == UInt8(ascii: "/") && bytes[pos + 2] == UInt8(ascii: "/") {
                break
            }
            if autolink && b == UInt8(ascii: "w") && pos + 4 < count
                && bytes[pos + 1] == UInt8(ascii: "w") && bytes[pos + 2] == UInt8(ascii: "w")
                && bytes[pos + 3] == UInt8(ascii: ".") {
                break
            }
            pos += 1
        }
        if pos == start {
            pos += 1
        }
        let decoded = hasNUL
            ? Array(GFMUnicode.decodeTextReplacingNUL(bytes[start..<pos]).utf8)
            : Array(bytes[start..<pos])
        let src = spans.sourceRange(for: start..<pos)
        appendChild(makeLiteralNode(decoded, bufferRange: start..<pos, sourceRange: src), to: rootNode)
    }

    private func handleWWWAutolink() -> Bool {
        let start = pos
        guard let endPos = GFMAutolink.matchWWW(in: bytes, from: start) else { return false }
        pos = endPos
        let textBytes = Array(GFMUnicode.decodeTextReplacingNUL(bytes[start..<endPos]).utf8)
        let textStr = String(decoding: textBytes, as: UTF8.self)
        let linkSrc = spans.sourceRange(for: start..<endPos)
        let linkNode = DraftNode(
            kind: .link(destination: "http://" + textStr, title: nil),
            bufferRange: start..<endPos,
            overrideSourceRange: linkSrc
        )
        appendChild(makeLiteralNode(textBytes, bufferRange: start..<endPos, sourceRange: linkSrc), to: linkNode)
        appendChild(linkNode, to: rootNode)
        return true
    }

    private func handleColonAutolink() -> Bool {
        let colonPos = pos
        guard colonPos + 3 < bytes.count,
              bytes[colonPos + 1] == UInt8(ascii: "/"),
              bytes[colonPos + 2] == UInt8(ascii: "/"),
              let prevNode = rootNode.lastChild,
              case var .text(segment) = prevNode.kind else {
            return false
        }
        var rewind = 0
        while rewind < segment.bytes.count && rewind < 5
            && GFMUnicode.isASCIIAlpha(segment.bytes[segment.bytes.count - 1 - rewind]) {
            rewind += 1
        }
        let schemeStart = colonPos - rewind
        guard rewind >= 3, schemeStart >= prevNode.bufferRange.lowerBound,
              let endPos = GFMAutolink.matchSchemeURL(in: bytes, schemeStart: schemeStart, colonPos: colonPos) else {
            return false
        }
        let keep = segment.bytes.count - rewind
        if keep == 0 {
            unlinkNode(prevNode)
        } else {
            segment = segment.subSegment(forDecodedSlice: 0..<keep)
            let newBuf = prevNode.bufferRange.lowerBound..<(prevNode.bufferRange.lowerBound + keep)
            prevNode.kind = .text(segment)
            prevNode.bufferRange = newBuf
            prevNode.overrideSourceRange = segment.sourceRange(forDecodedSlice: 0..<segment.bytes.count)
        }
        pos = endPos
        let urlBytes = Array(GFMUnicode.decodeTextReplacingNUL(bytes[schemeStart..<endPos]).utf8)
        let urlStr = String(decoding: urlBytes, as: UTF8.self)
        let linkSrc = spans.sourceRange(for: schemeStart..<endPos)
        let linkNode = DraftNode(
            kind: .link(destination: urlStr, title: nil),
            bufferRange: schemeStart..<endPos,
            overrideSourceRange: linkSrc
        )
        appendChild(makeLiteralNode(urlBytes, bufferRange: schemeStart..<endPos, sourceRange: linkSrc), to: linkNode)
        appendChild(linkNode, to: rootNode)
        return true
    }

    // MARK: - Inline Handlers

    private func handleNewline() {
        let nlPos = pos
        pos += 1
        while pos < bytes.count && bytes[pos] == 0x20 {
            pos += 1
        }

        // Check trailing spaces in preceding text node.
        var isHardBreak = false
        if let last = rootNode.lastChild, case var .text(segment) = last.kind {
            var trailingSpaces = 0
            while trailingSpaces < segment.bytes.count
                && segment.bytes[segment.bytes.count - 1 - trailingSpaces] == 0x20 {
                trailingSpaces += 1
            }
            if trailingSpaces > 0 {
                isHardBreak = trailingSpaces >= 2
                let keepCount = segment.bytes.count - trailingSpaces
                if keepCount == 0 {
                    unlinkNode(last)
                } else {
                    segment = segment.subSegment(forDecodedSlice: 0..<keepCount)
                    let newBufEnd = last.bufferRange.lowerBound + keepCount
                    let newSrc = segment.sourceRange(forDecodedSlice: 0..<segment.bytes.count)
                    last.kind = .text(segment)
                    last.bufferRange = last.bufferRange.lowerBound..<max(last.bufferRange.lowerBound, newBufEnd)
                    last.overrideSourceRange = newSrc
                }
            }
        }

        let brStart = nlPos
        let brNode = DraftNode(
            kind: isHardBreak ? .lineBreak : .softBreak,
            bufferRange: brStart..<brStart,
            overrideSourceRange: spans.sourceRange(for: nlPos..<nlPos)
        )
        appendChild(brNode, to: rootNode)
    }

    private func handleBackslash() {
        let slashPos = pos
        guard pos + 1 < bytes.count else {
            pos += 1
            appendChild(makeLiteralNode([UInt8(ascii: "\\")], bufferRange: slashPos..<(slashPos + 1)), to: rootNode)
            return
        }
        let next = bytes[pos + 1]
        if next == 0x0A {
            pos += 2
            while pos < bytes.count && bytes[pos] == 0x20 {
                pos += 1
            }
            let src = spans.sourceRange(for: slashPos..<(slashPos + 1))
            let brNode = DraftNode(kind: .lineBreak, bufferRange: slashPos..<(slashPos + 2), overrideSourceRange: src)
            appendChild(brNode, to: rootNode)
        } else if GFMUnicode.isASCIIPunctuation(next) {
            pos += 2
            let src = spans.sourceRange(for: slashPos..<pos)
            appendChild(makeLiteralNode([next], bufferRange: slashPos..<pos, sourceRange: src), to: rootNode)
        } else {
            pos += 1
            appendChild(makeLiteralNode([UInt8(ascii: "\\")], bufferRange: slashPos..<pos), to: rootNode)
        }
    }

    private func handleBackticks() {
        let openStart = pos
        while pos < bytes.count && bytes[pos] == UInt8(ascii: "`") {
            pos += 1
        }
        let openCount = pos - openStart
        let contentStart = pos
        let count = bytes.count

        if backtickRunsByLength == nil {
            let fastLimit = min(count, contentStart + 512)
            var scan = contentStart
            while scan < fastLimit {
                if bytes[scan] == UInt8(ascii: "`") {
                    let runStart = scan
                    while scan < count && bytes[scan] == UInt8(ascii: "`") {
                        scan += 1
                    }
                    if scan - runStart == openCount {
                        finishMatchedBackticks(
                            openStart: openStart, contentStart: contentStart, cStart: runStart, cEnd: scan
                        )
                        return
                    }
                } else {
                    scan += 1
                }
            }
            if scan >= count {
                let ticks = [UInt8](repeating: UInt8(ascii: "`"), count: openCount)
                appendChild(makeLiteralNode(ticks, bufferRange: openStart..<pos), to: rootNode)
                return
            }
            buildBacktickIndex(from: contentStart)
        }

        var matchedStart: Int?
        if let runs = backtickRunsByLength?[openCount] {
            var idx = backtickCursor[openCount] ?? 0
            while idx < runs.count && runs[idx] < contentStart {
                idx += 1
            }
            backtickCursor[openCount] = idx
            if idx < runs.count {
                matchedStart = runs[idx]
                backtickCursor[openCount] = idx + 1
            }
        }
        guard let cStart = matchedStart else {
            let ticks = [UInt8](repeating: UInt8(ascii: "`"), count: openCount)
            appendChild(makeLiteralNode(ticks, bufferRange: openStart..<pos), to: rootNode)
            return
        }
        finishMatchedBackticks(openStart: openStart, contentStart: contentStart, cStart: cStart, cEnd: cStart + openCount)
    }

    private func buildBacktickIndex(from start: Int) {
        var table: [Int: [Int]] = [:]
        var scan = start
        let count = bytes.count
        while scan < count {
            if bytes[scan] == UInt8(ascii: "`") {
                let runStart = scan
                while scan < count && bytes[scan] == UInt8(ascii: "`") {
                    scan += 1
                }
                table[scan - runStart, default: []].append(runStart)
            } else {
                scan += 1
            }
        }
        backtickRunsByLength = table
    }

    private func finishMatchedBackticks(openStart: Int, contentStart: Int, cStart: Int, cEnd: Int) {
        pos = cEnd
        var codeBytes = Array(bytes[contentStart..<cStart])
        for i in codeBytes.indices where codeBytes[i] == 0x0A {
            codeBytes[i] = 0x20
        }
        if codeBytes.count >= 2 && codeBytes.first == 0x20 && codeBytes.last == 0x20
            && codeBytes.contains(where: { $0 != 0x20 }) {
            codeBytes.removeFirst()
            codeBytes.removeLast()
        }
        let decoded = GFMUnicode.decodeTextReplacingNUL(codeBytes[...])
        let src = spans.sourceRange(for: openStart..<cEnd)
        appendChild(DraftNode(kind: .code(decoded), bufferRange: openStart..<cEnd, overrideSourceRange: src), to: rootNode)
    }

    private func handleEntity() {
        let ampPos = pos
        if let decoded = GFMEntities.decodeEntity(in: bytes, at: ampPos) {
            pos += decoded.consumed
            let src = spans.sourceRange(for: ampPos..<pos)
            appendChild(
                makeLiteralNode(Array(decoded.value.utf8), bufferRange: ampPos..<pos, sourceRange: src),
                to: rootNode
            )
        } else {
            pos += 1
            appendChild(makeLiteralNode([UInt8(ascii: "&")], bufferRange: ampPos..<pos), to: rootNode)
        }
    }

    private func handleOpenAngle() {
        let start = pos
        if let autolink = GFMScanners.scanAngleAutolink(in: bytes, from: start, end: bytes.count) {
            pos = start + autolink.length
            let innerRange = (start + 1)..<(pos - 1)
            let rawInner = GFMUnicode.decodeTextReplacingNUL(bytes[innerRange])
            let clean = GFMEntities.unescapeHTML(rawInner)
            let dest = autolink.isEmail ? "mailto:" + clean : clean
            let linkSrc = spans.sourceRange(for: start..<pos)
            let innerSrc = spans.sourceRange(for: innerRange)
            let linkNode = DraftNode(
                kind: .link(destination: dest, title: nil),
                bufferRange: start..<pos,
                overrideSourceRange: linkSrc
            )
            let textNode = makeLiteralNode(Array(clean.utf8), bufferRange: innerRange, sourceRange: innerSrc)
            appendChild(textNode, to: linkNode)
            appendChild(linkNode, to: rootNode)
            return
        }

        if let htmlLen = scanInlineHTMLGuarded(from: start) {
            pos = start + htmlLen
            let raw = GFMUnicode.decodeTextReplacingNUL(bytes[start..<pos])
            let src = spans.sourceRange(for: start..<pos)
            appendChild(DraftNode(kind: .htmlInline(raw), bufferRange: start..<pos, overrideSourceRange: src), to: rootNode)
            return
        }

        pos += 1
        appendChild(makeLiteralNode([UInt8(ascii: "<")], bufferRange: start..<pos), to: rootNode)
    }

    private func scanInlineHTMLGuarded(from start: Int) -> Int? {
        let count = bytes.count
        guard start + 2 < count, bytes[start] == UInt8(ascii: "<") else { return nil }
        let next = bytes[start + 1]
        if GFMUnicode.isASCIIAlpha(next) || next == UInt8(ascii: "/") {
            return GFMScanners.scanHTMLOpenOrClosingTag(in: bytes, from: start, end: count)
        }
        if next == UInt8(ascii: "!") {
            if GFMScanners.startsWith(bytes, at: start, end: count, ascii: "<!--") {
                guard start < noHTMLCommentFrom else { return nil }
                if let len = GFMScanners.scanHTMLComment(in: bytes, from: start, end: count) { return len }
                if !hasNUL { noHTMLCommentFrom = start }
                return nil
            }
            if GFMScanners.startsWith(bytes, at: start, end: count, ascii: "<![CDATA[") {
                guard start < noHTMLCDATAFrom else { return nil }
                if let len = GFMScanners.scanHTMLCDATA(in: bytes, from: start, end: count) { return len }
                if !hasNUL { noHTMLCDATAFrom = start }
                return nil
            }
            guard start < noHTMLDeclFrom else { return nil }
            if let len = GFMScanners.scanHTMLDeclaration(in: bytes, from: start, end: count) { return len }
            if !hasNUL { noHTMLDeclFrom = start }
            return nil
        }
        if next == UInt8(ascii: "?") {
            guard start < noHTMLPIFrom else { return nil }
            if let len = GFMScanners.scanHTMLPI(in: bytes, from: start, end: count) { return len }
            if !hasNUL { noHTMLPIFrom = start }
            return nil
        }
        return nil
    }

    // MARK: - Delimiters (*, _, ~)

    private func handleDelimiter(_ ch: UInt8) {
        let start = pos
        while pos < bytes.count && bytes[pos] == ch {
            pos += 1
        }
        let length = pos - start

        let before = GFMUnicode.scalarBefore(in: bytes, index: start)
        let after = GFMUnicode.scalarAt(in: bytes, index: pos)
        let beforeWS = GFMUnicode.isUnicodeWhitespace(before)
        let afterWS = GFMUnicode.isUnicodeWhitespace(after)
        let beforePunct = GFMUnicode.isUnicodePunctuation(before)
        let afterPunct = GFMUnicode.isUnicodePunctuation(after)

        let leftFlanking = !afterWS && (!afterPunct || beforeWS || beforePunct)
        let rightFlanking = !beforeWS && (!beforePunct || afterWS || afterPunct)

        let canOpen: Bool
        let canClose: Bool
        if ch == UInt8(ascii: "_") {
            canOpen = leftFlanking && (!rightFlanking || beforePunct)
            canClose = rightFlanking && (!leftFlanking || afterPunct)
        } else if ch == UInt8(ascii: "~") {
            if length <= 2 {
                canOpen = leftFlanking
                canClose = rightFlanking
            } else {
                canOpen = false
                canClose = false
            }
        } else {
            canOpen = leftFlanking
            canClose = rightFlanking
        }

        let delimBytes = [UInt8](repeating: ch, count: length)
        let textNode = makeLiteralNode(delimBytes, bufferRange: start..<pos)
        appendChild(textNode, to: rootNode)

        if canOpen || canClose {
            let delim = Delimiter(
                id: nextDelimiterID, ch: ch, length: length, node: textNode,
                canOpen: canOpen, canClose: canClose
            )
            nextDelimiterID += 1
            pushDelimiter(delim)
        }
    }

    private func pushDelimiter(_ delim: Delimiter) {
        delim.prev = delimiterTail
        delim.next = nil
        if let tail = delimiterTail {
            tail.next = delim
        } else {
            delimiterHead = delim
        }
        delimiterTail = delim
    }

    private func removeDelimiter(_ delim: Delimiter) {
        if let prev = delim.prev {
            prev.next = delim.next
        } else {
            delimiterHead = delim.next
        }
        if let next = delim.next {
            next.prev = delim.prev
        } else {
            delimiterTail = delim.prev
        }
        delim.prev = nil
        delim.next = nil
    }

    private func removeDelimitersAbove(_ bottom: Delimiter?) {
        var cur = delimiterTail
        while let d = cur, d !== bottom {
            let prev = d.prev
            removeDelimiter(d)
            cur = prev
        }
    }

    private func processEmphasis(downTo stackBottom: Delimiter?) {
        var openersBottom: [BottomKey: Int] = [:]
        let bottomID = stackBottom?.id ?? 0

        var closer = (stackBottom != nil) ? stackBottom?.next : delimiterHead
        while let currentCloser = closer {
            guard currentCloser.canClose else {
                closer = currentCloser.next
                continue
            }

            let ch = currentCloser.ch
            let bottomKey = BottomKey(
                ch: ch,
                lengthMod3: ch == UInt8(ascii: "~") ? currentCloser.length : (currentCloser.originalLength % 3),
                canOpen: currentCloser.canOpen
            )
            let limitID = max(bottomID, openersBottom[bottomKey] ?? 0)

            var opener = currentCloser.prev
            var foundOpener: Delimiter?
            while let cand = opener, cand.id > limitID {
                if cand.ch == ch && cand.canOpen {
                    if ch == UInt8(ascii: "~") {
                        if cand.length == currentCloser.length {
                            foundOpener = cand
                            break
                        }
                    } else {
                        let oddMatch = (cand.canOpen && cand.canClose) || (currentCloser.canOpen && currentCloser.canClose)
                        if oddMatch && ((cand.originalLength + currentCloser.originalLength) % 3 == 0)
                            && !(cand.originalLength % 3 == 0 && currentCloser.originalLength % 3 == 0) {
                            opener = cand.prev
                            continue
                        }
                        foundOpener = cand
                        break
                    }
                }
                opener = cand.prev
            }

            guard let matchedOpener = foundOpener else {
                openersBottom[bottomKey] = limitID
                // Actually set bottom to currentCloser.prev? No, spec sets openersBottom[key] = currentCloser.prev (highest searched without match)!
                // Wait: set to currentCloser.id or stackBottom? Setting to currentCloser.prev?.id before removing means any future closer won't scan past this point!
                if let prevID = currentCloser.prev?.id, prevID > limitID {
                    openersBottom[bottomKey] = prevID
                }
                let nextCloser = currentCloser.next
                if !currentCloser.canOpen {
                    removeDelimiter(currentCloser)
                }
                closer = nextCloser
                continue
            }

            let useDelims: Int
            let wrapperKind: DraftKind
            if ch == UInt8(ascii: "~") {
                useDelims = matchedOpener.length
                wrapperKind = .strikethrough
            } else if matchedOpener.length >= 2 && currentCloser.length >= 2 {
                useDelims = 2
                wrapperKind = .strong
            } else {
                useDelims = 1
                wrapperKind = .emphasis
            }

            let wrapBufStart = matchedOpener.node.bufferRange.upperBound - useDelims
            let wrapBufEnd = currentCloser.node.bufferRange.lowerBound + useDelims
            let wrapper = DraftNode(
                kind: wrapperKind,
                bufferRange: wrapBufStart..<wrapBufEnd,
                overrideSourceRange: spans.sourceRange(for: wrapBufStart..<wrapBufEnd)
            )

            // Trim opener & closer text nodes when any delimiter bytes remain.
            matchedOpener.length -= useDelims
            if matchedOpener.length > 0 {
                trimTrailingDelimiters(matchedOpener.node, count: useDelims)
            }
            currentCloser.length -= useDelims
            if currentCloser.length > 0 {
                trimLeadingDelimiters(currentCloser.node, count: useDelims)
            }

            // Move nodes strictly between opener.node and closer.node into wrapper.
            var child = matchedOpener.node.next
            while let cur = child, cur !== currentCloser.node {
                let next = cur.next
                unlinkNode(cur)
                appendChild(cur, to: wrapper)
                child = next
            }
            insertAfter(wrapper, after: matchedOpener.node)

            // Remove all delimiters strictly between matchedOpener and currentCloser.
            var between = currentCloser.prev
            while let d = between, d !== matchedOpener {
                let prev = d.prev
                removeDelimiter(d)
                between = prev
            }

            if matchedOpener.length == 0 {
                unlinkNode(matchedOpener.node)
                removeDelimiter(matchedOpener)
            }

            if currentCloser.length == 0 {
                let nextCloser = currentCloser.next
                unlinkNode(currentCloser.node)
                removeDelimiter(currentCloser)
                closer = nextCloser
            }
        }

        removeDelimitersAbove(stackBottom)
    }

    private func trimTrailingDelimiters(_ node: DraftNode, count: Int) {
        guard case var .text(segment) = node.kind else { return }
        let keep = max(0, segment.bytes.count - count)
        segment = segment.subSegment(forDecodedSlice: 0..<keep)
        let newBuf = node.bufferRange.lowerBound..<(node.bufferRange.lowerBound + keep)
        node.kind = .text(segment)
        node.bufferRange = newBuf
        node.overrideSourceRange = spans.sourceRange(for: newBuf)
    }

    private func trimLeadingDelimiters(_ node: DraftNode, count: Int) {
        guard case var .text(segment) = node.kind else { return }
        let drop = min(count, segment.bytes.count)
        segment = segment.subSegment(forDecodedSlice: drop..<segment.bytes.count)
        let newBuf = (node.bufferRange.lowerBound + drop)..<node.bufferRange.upperBound
        node.kind = .text(segment)
        node.bufferRange = newBuf
        node.overrideSourceRange = spans.sourceRange(for: newBuf)
    }

    // MARK: - Brackets ([ / ![ / ])

    private func handleOpenBracket() {
        let start = pos
        pos += 1
        let node = makeLiteralNode([UInt8(ascii: "[")], bufferRange: start..<pos)
        appendChild(node, to: rootNode)
        let canFN = options.contains(.footnotes) && pos < bytes.count && bytes[pos] == UInt8(ascii: "^")
        openActiveLinkCount += 1
        bracketTop = Bracket(
            node: node, isImage: false, contentBufferStart: pos,
            canBeFootnote: canFN, previous: bracketTop, previousDelimiter: delimiterTail
        )
    }

    private func handleOpenImageBracket() {
        let start = pos
        pos += 2
        let node = makeLiteralNode([UInt8(ascii: "!"), UInt8(ascii: "[")], bufferRange: start..<pos)
        appendChild(node, to: rootNode)
        let canFN = options.contains(.footnotes) && pos < bytes.count && bytes[pos] == UInt8(ascii: "^")
        bracketTop = Bracket(
            node: node, isImage: true, contentBufferStart: pos,
            canBeFootnote: canFN, previous: bracketTop, previousDelimiter: delimiterTail
        )
    }

    private func handleCloseBracket() {
        let closeStart = pos
        pos += 1
        let initialPos = pos

        guard let opener = bracketTop else {
            appendChild(makeLiteralNode([UInt8(ascii: "]")], bufferRange: closeStart..<pos), to: rootNode)
            return
        }

        if !opener.active {
            bracketTop = opener.previous
            appendChild(makeLiteralNode([UInt8(ascii: "]")], bufferRange: closeStart..<pos), to: rootNode)
            return
        }

        // Try inline link/image: (...).
        if pos < bytes.count && bytes[pos] == UInt8(ascii: "("),
           let inlineTarget = scanInlineLinkTarget(from: pos) {
            pos = inlineTarget.endPos
            let syntax: GFMInline.ImageSyntax = .inline(
                destinationRange: spans.sourceRange(for: inlineTarget.destRawRange),
                isAngleBracketed: inlineTarget.isAngleBracketed
            )
            finishMatchedBracket(
                opener: opener, endPos: pos,
                destination: inlineTarget.destination, title: inlineTarget.title, imageSyntax: syntax
            )
            return
        }

        // Try reference link/image: [label], [], or shortcut.
        if !references.isEmpty {
            var refLabel: String?
            var matched = false
            if pos < bytes.count && bytes[pos] == UInt8(ascii: "["),
               let scanned = scanReferenceLinkLabel(from: pos) {
                pos = scanned.endPos
                if scanned.label.isEmpty {
                    let shortcutSlice = bytes[opener.contentBufferStart..<closeStart]
                    if isValidShortcutLabel(shortcutSlice) {
                        refLabel = GFMUnicode.decodeTextReplacingNUL(shortcutSlice)
                        matched = true
                    }
                } else {
                    refLabel = scanned.label
                    matched = true
                }
            } else {
                let shortcutSlice = bytes[opener.contentBufferStart..<closeStart]
                if isValidShortcutLabel(shortcutSlice) {
                    refLabel = GFMUnicode.decodeTextReplacingNUL(shortcutSlice)
                    matched = true
                }
            }

            if matched, let label = refLabel,
               let norm = GFMUnicode.normalizeReferenceLabel(label),
               let ref = references[norm] {
                finishMatchedBracket(
                    opener: opener, endPos: pos,
                    destination: ref.destination, title: ref.title, imageSyntax: .reference
                )
                return
            }
        }

        // Check footnote reference `[^label]` (rewind first!).
        pos = initialPos
        if opener.canBeFootnote {
            let labelStart = opener.contentBufferStart + 1
            if labelStart < closeStart {
                let rawBytes = bytes[labelStart..<closeStart]
                if !rawBytes.contains(0x0A) {
                    let rawLabel = GFMUnicode.decodeTextReplacingNUL(rawBytes)
                    bracketTop = opener.previous
                    if !opener.isImage && opener.active { openActiveLinkCount -= 1 }
                    // Remove delimiters and nodes after opener.node without emphasizing inside footnote ref.
                    removeDelimitersAbove(opener.previousDelimiter)
                    var cur = opener.node.next
                    while let node = cur {
                        let next = node.next
                        unlinkNode(node)
                        cur = next
                    }
                    let start = opener.node.bufferRange.lowerBound
                    if opener.isImage {
                        let bangRange = start..<(start + 1)
                        let bangSeg = GFMAutolink.Segment(
                            bytes: [UInt8(ascii: "!")],
                            parts: [(1, spans.sourceRange(for: bangRange))]
                        )
                        opener.node.kind = .text(bangSeg)
                        opener.node.bufferRange = bangRange
                        opener.node.overrideSourceRange = spans.sourceRange(for: bangRange)
                        let fnRange = (start + 1)..<initialPos
                        let fnNode = DraftNode(
                            kind: .tentativeFootnoteReference(rawLabel: rawLabel),
                            bufferRange: fnRange,
                            overrideSourceRange: spans.sourceRange(for: fnRange)
                        )
                        insertAfter(fnNode, after: opener.node)
                    } else {
                        let fullRange = start..<initialPos
                        opener.node.kind = .tentativeFootnoteReference(rawLabel: rawLabel)
                        opener.node.bufferRange = fullRange
                        opener.node.overrideSourceRange = spans.sourceRange(for: fullRange)
                    }
                    return
                }
            }
        }

        // No match: pop opener and emit literal `]`.
        bracketTop = opener.previous
        if !opener.isImage && opener.active { openActiveLinkCount -= 1 }
        appendChild(makeLiteralNode([UInt8(ascii: "]")], bufferRange: closeStart..<pos), to: rootNode)
    }

    private func finishMatchedBracket(
        opener: Bracket, endPos: Int, destination: String, title: String?, imageSyntax: GFMInline.ImageSyntax
    ) {
        bracketTop = opener.previous
        if !opener.isImage {
            if opener.active { openActiveLinkCount -= 1 }
            if openActiveLinkCount > 0 {
                var cur = bracketTop
                while let b = cur, openActiveLinkCount > 0 {
                    if !b.isImage {
                        if !b.active { break }
                        b.active = false
                        openActiveLinkCount -= 1
                    }
                    cur = b.previous
                }
            }
        }

        processEmphasis(downTo: opener.previousDelimiter)

        let fullRange = opener.node.bufferRange.lowerBound..<endPos
        let wrapperKind: DraftKind = opener.isImage
            ? .image(destination: destination, title: title, syntax: imageSyntax)
            : .link(destination: destination, title: title)
        let wrapper = DraftNode(
            kind: wrapperKind,
            bufferRange: fullRange,
            overrideSourceRange: spans.sourceRange(for: fullRange)
        )

        var child = opener.node.next
        while let cur = child {
            let next = cur.next
            unlinkNode(cur)
            appendChild(cur, to: wrapper)
            child = next
        }
        insertAfter(wrapper, after: opener.node)
        unlinkNode(opener.node)
    }

    private func isValidShortcutLabel(_ slice: ArraySlice<UInt8>) -> Bool {
        guard slice.count <= 999 else { return false }
        var i = slice.startIndex
        while i < slice.endIndex {
            let b = slice[i]
            if b == UInt8(ascii: "\\") {
                i = slice.index(after: i)
                if i < slice.endIndex { i = slice.index(after: i) }
            } else if b == UInt8(ascii: "[") || b == UInt8(ascii: "]") {
                return false
            } else {
                i = slice.index(after: i)
            }
        }
        return true
    }

    private func scanInlineLinkTarget(
        from openParenPos: Int
    ) -> (destination: String, destRawRange: Range<Int>, isAngleBracketed: Bool, title: String?, endPos: Int)? {
        var cursor = openParenPos + 1
        let count = bytes.count
        guard let afterWS1 = skipSpacesAndUpToOneNewline(from: cursor) else { return nil }
        cursor = afterWS1

        // Check empty parens `()`
        if cursor < count && bytes[cursor] == UInt8(ascii: ")") {
            return ("", cursor..<cursor, false, nil, cursor + 1)
        }

        guard let dest = GFMBlockParser.scanLinkDestination(in: bytes, from: cursor) else { return nil }
        cursor = dest.endIndex

        let beforeWS2 = cursor
        guard let afterWS2 = skipSpacesAndUpToOneNewline(from: cursor) else { return nil }
        cursor = afterWS2

        var title: String?
        if afterWS2 > beforeWS2, cursor < count,
           let scannedTitle = GFMBlockParser.scanLinkTitle(in: bytes, from: cursor) {
            title = scannedTitle.title
            cursor = scannedTitle.endIndex
            guard let afterWS3 = skipSpacesAndUpToOneNewline(from: cursor) else { return nil }
            cursor = afterWS3
        }

        guard cursor < count && bytes[cursor] == UInt8(ascii: ")") else { return nil }
        return (dest.destination, dest.rawRange, dest.isAngleBracketed, title, cursor + 1)
    }

    private func scanReferenceLinkLabel(from openBracketPos: Int) -> (label: String, endPos: Int)? {
        let count = bytes.count
        var cursor = openBracketPos + 1
        let start = cursor
        var length = 0
        while cursor < count {
            let b = bytes[cursor]
            if b == UInt8(ascii: "\\") {
                if cursor + 1 < count {
                    cursor += 2
                    length += 2
                } else {
                    return nil
                }
            } else if b == UInt8(ascii: "]") {
                let label = GFMUnicode.decodeTextReplacingNUL(bytes[start..<cursor])
                return (label, cursor + 1)
            } else if b == UInt8(ascii: "[") {
                return nil
            } else {
                cursor += 1
                length += 1
            }
            if length > 999 { return nil }
        }
        return nil
    }

    private func skipSpacesAndUpToOneNewline(from start: Int) -> Int? {
        var cursor = start
        var newlines = 0
        while cursor < bytes.count {
            let b = bytes[cursor]
            if b == 0x20 || b == 0x09 {
                cursor += 1
            } else if b == 0x0A {
                newlines += 1
                if newlines > 1 { return nil }
                cursor += 1
            } else {
                break
            }
        }
        return cursor
    }

    // MARK: - Materialize Final [GFMInline] + Autolink

    private static let maxInlineDepth = 48

    private struct MaterializeFrame {
        let parent: DraftNode
        var nextChild: DraftNode?
        let inLink: Bool
        let inImage: Bool
        let depth: Int
        var output: [GFMInline] = []
        var pendingText: GFMAutolink.Segment?
    }

    private func materializeChildren(
        of root: DraftNode,
        ids: inout GFMIDGenerator,
        onTentativeFootnote: (String) -> GFMInline.Kind
    ) -> [GFMInline] {
        var stack: [MaterializeFrame] = [
            MaterializeFrame(parent: root, nextChild: root.firstChild, inLink: false, inImage: false, depth: 0)
        ]

        func flushPendingText(in frame: inout MaterializeFrame) {
            guard let segment = frame.pendingText else { return }
            frame.pendingText = nil
            if options.contains(.autolink) && !frame.inLink {
                frame.output.append(contentsOf: GFMAutolink.process(
                    segment: segment,
                    allowURLAndWWW: false,
                    ids: &ids
                ))
            } else {
                let range = segment.sourceRange(forDecodedSlice: 0..<segment.bytes.count)
                frame.output.append(GFMInline(
                    id: ids.next(),
                    kind: .text(GFMUnicode.decodeTextReplacingNUL(segment.bytes[...])),
                    range: range
                ))
            }
        }

        func appendSegment(_ seg: GFMAutolink.Segment, to frame: inout MaterializeFrame) {
            guard !seg.bytes.isEmpty else { return }
            if frame.pendingText != nil {
                frame.pendingText!.bytes.append(contentsOf: seg.bytes)
                frame.pendingText!.parts.append(contentsOf: seg.parts)
            } else {
                frame.pendingText = seg
            }
        }

        while !stack.isEmpty {
            let idx = stack.count - 1
            if let node = stack[idx].nextChild {
                stack[idx].nextChild = node.next
                switch node.kind {
                case let .text(seg):
                    appendSegment(seg, to: &stack[idx])

                case .softBreak:
                    flushPendingText(in: &stack[idx])
                    stack[idx].output.append(GFMInline(
                        id: ids.next(), kind: .softBreak,
                        range: node.overrideSourceRange ?? spans.sourceRange(for: node.bufferRange)
                    ))

                case .lineBreak:
                    flushPendingText(in: &stack[idx])
                    stack[idx].output.append(GFMInline(
                        id: ids.next(), kind: .lineBreak,
                        range: node.overrideSourceRange ?? spans.sourceRange(for: node.bufferRange)
                    ))

                case let .code(code):
                    flushPendingText(in: &stack[idx])
                    stack[idx].output.append(GFMInline(
                        id: ids.next(), kind: .code(code),
                        range: node.overrideSourceRange ?? spans.sourceRange(for: node.bufferRange)
                    ))

                case let .htmlInline(html):
                    flushPendingText(in: &stack[idx])
                    stack[idx].output.append(GFMInline(
                        id: ids.next(), kind: .htmlInline(html),
                        range: node.overrideSourceRange ?? spans.sourceRange(for: node.bufferRange)
                    ))

                case let .tentativeFootnoteReference(rawLabel):
                    let resolved = onTentativeFootnote(rawLabel)
                    let srcRange = node.overrideSourceRange ?? spans.sourceRange(for: node.bufferRange)
                    if case let .text(literalText) = resolved {
                        let raw = Array(literalText.utf8)
                        appendSegment(GFMAutolink.Segment(bytes: raw, parts: [(raw.count, srcRange)]), to: &stack[idx])
                    } else {
                        flushPendingText(in: &stack[idx])
                        stack[idx].output.append(GFMInline(id: ids.next(), kind: resolved, range: srcRange))
                    }

                case .emphasis, .strong, .strikethrough:
                    if stack[idx].depth >= Self.maxInlineDepth {
                        flattenSubtree(
                            from: node, startInLink: stack[idx].inLink, into: &stack[idx],
                            ids: &ids, onTentativeFootnote: onTentativeFootnote
                        )
                    } else {
                        flushPendingText(in: &stack[idx])
                        stack.append(MaterializeFrame(
                            parent: node, nextChild: node.firstChild,
                            inLink: stack[idx].inLink, inImage: stack[idx].inImage,
                            depth: stack[idx].depth + 1
                        ))
                    }

                case .link:
                    if stack[idx].depth >= Self.maxInlineDepth {
                        flattenSubtree(
                            from: node, startInLink: true, into: &stack[idx],
                            ids: &ids, onTentativeFootnote: onTentativeFootnote
                        )
                    } else {
                        flushPendingText(in: &stack[idx])
                        stack.append(MaterializeFrame(
                            parent: node, nextChild: node.firstChild,
                            inLink: true, inImage: stack[idx].inImage,
                            depth: stack[idx].depth + 1
                        ))
                    }

                case .image:
                    if stack[idx].depth >= Self.maxInlineDepth {
                        flattenSubtree(
                            from: node, startInLink: stack[idx].inLink, into: &stack[idx],
                            ids: &ids, onTentativeFootnote: onTentativeFootnote
                        )
                    } else {
                        flushPendingText(in: &stack[idx])
                        stack.append(MaterializeFrame(
                            parent: node, nextChild: node.firstChild,
                            inLink: stack[idx].inLink, inImage: true,
                            depth: stack[idx].depth + 1
                        ))
                    }

                case .root:
                    break
                }
            } else {
                flushPendingText(in: &stack[idx])
                let completed = stack.removeLast()
                if stack.isEmpty {
                    return completed.output
                }
                let pIdx = stack.count - 1
                let node = completed.parent
                let ch = completed.output
                let r = node.overrideSourceRange ?? spans.sourceRange(for: node.bufferRange)
                switch node.kind {
                case .emphasis:
                    stack[pIdx].output.append(GFMInline(id: ids.next(), kind: .emphasis(ch), range: r))
                case .strong:
                    stack[pIdx].output.append(GFMInline(id: ids.next(), kind: .strong(ch), range: r))
                case .strikethrough:
                    stack[pIdx].output.append(GFMInline(id: ids.next(), kind: .strikethrough(ch), range: r))
                case let .link(dest, title):
                    stack[pIdx].output.append(GFMInline(
                        id: ids.next(), kind: .link(destination: dest, title: title, children: ch), range: r
                    ))
                case let .image(dest, title, syntax):
                    stack[pIdx].output.append(GFMInline(
                        id: ids.next(), kind: .image(destination: dest, title: title, children: ch, syntax: syntax), range: r
                    ))
                default:
                    break
                }
            }
        }
        return []
    }

    private func flattenSubtree(
        from container: DraftNode,
        startInLink: Bool,
        into frame: inout MaterializeFrame,
        ids: inout GFMIDGenerator,
        onTentativeFootnote: (String) -> GFMInline.Kind
    ) {
        func flushFlat(inLink: Bool) {
            guard let segment = frame.pendingText else { return }
            frame.pendingText = nil
            if options.contains(.autolink) && !inLink {
                frame.output.append(contentsOf: GFMAutolink.process(
                    segment: segment, allowURLAndWWW: false, ids: &ids
                ))
            } else {
                let range = segment.sourceRange(forDecodedSlice: 0..<segment.bytes.count)
                frame.output.append(GFMInline(
                    id: ids.next(),
                    kind: .text(GFMUnicode.decodeTextReplacingNUL(segment.bytes[...])),
                    range: range
                ))
            }
        }

        func appendSeg(_ seg: GFMAutolink.Segment) {
            guard !seg.bytes.isEmpty else { return }
            if frame.pendingText != nil {
                frame.pendingText!.bytes.append(contentsOf: seg.bytes)
                frame.pendingText!.parts.append(contentsOf: seg.parts)
            } else {
                frame.pendingText = seg
            }
        }

        var work: [(next: DraftNode?, inLink: Bool)] = [(container.firstChild, startInLink)]
        while !work.isEmpty {
            let top = work.count - 1
            guard let node = work[top].next else {
                let closingInLink = work.removeLast().inLink
                flushFlat(inLink: closingInLink)
                continue
            }
            work[top].next = node.next
            let curInLink = work[top].inLink
            switch node.kind {
            case let .text(seg):
                appendSeg(seg)
            case .softBreak:
                flushFlat(inLink: curInLink)
                frame.output.append(GFMInline(
                    id: ids.next(), kind: .softBreak,
                    range: node.overrideSourceRange ?? spans.sourceRange(for: node.bufferRange)
                ))
            case .lineBreak:
                flushFlat(inLink: curInLink)
                frame.output.append(GFMInline(
                    id: ids.next(), kind: .lineBreak,
                    range: node.overrideSourceRange ?? spans.sourceRange(for: node.bufferRange)
                ))
            case let .code(code):
                flushFlat(inLink: curInLink)
                frame.output.append(GFMInline(
                    id: ids.next(), kind: .code(code),
                    range: node.overrideSourceRange ?? spans.sourceRange(for: node.bufferRange)
                ))
            case let .htmlInline(html):
                flushFlat(inLink: curInLink)
                frame.output.append(GFMInline(
                    id: ids.next(), kind: .htmlInline(html),
                    range: node.overrideSourceRange ?? spans.sourceRange(for: node.bufferRange)
                ))
            case let .tentativeFootnoteReference(rawLabel):
                let resolved = onTentativeFootnote(rawLabel)
                let srcRange = node.overrideSourceRange ?? spans.sourceRange(for: node.bufferRange)
                if case let .text(literalText) = resolved {
                    let raw = Array(literalText.utf8)
                    appendSeg(GFMAutolink.Segment(bytes: raw, parts: [(raw.count, srcRange)]))
                } else {
                    flushFlat(inLink: curInLink)
                    frame.output.append(GFMInline(id: ids.next(), kind: resolved, range: srcRange))
                }
            case .link:
                flushFlat(inLink: curInLink)
                work.append((node.firstChild, true))
            case .emphasis, .strong, .strikethrough, .image:
                work.append((node.firstChild, curInLink))
            case .root:
                break
            }
        }
    }

    /// Iteratively breaks double-linked lists and trees so ARC never overflows small worker stacks.
    private func tearDown() {
        openActiveLinkCount = 0
        while let b = bracketTop {
            let prev = b.previous
            b.previous = nil
            bracketTop = prev
        }
        delimiterTail = nil
        while let d = delimiterHead {
            let next = d.next
            d.prev = nil
            d.next = nil
            delimiterHead = next
        }
        var clearStack: [DraftNode] = [rootNode]
        while let node = clearStack.popLast() {
            var child = node.firstChild
            while let cur = child {
                let next = cur.next
                cur.prev = nil
                cur.next = nil
                clearStack.append(cur)
                child = next
            }
            node.firstChild = nil
            node.lastChild = nil
        }
    }
}
