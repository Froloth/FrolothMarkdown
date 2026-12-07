import cmark_gfm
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
    /// Mark parser-owned headings before link and image replacement changes their display text.
    func anchorHeadings(in root: ReadingNode) -> [ReadingHeading] {
        var headings: [ReadingHeading] = []
        func visit(_ parent: ReadingNode, containers: [ReadingNode]) {
            for node in children(of: parent) {
                switch cmark_node_get_type(node) {
                case CMARK_NODE_HEADING:
                    guard let block = block(node, containers: containers),
                          let heading = ReadingHeading(block), !heading.title.isEmpty,
                          let anchor = cmark_node_new(CMARK_NODE_CUSTOM_INLINE) else { continue }
                    cmark_node_set_on_enter(anchor, "<span data-reader-anchor=\"\(heading.anchor)\"></span>")
                    cmark_node_prepend_child(node, anchor)
                    headings.append(heading)
                case CMARK_NODE_LIST, CMARK_NODE_ITEM, CMARK_NODE_BLOCK_QUOTE:
                    visit(node, containers: containers + [node])
                default: break
                }
            }
        }
        visit(root, containers: [root])
        return headings
    }
}
