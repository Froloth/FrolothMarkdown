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
