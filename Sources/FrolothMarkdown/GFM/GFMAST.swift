import Foundation

struct GFMOptions: OptionSet, Sendable {
    let rawValue: UInt32

    static let table = GFMOptions(rawValue: 1 << 0)
    static let strikethrough = GFMOptions(rawValue: 1 << 1)
    static let autolink = GFMOptions(rawValue: 1 << 2)
    static let tasklist = GFMOptions(rawValue: 1 << 3)
    static let footnotes = GFMOptions(rawValue: 1 << 4)
    static let tagFilter = GFMOptions(rawValue: 1 << 5)
    static let unsafe = GFMOptions(rawValue: 1 << 6)

    static let reading: GFMOptions = [.table, .strikethrough, .autolink, .tasklist, .footnotes, .unsafe]
}

struct GFMDocument: Sendable, Equatable {
    let blocks: [GFMBlock]
    let footnotes: [GFMFootnoteDefinition]
}

struct GFMBlock: Sendable, Equatable {
    enum Kind: Sendable, Equatable {
        case paragraph([GFMInline])
        case heading(level: Int, [GFMInline])
        case blockQuote([GFMBlock])
        case list(GFMList)
        case codeBlock(info: String?, literal: String, isFenced: Bool)
        case htmlBlock(literal: String, lineRanges: [Range<Int>])
        case thematicBreak
        case table(GFMTable)
    }

    let id: Int
    let kind: Kind
    let range: Range<Int>
}

struct GFMList: Sendable, Equatable {
    let isOrdered: Bool
    let start: Int
    let delimiter: UInt8
    let isTight: Bool
    let items: [GFMListItem]
}

struct GFMListItem: Sendable, Equatable {
    enum TaskState: Sendable, Equatable {
        case unchecked
        case checked
    }

    let id: Int
    let taskState: TaskState?
    let blocks: [GFMBlock]
    let range: Range<Int>
}

enum GFMTableAlignment: Sendable, Equatable {
    case none
    case left
    case center
    case right
}

struct GFMTable: Sendable, Equatable {
    let alignments: [GFMTableAlignment]
    let rows: [GFMTableRow]
}

struct GFMTableRow: Sendable, Equatable {
    let id: Int
    let isHeader: Bool
    let cells: [GFMTableCell]
    let range: Range<Int>
}

struct GFMTableCell: Sendable, Equatable {
    let id: Int
    let inlines: [GFMInline]
    let range: Range<Int>
}

struct GFMFootnoteDefinition: Sendable, Equatable {
    let id: Int
    let label: String
    let number: Int
    let referenceCount: Int
    let blocks: [GFMBlock]
    let range: Range<Int>
}

struct GFMInline: Sendable, Equatable {
    enum ImageSyntax: Sendable, Equatable {
        case inline(destinationRange: Range<Int>, isAngleBracketed: Bool)
        case reference
    }

    enum Kind: Sendable, Equatable {
        case text(String)
        case softBreak
        case lineBreak
        case code(String)
        case htmlInline(String)
        case emphasis([GFMInline])
        case strong([GFMInline])
        case strikethrough([GFMInline])
        case link(destination: String, title: String?, children: [GFMInline])
        case image(destination: String, title: String?, children: [GFMInline], syntax: ImageSyntax)
        case footnoteReference(label: String, number: Int, occurrence: Int)
    }

    let id: Int
    let kind: Kind
    let range: Range<Int>
}

/// Maps UTF-8 byte offsets in an inline parsing buffer back to UTF-8 byte ranges in the original source.
struct GFMSourceSpans: Sendable, Equatable {
    struct Span: Sendable, Equatable {
        let bufferRange: Range<Int>
        let sourceRange: Range<Int>
        let isOneToOne: Bool
    }

    private(set) var spans: [Span] = []

    mutating func append(bufferRange: Range<Int>, sourceRange: Range<Int>, isOneToOne: Bool) {
        guard !bufferRange.isEmpty || !sourceRange.isEmpty else { return }
        if isOneToOne, let last = spans.last, last.isOneToOne,
           last.bufferRange.upperBound == bufferRange.lowerBound,
           last.sourceRange.upperBound == sourceRange.lowerBound {
            spans[spans.count - 1] = Span(
                bufferRange: last.bufferRange.lowerBound..<bufferRange.upperBound,
                sourceRange: last.sourceRange.lowerBound..<sourceRange.upperBound,
                isOneToOne: true
            )
            return
        }
        spans.append(Span(bufferRange: bufferRange, sourceRange: sourceRange, isOneToOne: isOneToOne))
    }

    func sourceRange(for bufferRange: Range<Int>) -> Range<Int> {
        if spans.count == 1, let only = spans.first, only.isOneToOne,
           bufferRange.lowerBound >= only.bufferRange.lowerBound,
           bufferRange.upperBound <= only.bufferRange.upperBound {
            let delta = only.sourceRange.lowerBound - only.bufferRange.lowerBound
            return (bufferRange.lowerBound + delta)..<(bufferRange.upperBound + delta)
        }
        guard !spans.isEmpty else { return 0..<0 }
        let lower = sourceOffset(for: bufferRange.lowerBound, isEnd: false)
        let upper = bufferRange.isEmpty ? lower : sourceOffset(for: bufferRange.upperBound, isEnd: true)
        return lower..<max(lower, upper)
    }

    func sourceOffset(for bufferOffset: Int, isEnd: Bool) -> Int {
        guard !spans.isEmpty else { return 0 }
        if bufferOffset <= spans[0].bufferRange.lowerBound {
            return spans[0].sourceRange.lowerBound
        }
        if bufferOffset >= spans[spans.count - 1].bufferRange.upperBound {
            return spans[spans.count - 1].sourceRange.upperBound
        }
        var low = 0
        var high = spans.count - 1
        while low <= high {
            let mid = (low + high) / 2
            let span = spans[mid]
            if bufferOffset < span.bufferRange.lowerBound {
                high = mid - 1
            } else if bufferOffset > span.bufferRange.upperBound {
                low = mid + 1
            } else if bufferOffset == span.bufferRange.upperBound {
                if isEnd || mid + 1 >= spans.count {
                    return span.sourceRange.upperBound
                }
                low = mid + 1
            } else if bufferOffset == span.bufferRange.lowerBound {
                if !isEnd || mid == 0 {
                    return span.sourceRange.lowerBound
                }
                high = mid - 1
            } else {
                if span.isOneToOne {
                    return span.sourceRange.lowerBound + (bufferOffset - span.bufferRange.lowerBound)
                }
                return isEnd ? span.sourceRange.upperBound : span.sourceRange.lowerBound
            }
        }
        if low < spans.count {
            return spans[low].sourceRange.lowerBound
        }
        return spans[spans.count - 1].sourceRange.upperBound
    }
}

struct GFMIDGenerator: Sendable {
    private var nextID = 0

    mutating func next() -> Int {
        let current = nextID
        nextID += 1
        return current
    }
}
