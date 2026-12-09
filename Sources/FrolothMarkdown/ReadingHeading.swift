import Foundation

public struct ReadingHeading: Identifiable, Equatable, Sendable {
    public let title: String
    public let level: Int
    public let range: Range<Int>
    public var id: Int { range.lowerBound }
    public var anchor: String { "heading-\(id)" }

    init?(_ block: ReadingBlock) {
        guard case let .heading(level, children) = block.kind else { return nil }
        title = ReadingInline.plainText(children, hardBreak: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        self.level = level
        range = block.range
    }
}

public extension ReadingBlocks {
    var tableOfContents: [ReadingHeading] {
        var headings: [ReadingHeading] = []
        func visit(_ blocks: [ReadingBlock]) {
            for block in blocks {
                switch block.kind {
                case .heading:
                    if let heading = ReadingHeading(block), !heading.title.isEmpty { headings.append(heading) }
                case let .quote(children): visit(children)
                case let .list(list): list.items.forEach { visit($0.blocks) }
                case let .table(table):
                    visit(table.caption ?? [])
                    table.rows.forEach { $0.cells.forEach { visit($0.blocks) } }
                default: break
                }
            }
        }
        visit(blocks)
        return headings
    }
}

extension ReadingNodeConverter {
    /// Collect parser-owned headings and map each block ID to its anchor before link/image rewrites.
    func anchorHeadings(in document: GFMDocument) -> (headings: [ReadingHeading], anchors: [Int: String]) {
        var headings: [ReadingHeading] = []
        var anchors: [Int: String] = [:]
        func visit(_ gfmBlocks: [GFMBlock]) {
            for gfmBlock in gfmBlocks {
                switch gfmBlock.kind {
                case .heading:
                    guard let converted = block(gfmBlock),
                          let heading = ReadingHeading(converted),
                          !heading.title.isEmpty else { continue }
                    anchors[gfmBlock.id] = heading.anchor
                    headings.append(heading)
                case let .list(list):
                    list.items.forEach { visit($0.blocks) }
                case let .blockQuote(children):
                    visit(children)
                default:
                    break
                }
            }
        }
        visit(document.blocks)
        return (headings, anchors)
    }
}
