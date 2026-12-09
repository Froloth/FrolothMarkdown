import Foundation

struct GFMLinkReference: Sendable {
    let destination: String
    let title: String?
}

struct GFMBlockParseResult {
    let root: GFMBlockParser.MutableBlock
    let references: [String: GFMLinkReference]
    let footnoteDefinitions: [String: GFMBlockParser.MutableBlock]
    let footnoteOrder: [String]
}

final class GFMBlockParser {
    struct LeafBuffer {
        var bytes: [UInt8] = []
        var spans = GFMSourceSpans()

        var isEmpty: Bool { bytes.isEmpty }

        mutating func append(
            slice: ArraySlice<UInt8>, sourceRange: Range<Int>, isOneToOne: Bool
        ) {
            let start = bytes.count
            bytes.append(contentsOf: slice)
            spans.append(bufferRange: start..<bytes.count, sourceRange: sourceRange, isOneToOne: isOneToOne)
        }

        mutating func appendLineBreak(sourceOffset: Int) {
            let start = bytes.count
            bytes.append(0x0A)
            spans.append(bufferRange: start..<(start + 1), sourceRange: sourceOffset..<sourceOffset, isOneToOne: false)
        }

        /// Returns a sub-slice of this buffer with source spans adjusted to match.
        func sliced(_ range: Range<Int>) -> LeafBuffer {
            let loBound = max(0, range.lowerBound)
            let hiBound = min(bytes.count, range.upperBound)
            guard loBound < hiBound else { return LeafBuffer() }
            var out = LeafBuffer()
            out.bytes = Array(bytes[loBound..<hiBound])
            for span in spans.spans {
                if span.bufferRange.upperBound <= loBound || span.bufferRange.lowerBound >= hiBound {
                    continue
                }
                let lo = max(span.bufferRange.lowerBound, loBound)
                let hi = min(span.bufferRange.upperBound, hiBound)
                let newBuf = (lo - loBound)..<(hi - loBound)
                if span.isOneToOne {
                    let loDelta = lo - span.bufferRange.lowerBound
                    let hiDelta = span.bufferRange.upperBound - hi
                    let newSrc = (span.sourceRange.lowerBound + loDelta)..<(span.sourceRange.upperBound - hiDelta)
                    out.spans.append(bufferRange: newBuf, sourceRange: newSrc, isOneToOne: true)
                } else {
                    out.spans.append(bufferRange: newBuf, sourceRange: span.sourceRange, isOneToOne: false)
                }
            }
            return out
        }

        /// Drops `count` bytes from the start of `bytes` and shifts `spans` accordingly.
        mutating func dropFirst(_ count: Int) {
            guard count > 0 else { return }
            if count >= bytes.count {
                bytes.removeAll()
                spans = GFMSourceSpans()
                return
            }
            self = sliced(count..<bytes.count)
        }

        /// Strips trailing ASCII spaces and tabs and updates source spans accordingly.
        mutating func trimTrailingSpacesAndTabs() {
            var end = bytes.count
            while end > 0 && GFMUnicode.isSpaceOrTab(bytes[end - 1]) {
                end -= 1
            }
            if end < bytes.count {
                self = sliced(0..<end)
            }
        }
    }

    enum MutableKind {
        case document
        case blockQuote
        case list(isOrdered: Bool, start: Int, delimiter: UInt8)
        case listItem(
            markerOffset: Int, padding: Int, taskState: GFMListItem.TaskState?,
            isBullet: Bool, delimiter: UInt8, start: Int
        )
        case paragraph
        case heading(level: Int)
        case indentedCodeBlock
        case fencedCodeBlock(character: UInt8, length: Int, indent: Int, info: String?, closed: Bool)
        case htmlBlock(type: Int)
        case thematicBreak
        case table(alignments: [GFMTableAlignment], autocompletedCells: Int)
        case footnoteDefinition(label: String)
    }

    struct RawTableCell {
        var buffer: LeafBuffer
        let range: Range<Int>
    }

    struct RawTableRow {
        let isHeader: Bool
        let cells: [RawTableCell]
        let range: Range<Int>
    }

    final class MutableBlock {
        var kind: MutableKind
        var children: [MutableBlock] = []
        weak var parent: MutableBlock?
        var buffer = LeafBuffer()
        var startOffset: Int
        var endOffset: Int
        let startLine: Int
        var lastLineBlank = false
        var lastLineChecked = false
        var open = true
        var lineCount = 0
        var tableRows: [RawTableRow] = []
        var htmlLineRanges: [Range<Int>] = []

        init(kind: MutableKind, startOffset: Int, endOffset: Int, startLine: Int = 0) {
            self.kind = kind
            self.startOffset = startOffset
            self.endOffset = endOffset
            self.startLine = startLine
        }

        var acceptsLines: Bool {
            switch kind {
            case .paragraph, .indentedCodeBlock, .fencedCodeBlock, .htmlBlock:
                return true
            default:
                return false
            }
        }

        var isParagraph: Bool {
            if case .paragraph = kind { return true }
            return false
        }
    }

    private struct LineCursor {
        let bytes: [UInt8]
        let lineStart: Int
        let lineEnd: Int
        var offset: Int
        var column: Int = 0
        var partiallyConsumedTab: Bool = false
        var remainingTabSpaces: Int = 0
        var firstNonspace: Int = 0
        var firstNonspaceColumn: Int = 0
        var indent: Int = 0
        var isBlank: Bool = false

        init(bytes: [UInt8], lineStart: Int, lineEnd: Int) {
            self.bytes = bytes
            self.lineStart = lineStart
            self.lineEnd = lineEnd
            self.offset = lineStart
            findNextNonspace()
        }

        mutating func findNextNonspace() {
            var chars = offset
            var col = column
            let consumedTab = partiallyConsumedTab
            if consumedTab {
                col += remainingTabSpaces
                chars += 1
            }
            while chars < lineEnd {
                let b = bytes[chars]
                if b == 0x20 {
                    chars += 1
                    col += 1
                } else if b == 0x09 {
                    chars += 1
                    col += 4 - (col % 4)
                } else {
                    break
                }
            }
            if consumedTab && chars == offset + 1 {
                firstNonspace = offset
            } else {
                firstNonspace = chars
            }
            firstNonspaceColumn = col
            indent = col - column
            isBlank = chars >= lineEnd
            _ = consumedTab
        }

        mutating func advanceOffset(_ count: Int, columns: Bool) {
            var remaining = count
            while remaining > 0 && offset < lineEnd {
                let b = bytes[offset]
                if b == 0x09 {
                    let spacesInTab = partiallyConsumedTab ? remainingTabSpaces : (4 - (column % 4))
                    let consume = columns ? min(remaining, spacesInTab) : 1
                    if columns && consume < spacesInTab {
                        partiallyConsumedTab = true
                        remainingTabSpaces = spacesInTab - consume
                        column += consume
                        remaining -= consume
                    } else {
                        partiallyConsumedTab = false
                        remainingTabSpaces = 0
                        column += spacesInTab
                        offset += 1
                        remaining -= consume
                    }
                } else {
                    partiallyConsumedTab = false
                    remainingTabSpaces = 0
                    offset += 1
                    column += 1
                    remaining -= 1
                }
            }
            findNextNonspace()
        }

        mutating func advanceNextNonspace() {
            if partiallyConsumedTab && firstNonspace == offset {
                // Keep partial tab state when nonspace was immediately after the partial tab?
                // Actually if firstNonspace == offset while partiallyConsumedTab, that only happens when trailing line is empty after tab.
            }
            partiallyConsumedTab = false
            remainingTabSpaces = 0
            offset = firstNonspace
            column = firstNonspaceColumn
            findNextNonspace()
        }

        func appendRemaining(to buffer: inout LeafBuffer) {
            if partiallyConsumedTab && remainingTabSpaces > 0 {
                let spaces = [UInt8](repeating: 0x20, count: remainingTabSpaces)
                buffer.append(slice: spaces[...], sourceRange: offset..<(offset + 1), isOneToOne: false)
                let next = offset + 1
                if next < lineEnd {
                    buffer.append(slice: bytes[next..<lineEnd], sourceRange: next..<lineEnd, isOneToOne: true)
                }
            } else if offset < lineEnd {
                buffer.append(slice: bytes[offset..<lineEnd], sourceRange: offset..<lineEnd, isOneToOne: true)
            }
        }
    }

    private let bytes: [UInt8]
    private let options: GFMOptions
    private let root: MutableBlock
    private var tip: MutableBlock
    private var references: [String: GFMLinkReference] = [:]
    private var footnoteDefinitions: [String: MutableBlock] = [:]
    private var footnoteOrder: [String] = []
    private var currentLine = 0

    private static let maxListDepth = 40
    private static let maxAutocompletedTableCells = 0x80000

    private init(bytes: [UInt8], options: GFMOptions) {
        self.bytes = bytes
        self.options = options
        self.root = MutableBlock(kind: .document, startOffset: 0, endOffset: bytes.count, startLine: 0)
        self.tip = self.root
    }

    static func parse(bytes: [UInt8], options: GFMOptions) -> GFMBlockParseResult {
        let parser = GFMBlockParser(bytes: bytes, options: options)
        parser.parseLines()
        return parser.finish()
    }

    private func parseLines() {
        var pos = 0
        let count = bytes.count
        while pos < count {
            currentLine += 1
            let lineStart = pos
            while pos < count && bytes[pos] != 0x0A && bytes[pos] != 0x0D {
                pos += 1
            }
            let lineEnd = pos
            if pos < count {
                if bytes[pos] == 0x0D && pos + 1 < count && bytes[pos + 1] == 0x0A {
                    pos += 2
                } else {
                    pos += 1
                }
            }
            incorporateLine(lineStart: lineStart, lineEnd: lineEnd)
        }
    }

    private func incorporateLine(lineStart: Int, lineEnd: Int) {
        var cursor = LineCursor(bytes: bytes, lineStart: lineStart, lineEnd: lineEnd)
        var container = root
        var allMatched = true
        let oldTip = tip

        // Phase 1: match open containers from root downward.
        while let lastChild = container.children.last, lastChild.open {
            container = lastChild
            cursor.findNextNonspace()

            switch container.kind {
            case .blockQuote:
                if cursor.indent <= 3 && cursor.firstNonspace < lineEnd
                    && bytes[cursor.firstNonspace] == UInt8(ascii: ">") {
                    cursor.advanceNextNonspace()
                    cursor.advanceOffset(1, columns: false)
                    if cursor.offset < lineEnd && GFMUnicode.isSpaceOrTab(bytes[cursor.offset]) {
                        cursor.advanceOffset(1, columns: true)
                    }
                } else {
                    allMatched = false
                }

            case let .listItem(markerOffset, padding, _, _, _, _):
                if cursor.indent >= markerOffset + padding {
                    cursor.advanceOffset(markerOffset + padding, columns: true)
                } else if cursor.isBlank && !container.children.isEmpty {
                    cursor.advanceNextNonspace()
                } else {
                    allMatched = false
                }

            case .footnoteDefinition:
                if cursor.indent >= 4 {
                    cursor.advanceOffset(4, columns: true)
                } else if cursor.isBlank {
                    cursor.advanceNextNonspace()
                } else {
                    allMatched = false
                }

            case .indentedCodeBlock:
                if cursor.indent >= 4 {
                    cursor.advanceOffset(4, columns: true)
                } else if cursor.isBlank {
                    cursor.advanceNextNonspace()
                } else {
                    allMatched = false
                }

            case .heading, .thematicBreak:
                allMatched = false

            case .fencedCodeBlock:
                break

            case let .htmlBlock(type):
                if (type == 6 || type == 7) && cursor.isBlank {
                    allMatched = false
                }

            case .paragraph, .table:
                if cursor.isBlank {
                    allMatched = false
                }

            case .document, .list:
                break
            }

            if !allMatched {
                container = container.parent ?? root
                break
            }
        }

        let lastMatchedContainer = container
        var maybeLazy = tip.isParagraph && (tip !== lastMatchedContainer)
        var allClosed = false

        func closeUnmatchedBlocks() {
            guard !allClosed else { return }
            allClosed = true
            while tip !== lastMatchedContainer {
                let closing = tip
                finalize(closing)
                tip = closing.parent ?? root
            }
        }

        // If the matched container is an open fenced code block, check closing fence directly.
        if allMatched, case let .fencedCodeBlock(ch, fenceLen, fenceIndent, info, _) = container.kind {
            if !cursor.isBlank && cursor.indent <= 3
                && GFMScanners.scanCodeFenceClose(
                    in: bytes, from: cursor.firstNonspace, end: lineEnd, character: ch, minLength: fenceLen
                ) {
                container.kind = .fencedCodeBlock(
                    character: ch, length: fenceLen, indent: fenceIndent, info: info, closed: true
                )
                container.endOffset = lineEnd
                finalize(container)
                tip = container.parent ?? root
                return
            } else {
                let strip = min(fenceIndent, cursor.indent)
                if strip > 0 {
                    cursor.advanceOffset(strip, columns: true)
                }
                addLine(to: container, cursor: cursor, lineEnd: lineEnd)
                return
            }
        }

        // Phase 2: open new blocks (also runs once when container is a paragraph, to handle interruptions).
        var depth = containerDepth(container)

        while container.isParagraph || !container.acceptsLines {
            cursor.findNextNonspace()
            let indented = cursor.indent >= 4

            // Table continuation.
            if case .table = container.kind {
                if !indented && !cursor.isBlank && !isTableInterrupted(cursor: &cursor, lineEnd: lineEnd) {
                    appendTableRow(to: container, cursor: cursor, lineEnd: lineEnd)
                    return
                } else {
                    closeUnmatchedBlocks()
                    finalize(container)
                    container = container.parent ?? root
                    tip = container
                    maybeLazy = false
                    continue
                }
            }

            if indented {
                if !cursor.isBlank && !maybeLazy && !container.isParagraph {
                    closeUnmatchedBlocks()
                    cursor.advanceOffset(4, columns: true)
                    let code = MutableBlock(
                        kind: .indentedCodeBlock, startOffset: cursor.offset, endOffset: lineEnd, startLine: currentLine
                    )
                    container = addChild(code, to: container)
                    container = code
                    tip = code
                }
                break
            }

            if cursor.isBlank {
                break
            }

            let first = bytes[cursor.firstNonspace]

            // Blockquote
            if first == UInt8(ascii: ">"), depth < Self.maxListDepth {
                closeUnmatchedBlocks()
                maybeLazy = false
                let quoteStart = cursor.firstNonspace
                cursor.advanceNextNonspace()
                cursor.advanceOffset(1, columns: false)
                if cursor.offset < lineEnd && GFMUnicode.isSpaceOrTab(bytes[cursor.offset]) {
                    cursor.advanceOffset(1, columns: true)
                }
                let quote = MutableBlock(
                    kind: .blockQuote, startOffset: quoteStart, endOffset: lineEnd, startLine: currentLine
                )
                _ = addChild(quote, to: container)
                container = quote
                tip = quote
                depth += 1
                continue
            }

            // ATX Heading
            if first == UInt8(ascii: "#"),
               let atx = GFMScanners.scanATXHeading(in: bytes, from: cursor.firstNonspace, end: lineEnd) {
                closeUnmatchedBlocks()
                let heading = MutableBlock(
                    kind: .heading(level: atx.level),
                    startOffset: cursor.firstNonspace, endOffset: lineEnd, startLine: currentLine
                )
                if !atx.contentRange.isEmpty {
                    heading.buffer.append(
                        slice: bytes[atx.contentRange], sourceRange: atx.contentRange, isOneToOne: true
                    )
                }
                let parentContainer = addChild(heading, to: container)
                finalize(heading)
                tip = parentContainer
                return
            }

            // Fenced code block
            if (first == UInt8(ascii: "`") || first == UInt8(ascii: "~")),
               let fence = GFMScanners.scanCodeFenceOpen(in: bytes, from: cursor.firstNonspace, end: lineEnd) {
                closeUnmatchedBlocks()
                let code = MutableBlock(
                    kind: .fencedCodeBlock(
                        character: fence.character, length: fence.length,
                        indent: cursor.indent, info: fence.info, closed: false
                    ),
                    startOffset: cursor.firstNonspace, endOffset: lineEnd, startLine: currentLine
                )
                _ = addChild(code, to: container)
                tip = code
                return
            }

            // HTML block 1..7
            if first == UInt8(ascii: "<") {
                let allowType7 = !container.isParagraph
                if let htmlType = GFMScanners.scanHTMLBlockStart(
                    in: bytes, from: cursor.firstNonspace, end: lineEnd, canInterruptParagraph: allowType7
                ) {
                    closeUnmatchedBlocks()
                    let html = MutableBlock(
                        kind: .htmlBlock(type: htmlType),
                        startOffset: cursor.offset, endOffset: lineEnd, startLine: currentLine
                    )
                    _ = addChild(html, to: container)
                    container = html
                    tip = html
                    break
                }
            }

            // Setext heading underline (cannot be lazy continuation!).
            if (first == UInt8(ascii: "=") || first == UInt8(ascii: "-")),
               allMatched, container.isParagraph,
               let level = GFMScanners.scanSetextHeadingUnderline(in: bytes, from: cursor.firstNonspace, end: lineEnd) {
                consumeLinkReferenceDefinitions(in: container)
                container.buffer.trimTrailingSpacesAndTabs()
                if !container.buffer.isEmpty {
                    closeUnmatchedBlocks()
                    container.kind = .heading(level: level)
                    container.endOffset = lineEnd
                    finalize(container)
                    tip = container.parent ?? root
                    return
                }
            }

            // Thematic break
            if (first == UInt8(ascii: "*") || first == UInt8(ascii: "-") || first == UInt8(ascii: "_")),
               GFMScanners.scanThematicBreak(in: bytes, from: cursor.firstNonspace, end: lineEnd) {
                closeUnmatchedBlocks()
                let rule = MutableBlock(
                    kind: .thematicBreak, startOffset: cursor.firstNonspace, endOffset: lineEnd, startLine: currentLine
                )
                let parentContainer = addChild(rule, to: container)
                finalize(rule)
                tip = parentContainer
                return
            }

            // GFM Table delimiter row (cannot be lazy continuation).
            if options.contains(.table),
               allMatched, container.isParagraph,
               let alignments = GFMScanners.parseTableDelimiterRow(in: bytes, start: cursor.firstNonspace, end: lineEnd) {
                consumeLinkReferenceDefinitions(in: container)
                if !container.buffer.isEmpty {
                    if let lastNL = container.buffer.bytes.lastIndex(of: 0x0A) {
                        let prefixBuf = container.buffer.sliced(0..<lastNL)
                        let headerBuf = container.buffer.sliced((lastNL + 1)..<container.buffer.bytes.count)
                        let headerRange = headerBuf.spans.sourceOffset(for: 0, isEnd: false)
                            ..< headerBuf.spans.sourceOffset(for: headerBuf.bytes.count, isEnd: true)
                        if !headerBuf.isEmpty,
                           let headerRow = makeTableHeaderRow(
                               from: headerBuf, expectedColumns: alignments.count, range: headerRange
                           ) {
                            closeUnmatchedBlocks()
                            if !prefixBuf.isEmpty {
                                container.buffer = prefixBuf
                                container.buffer.trimTrailingSpacesAndTabs()
                                if !container.buffer.isEmpty {
                                    container.startOffset = container.buffer.spans.sourceOffset(for: 0, isEnd: false)
                                    container.endOffset = container.buffer.spans.sourceOffset(
                                        for: container.buffer.bytes.count, isEnd: true
                                    )
                                    container.open = false
                                    let tableBlock = MutableBlock(
                                        kind: .table(alignments: alignments, autocompletedCells: 0),
                                        startOffset: headerRange.lowerBound,
                                        endOffset: lineEnd,
                                        startLine: max(container.startLine, currentLine - 1)
                                    )
                                    tableBlock.tableRows = [headerRow]
                                    _ = addChild(tableBlock, to: container.parent ?? root)
                                    tip = tableBlock
                                    return
                                }
                            }
                            container.tableRows = [headerRow]
                            container.kind = .table(alignments: alignments, autocompletedCells: 0)
                            container.buffer = LeafBuffer()
                            container.startOffset = headerRange.lowerBound
                            container.endOffset = lineEnd
                            return
                        }
                    } else if let headerRow = makeTableHeaderRow(
                        from: container.buffer, expectedColumns: alignments.count,
                        range: container.startOffset..<container.endOffset
                    ) {
                        closeUnmatchedBlocks()
                        container.tableRows = [headerRow]
                        container.kind = .table(alignments: alignments, autocompletedCells: 0)
                        container.buffer = LeafBuffer()
                        container.endOffset = lineEnd
                        return
                    }
                }
            }

            // Footnote definition
            if options.contains(.footnotes),
               first == UInt8(ascii: "["), depth < Self.maxListDepth,
               let fn = GFMScanners.scanFootnoteDefinition(in: bytes, from: cursor.firstNonspace, end: lineEnd) {
                closeUnmatchedBlocks()
                maybeLazy = false
                let fnStart = cursor.firstNonspace
                cursor.advanceNextNonspace()
                cursor.advanceOffset(fn.contentStart - fnStart, columns: false)
                let fnBlock = MutableBlock(
                    kind: .footnoteDefinition(label: fn.label),
                    startOffset: fnStart, endOffset: lineEnd, startLine: currentLine
                )
                _ = addChild(fnBlock, to: container)
                container = fnBlock
                tip = fnBlock
                depth += 1
                continue
            }

            // List marker
            let interruptsParagraph = container.isParagraph
            if depth < Self.maxListDepth,
               let marker = GFMScanners.scanListMarker(
                   in: bytes, from: cursor.firstNonspace, end: lineEnd,
                   startColumn: cursor.firstNonspaceColumn, interruptsParagraph: interruptsParagraph
               ) {
                closeUnmatchedBlocks()
                maybeLazy = false
                let markerOffset = cursor.indent
                let itemStart = cursor.firstNonspace
                cursor.advanceNextNonspace()
                cursor.advanceOffset(marker.padding, columns: true)

                var taskState: GFMListItem.TaskState?
                if options.contains(.tasklist) && !marker.isBlankAfterMarker {
                    if let state = GFMScanners.scanTaskListMarker(in: bytes, from: cursor.firstNonspace, end: lineEnd) {
                        taskState = state
                        cursor.advanceNextNonspace()
                        cursor.advanceOffset(3, columns: false)
                    }
                }

                // If container was a paragraph (or couldn't hold a list directly), resolve list container on its parent.
                var listHost = container
                while !canContainListOrBlock(listHost) {
                    finalize(listHost)
                    listHost = listHost.parent ?? root
                }

                let needNewList: Bool
                if case let .list(ord, _, delim) = listHost.kind {
                    needNewList = (ord != marker.isOrdered || delim != marker.delimiter)
                } else {
                    needNewList = true
                }
                if needNewList {
                    let list = MutableBlock(
                        kind: .list(isOrdered: marker.isOrdered, start: marker.start, delimiter: marker.delimiter),
                        startOffset: itemStart, endOffset: lineEnd, startLine: currentLine
                    )
                    _ = addChild(list, to: listHost)
                    container = list
                } else {
                    container = listHost
                }

                let item = MutableBlock(
                    kind: .listItem(
                        markerOffset: markerOffset, padding: marker.padding,
                        taskState: taskState, isBullet: !marker.isOrdered,
                        delimiter: marker.delimiter, start: marker.start
                    ),
                    startOffset: itemStart, endOffset: lineEnd, startLine: currentLine
                )
                _ = addChild(item, to: container)
                container = item
                tip = item
                depth += 1
                continue
            }

            break
        }

        // Phase 3: consume remainder of line.
        cursor.findNextNonspace()
        if cursor.isBlank, let lastChild = container.children.last {
            lastChild.lastLineBlank = true
        }

        let isFencedCode: Bool = if case .fencedCodeBlock = container.kind { true } else { false }
        let isEmptyListItemFirstLine: Bool = if case .listItem = container.kind {
            container.children.isEmpty && container.startLine == currentLine
        } else {
            false
        }
        let isNonBlankContainerType: Bool = switch container.kind {
        case .blockQuote, .heading, .thematicBreak: true
        default: false
        }
        let containerBlank = cursor.isBlank && !isNonBlankContainerType && !isFencedCode && !isEmptyListItemFirstLine
        container.lastLineBlank = containerBlank

        var ancestor = container.parent
        while let anc = ancestor {
            anc.lastLineBlank = false
            ancestor = anc.parent
        }

        if !allClosed && oldTip !== lastMatchedContainer && container === lastMatchedContainer && !cursor.isBlank && oldTip.isParagraph {
            // Lazy continuation.
            addLine(to: oldTip, cursor: cursor, lineEnd: lineEnd)
        } else {
            closeUnmatchedBlocks()
            if container.acceptsLines {
                addLine(to: container, cursor: cursor, lineEnd: lineEnd)
            } else if !cursor.isBlank {
                cursor.advanceNextNonspace()
                let p = MutableBlock(
                    kind: .paragraph, startOffset: cursor.offset, endOffset: lineEnd, startLine: currentLine
                )
                _ = addChild(p, to: container)
                tip = p
                addLine(to: p, cursor: cursor, lineEnd: lineEnd)
            }
        }
    }

    private func isTableInterrupted(cursor: inout LineCursor, lineEnd: Int) -> Bool {
        guard cursor.firstNonspace < lineEnd else { return false }
        if cursor.indent >= 4 { return false }
        let first = bytes[cursor.firstNonspace]
        if first == UInt8(ascii: ">") { return true }
        if first == UInt8(ascii: "#"),
           GFMScanners.scanATXHeading(in: bytes, from: cursor.firstNonspace, end: lineEnd) != nil {
            return true
        }
        if (first == UInt8(ascii: "`") || first == UInt8(ascii: "~")),
           GFMScanners.scanCodeFenceOpen(in: bytes, from: cursor.firstNonspace, end: lineEnd) != nil {
            return true
        }
        if (first == UInt8(ascii: "*") || first == UInt8(ascii: "-") || first == UInt8(ascii: "_")),
           GFMScanners.scanThematicBreak(in: bytes, from: cursor.firstNonspace, end: lineEnd) {
            return true
        }
        if first == UInt8(ascii: "<"),
           let t = GFMScanners.scanHTMLBlockStart(
               in: bytes, from: cursor.firstNonspace, end: lineEnd, canInterruptParagraph: false
           ),
           t <= 6 {
            return true
        }
        if options.contains(.footnotes), first == UInt8(ascii: "["),
           GFMScanners.scanFootnoteDefinition(in: bytes, from: cursor.firstNonspace, end: lineEnd) != nil {
            return true
        }
        if GFMScanners.scanListMarker(
            in: bytes, from: cursor.firstNonspace, end: lineEnd,
            startColumn: cursor.firstNonspaceColumn, interruptsParagraph: true
        ) != nil {
            return true
        }
        return false
    }

    private func addLine(to block: MutableBlock, cursor: LineCursor, lineEnd: Int) {
        var cur = cursor
        switch block.kind {
        case .paragraph:
            if block.lineCount > 0 {
                block.buffer.appendLineBreak(sourceOffset: block.endOffset)
            }
            cur.advanceNextNonspace()
            if block.lineCount == 0 {
                block.startOffset = cur.offset
            }
            cur.appendRemaining(to: &block.buffer)
            block.lineCount += 1
            block.endOffset = lineEnd

        case .indentedCodeBlock:
            if block.lineCount > 0 {
                block.buffer.appendLineBreak(sourceOffset: block.endOffset)
            }
            cur.appendRemaining(to: &block.buffer)
            block.lineCount += 1
            if !cur.isBlank {
                block.endOffset = lineEnd
            }

        case let .fencedCodeBlock(ch, len, indent, info, closed):
            cur.appendRemaining(to: &block.buffer)
            block.buffer.appendLineBreak(sourceOffset: lineEnd)
            block.lineCount += 1
            block.endOffset = lineEnd
            block.kind = .fencedCodeBlock(character: ch, length: len, indent: indent, info: info, closed: closed)

        case let .htmlBlock(type):
            if block.lineCount > 0 {
                block.buffer.appendLineBreak(sourceOffset: block.endOffset)
            }
            let contentStart = cur.offset
            cur.appendRemaining(to: &block.buffer)
            block.htmlLineRanges.append(contentStart..<lineEnd)
            block.lineCount += 1
            block.endOffset = lineEnd
            if type >= 1 && type <= 5,
               GFMScanners.matchesHTMLBlockEnd(type: type, in: bytes, from: contentStart, end: lineEnd) {
                finalize(block)
                tip = block.parent ?? root
            }

        default:
            break
        }
    }

    private func containerDepth(_ block: MutableBlock) -> Int {
        var d = 0
        var c: MutableBlock? = block
        while let cur = c {
            switch cur.kind {
            case .listItem, .blockQuote, .footnoteDefinition: d += 1
            default: break
            }
            c = cur.parent
        }
        return d
    }

    @discardableResult
    private func addChild(_ child: MutableBlock, to parent: MutableBlock) -> MutableBlock {
        var currentParent = parent
        if !canContain(parent: currentParent, child: child) {
            while !canContain(parent: currentParent, child: child) {
                finalize(currentParent)
                guard let next = currentParent.parent else { break }
                currentParent = next
            }
        }
        while let last = currentParent.children.last, last.open {
            finalize(last)
        }
        child.parent = currentParent
        currentParent.children.append(child)
        return currentParent
    }

    private func canContainListOrBlock(_ block: MutableBlock) -> Bool {
        switch block.kind {
        case .document, .blockQuote, .listItem, .list, .footnoteDefinition:
            return true
        default:
            return false
        }
    }

    private func canContain(parent: MutableBlock, child: MutableBlock) -> Bool {
        switch parent.kind {
        case .list:
            if case .listItem = child.kind { return true }
            return false
        case .document, .blockQuote, .listItem, .footnoteDefinition:
            if case .listItem = child.kind { return false }
            return true
        default:
            return false
        }
    }

    private func finalize(_ block: MutableBlock) {
        guard block.open else { return }
        block.open = false

        switch block.kind {
        case .paragraph:
            consumeLinkReferenceDefinitions(in: block)
            block.buffer.trimTrailingSpacesAndTabs()
            if block.buffer.isEmpty {
                if let parent = block.parent, let idx = parent.children.firstIndex(where: { $0 === block }) {
                    parent.children.remove(at: idx)
                }
            }

        case .indentedCodeBlock:
            trimTrailingBlankLines(&block.buffer)

        case let .footnoteDefinition(label):
            if let norm = GFMUnicode.normalizeReferenceLabel(label), footnoteDefinitions[norm] == nil {
                footnoteDefinitions[norm] = block
                footnoteOrder.append(norm)
            }
            if let last = block.children.last {
                block.endOffset = max(block.endOffset, last.endOffset)
            }

        case .blockQuote, .listItem, .list:
            if let last = block.children.last {
                block.endOffset = max(block.startOffset, last.endOffset)
            }

        default:
            break
        }
    }

    private func trimTrailingBlankLines(_ buffer: inout LeafBuffer) {
        var end = buffer.bytes.count
        while end > 0 {
            var lineStart = end
            while lineStart > 0 && buffer.bytes[lineStart - 1] != 0x0A {
                lineStart -= 1
            }
            let isOnlySpaces = buffer.bytes[lineStart..<end].allSatisfy { GFMUnicode.isSpaceOrTab($0) }
            if isOnlySpaces {
                end = lineStart > 0 ? lineStart - 1 : 0
            } else {
                break
            }
        }
        if end < buffer.bytes.count {
            buffer.bytes.removeSubrange(end..<buffer.bytes.count)
        }
    }

    func computeListTightness(_ list: MutableBlock) -> Bool {
        for (idx, item) in list.children.enumerated() {
            if item.lastLineBlank && idx + 1 < list.children.count {
                return false
            }
            for (cIdx, subitem) in item.children.enumerated() {
                if (idx + 1 < list.children.count || cIdx + 1 < item.children.count) && endsWithBlankLine(subitem) {
                    return false
                }
            }
        }
        return true
    }

    private func endsWithBlankLine(_ node: MutableBlock) -> Bool {
        if node.lastLineChecked {
            return node.lastLineBlank
        }
        switch node.kind {
        case .list, .listItem:
            if let last = node.children.last {
                node.lastLineChecked = true
                return endsWithBlankLine(last)
            }
        default:
            break
        }
        node.lastLineChecked = true
        return node.lastLineBlank
    }

    // MARK: - Table Construction

    private func makeTableHeaderRow(
        from buffer: LeafBuffer, expectedColumns: Int, range: Range<Int>
    ) -> RawTableRow? {
        let split = GFMScanners.splitTableRowCells(in: buffer.bytes, start: 0, end: buffer.bytes.count)
        guard split.cells.count == expectedColumns else { return nil }
        let cells = split.cells.map { cellBufRange in
            let srcRange = buffer.spans.sourceRange(for: cellBufRange)
            return makeUnescapedCellBuffer(from: buffer, subRange: cellBufRange, range: srcRange)
        }
        return RawTableRow(isHeader: true, cells: cells, range: range)
    }

    private func appendTableRow(to table: MutableBlock, cursor: LineCursor, lineEnd: Int) {
        guard case let .table(alignments, existingAuto) = table.kind else { return }
        var autocompleted = existingAuto
        let rowStart = cursor.offset
        var rowBuf = LeafBuffer()
        cursor.appendRemaining(to: &rowBuf)
        let split = GFMScanners.splitTableRowCells(in: rowBuf.bytes, start: 0, end: rowBuf.bytes.count)
        let expected = alignments.count
        var cells: [RawTableCell] = []
        let takeCount = min(split.cells.count, expected)
        for i in 0..<takeCount {
            let cellBufRange = split.cells[i]
            let srcRange = rowBuf.spans.sourceRange(for: cellBufRange)
            cells.append(makeUnescapedCellBuffer(from: rowBuf, subRange: cellBufRange, range: srcRange))
        }
        if takeCount < expected {
            let needed = expected - takeCount
            if autocompleted + needed <= Self.maxAutocompletedTableCells {
                autocompleted += needed
                for _ in takeCount..<expected {
                    cells.append(RawTableCell(buffer: LeafBuffer(), range: lineEnd..<lineEnd))
                }
            }
        }
        table.tableRows.append(RawTableRow(isHeader: false, cells: cells, range: rowStart..<lineEnd))
        table.kind = .table(alignments: alignments, autocompletedCells: autocompleted)
        table.endOffset = lineEnd
    }

    private func makeUnescapedCellBuffer(
        from parent: LeafBuffer, subRange: Range<Int>, range: Range<Int>
    ) -> RawTableCell {
        var cellBuf = LeafBuffer()
        var i = subRange.lowerBound
        while i < subRange.upperBound {
            if parent.bytes[i] == UInt8(ascii: "\\"),
               i + 1 < subRange.upperBound,
               parent.bytes[i + 1] == UInt8(ascii: "|") {
                let pipeSrc = parent.spans.sourceRange(for: (i + 1)..<(i + 2))
                cellBuf.append(slice: [UInt8(ascii: "|")][...], sourceRange: pipeSrc, isOneToOne: true)
                i += 2
            } else {
                let segStart = i
                i += 1
                while i < subRange.upperBound {
                    if parent.bytes[i] == UInt8(ascii: "\\"),
                       i + 1 < subRange.upperBound,
                       parent.bytes[i + 1] == UInt8(ascii: "|") {
                        break
                    }
                    i += 1
                }
                let src = parent.spans.sourceRange(for: segStart..<i)
                let oneToOne = (i - segStart) == src.count
                cellBuf.append(slice: parent.bytes[segStart..<i], sourceRange: src, isOneToOne: oneToOne)
            }
        }
        return RawTableCell(buffer: cellBuf, range: range)
    }

    // MARK: - Link Reference Definitions (§4.7)

    private func consumeLinkReferenceDefinitions(in block: MutableBlock) {
        if extractLinkReferenceDefinitions(from: &block.buffer) {
            if block.buffer.isEmpty {
                block.lineCount = 0
            } else {
                block.startOffset = block.buffer.spans.sourceOffset(for: 0, isEnd: false)
            }
        }
    }

    @discardableResult
    private func extractLinkReferenceDefinitions(from buffer: inout LeafBuffer) -> Bool {
        var totalConsumed = 0
        let count = buffer.bytes.count
        while totalConsumed < count {
            guard let def = scanOneLinkReferenceDefinition(in: buffer.bytes, from: totalConsumed) else {
                break
            }
            if let norm = GFMUnicode.normalizeReferenceLabel(def.label), references[norm] == nil {
                references[norm] = GFMLinkReference(destination: def.destination, title: def.title)
            }
            totalConsumed += def.consumedBytes
        }
        guard totalConsumed > 0 else { return false }
        buffer.dropFirst(totalConsumed)
        return true
    }

    private func scanOneLinkReferenceDefinition(
        in buf: [UInt8], from start: Int = 0
    ) -> (label: String, destination: String, title: String?, consumedBytes: Int)? {
        let count = buf.count
        var cursor = start
        var spaces = 0
        while cursor < count && buf[cursor] == 0x20 && spaces < 4 {
            spaces += 1
            cursor += 1
        }
        guard spaces < 4, cursor < count, buf[cursor] == UInt8(ascii: "[") else { return nil }
        cursor += 1
        let labelStart = cursor
        var labelLen = 0
        while cursor < count {
            let b = buf[cursor]
            if b == UInt8(ascii: "\\") {
                if cursor + 1 < count {
                    cursor += 2
                    labelLen += 2
                } else {
                    return nil
                }
            } else if b == UInt8(ascii: "]") {
                break
            } else if b == UInt8(ascii: "[") {
                return nil
            } else {
                cursor += 1
                labelLen += 1
            }
            if labelLen > 999 { return nil }
        }
        guard cursor < count, buf[cursor] == UInt8(ascii: "]"),
              cursor + 1 < count, buf[cursor + 1] == UInt8(ascii: ":") else {
            return nil
        }
        let label = GFMUnicode.decodeTextReplacingNUL(buf[labelStart..<cursor])
        guard GFMUnicode.normalizeReferenceLabel(label) != nil else { return nil }
        cursor += 2

        guard let afterWS = skipOptionalSpacesAndOneNewline(in: buf, from: cursor) else { return nil }
        cursor = afterWS

        guard let dest = Self.scanLinkDestination(in: buf, from: cursor) else { return nil }
        cursor = dest.endIndex

        let afterDestNoTitle = skipSpacesToEOL(in: buf, from: cursor)

        var title: String?
        var finalEnd: Int?
        if let titleWS = skipOptionalSpacesAndOneNewline(in: buf, from: cursor), titleWS > cursor {
            if let scannedTitle = Self.scanLinkTitle(in: buf, from: titleWS),
               let afterTitleEOL = skipSpacesToEOL(in: buf, from: scannedTitle.endIndex) {
                title = scannedTitle.title
                finalEnd = afterTitleEOL
            }
        }
        if finalEnd == nil {
            guard let afterDestEOL = afterDestNoTitle else { return nil }
            finalEnd = afterDestEOL
        }
        return (label, dest.destination, title, finalEnd! - start)
    }

    private func skipOptionalSpacesAndOneNewline(in buf: [UInt8], from start: Int) -> Int? {
        var cursor = start
        var newlines = 0
        while cursor < buf.count {
            let b = buf[cursor]
            if GFMUnicode.isSpaceOrTab(b) {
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

    private func skipSpacesToEOL(in buf: [UInt8], from start: Int) -> Int? {
        var cursor = start
        while cursor < buf.count && GFMUnicode.isSpaceOrTab(buf[cursor]) {
            cursor += 1
        }
        if cursor == buf.count { return cursor }
        if buf[cursor] == 0x0A { return cursor + 1 }
        return nil
    }

    static func scanLinkDestination(
        in buf: [UInt8], from start: Int
    ) -> (destination: String, rawRange: Range<Int>, isAngleBracketed: Bool, endIndex: Int)? {
        let count = buf.count
        guard start < count else { return nil }
        if buf[start] == UInt8(ascii: "<") {
            var cursor = start + 1
            while cursor < count {
                let b = buf[cursor]
                if b == UInt8(ascii: ">") {
                    let raw = GFMUnicode.decodeTextReplacingNUL(buf[(start + 1)..<cursor])
                    let dest = GFMEntities.unescapeBackslashesAndEntities(raw)
                    return (dest, (start + 1)..<cursor, true, cursor + 1)
                }
                if b == 0x0A || b == 0x0D || b == UInt8(ascii: "<") {
                    return nil
                }
                if b == UInt8(ascii: "\\") && cursor + 1 < count {
                    cursor += 2
                } else {
                    cursor += 1
                }
            }
            return nil
        }

        var cursor = start
        var parenDepth = 0
        while cursor < count {
            let b = buf[cursor]
            if b <= 0x20 || b == 0x7F {
                break
            }
            if b == UInt8(ascii: "\\") {
                if cursor + 1 < count && GFMUnicode.isASCIIPunctuation(buf[cursor + 1]) {
                    cursor += 2
                } else {
                    cursor += 1
                }
                continue
            }
            if b == UInt8(ascii: "(") {
                parenDepth += 1
                if parenDepth > 32 { return nil }
            } else if b == UInt8(ascii: ")") {
                if parenDepth == 0 { break }
                parenDepth -= 1
            }
            cursor += 1
        }
        guard cursor > start, parenDepth == 0 else { return nil }
        let raw = GFMUnicode.decodeTextReplacingNUL(buf[start..<cursor])
        let dest = GFMEntities.unescapeBackslashesAndEntities(raw)
        return (dest, start..<cursor, false, cursor)
    }

    static func scanLinkTitle(in buf: [UInt8], from start: Int) -> (title: String, endIndex: Int)? {
        let count = buf.count
        guard start < count else { return nil }
        let opener = buf[start]
        let closer: UInt8
        switch opener {
        case UInt8(ascii: "\""): closer = UInt8(ascii: "\"")
        case UInt8(ascii: "'"): closer = UInt8(ascii: "'")
        case UInt8(ascii: "("): closer = UInt8(ascii: ")")
        default: return nil
        }
        var cursor = start + 1
        var sawBlankLineCheck = false
        while cursor < count {
            let b = buf[cursor]
            if b == closer {
                let raw = GFMUnicode.decodeTextReplacingNUL(buf[(start + 1)..<cursor])
                return (GFMEntities.unescapeBackslashesAndEntities(raw), cursor + 1)
            }
            if opener == UInt8(ascii: "(") && b == UInt8(ascii: "(") {
                return nil
            }
            if b == 0x0A {
                if sawBlankLineCheck { return nil }
                var next = cursor + 1
                while next < count && GFMUnicode.isSpaceOrTab(buf[next]) { next += 1 }
                if next < count && buf[next] == 0x0A {
                    sawBlankLineCheck = true
                }
            }
            if b == UInt8(ascii: "\\") && cursor + 1 < count {
                cursor += 2
            } else {
                cursor += 1
            }
        }
        return nil
    }

    // MARK: - Finalize Document

    private func finish() -> GFMBlockParseResult {
        while tip !== root {
            let closing = tip
            finalize(closing)
            tip = closing.parent ?? root
        }
        finalize(root)
        return GFMBlockParseResult(
            root: root,
            references: references,
            footnoteDefinitions: footnoteDefinitions,
            footnoteOrder: footnoteOrder
        )
    }
}
