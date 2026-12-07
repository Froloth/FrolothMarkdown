import Foundation

/// Maps UTF-8 offsets in rewritten Markdown back to the Markdown it was rewritten from.
struct ReadingSourceMap {
    /// A span of the original text and the byte length of the text that replaced it.
    struct Replacement {
        let original: Range<Int>
        let length: Int
    }

    private struct Edit {
        let original: Range<Int>
        let rewritten: Range<Int>
    }

    private let edits: [Edit]

    /// - Parameter replacements: Non-overlapping replacements in source order.
    init(_ replacements: [Replacement]) {
        var delta = 0
        edits = replacements.map { replacement in
            let start = replacement.original.lowerBound + delta
            delta += replacement.length - replacement.original.count
            return Edit(original: replacement.original, rewritten: start..<(start + replacement.length))
        }
    }

    /// The rewritten range of each replacement, in source order.
    var rewrittenRanges: [Range<Int>] { edits.map(\.rewritten) }

    /// An offset inside a replacement maps to the start of its original span, or to the end for `isEnd`.
    func original(_ offset: Int, isEnd: Bool) -> Int {
        // Find the first edit that ends after `offset`.
        var low = 0
        var high = edits.count
        while low < high {
            let middle = (low + high) / 2
            if edits[middle].rewritten.upperBound <= offset { low = middle + 1 } else { high = middle }
        }
        if low < edits.count, offset > edits[low].rewritten.lowerBound {
            return isEnd ? edits[low].original.upperBound : edits[low].original.lowerBound
        }
        let delta = low > 0 ? edits[low - 1].rewritten.upperBound - edits[low - 1].original.upperBound : 0
        return offset - delta
    }

    func original(_ range: Range<Int>) -> Range<Int> {
        let lower = original(range.lowerBound, isEnd: false)
        return lower..<max(lower, original(range.upperBound, isEnd: !range.isEmpty))
    }
}

/// Math spans that `ReadingMarkdown.protectingMath` rewrote as code.
public struct ProtectedMath: Sendable {
    public struct Edit: Sendable {
        let original: Range<Int>
        let length: Int
        /// The raw TeX between the delimiters. Display math has its surrounding line breaks removed.
        public let tex: String
        let isDisplay: Bool
    }

    public let text: String
    public let edits: [Edit]

    var map: ReadingSourceMap {
        ReadingSourceMap(edits.map { ReadingSourceMap.Replacement(original: $0.original, length: $0.length) })
    }
}

/// Line positions of the text that cmark parsed. cmark ends a line at LF, CR, or CR LF.
struct ReadingLines {
    let bytes: [UInt8]
    private let starts: [Int]
    private let ends: [Int]

    init(_ text: String) {
        bytes = Array(text.utf8)
        var starts = [0]
        var ends: [Int] = []
        var index = 0
        while index < bytes.count {
            switch bytes[index] {
            case 10:
                ends.append(index)
                starts.append(index + 1)
            case 13:
                ends.append(index)
                if index + 1 < bytes.count, bytes[index + 1] == 10 { index += 1 }
                starts.append(index + 1)
            default:
                break
            }
            index += 1
        }
        ends.append(bytes.count)
        self.starts = starts
        self.ends = ends
    }

    /// The first byte of a 1-based line.
    func start(of line: Int) -> Int { starts[min(max(line, 1), starts.count) - 1] }

    /// The byte after the last character of a 1-based line, before its line ending.
    func end(of line: Int) -> Int { ends[min(max(line, 1), ends.count) - 1] }

    /// The byte at a 1-based line and 1-based byte column, kept inside the line.
    func offset(line: Int, column: Int) -> Int {
        min(max(start(of: line) + column - 1, start(of: line)), end(of: line))
    }
}
