import Foundation
@testable import FrolothMarkdown
import Testing

struct GFMBlockParserTests {
    private func parse(_ markdown: String, options: GFMOptions = .reading) -> GFMBlockParseResult {
        GFMBlockParser.parse(bytes: Array(markdown.utf8), options: options)
    }

    @Test func parsesHeadingsListsTasksAndQuotes() {
        let md = """
        # Title

        > Quote line
        > lazy line

        - [ ] unchecked [x] inside
        - [x] checked
        """
        let result = parse(md)
        let children = result.root.children
        #expect(children.count == 3)
        if case let .heading(level) = children[0].kind {
            #expect(level == 1)
            #expect(String(decoding: children[0].buffer.bytes, as: UTF8.self) == "Title")
        } else {
            Issue.record("Expected heading")
        }
        if case .blockQuote = children[1].kind {
            #expect(children[1].children.count == 1)
            #expect(String(decoding: children[1].children[0].buffer.bytes, as: UTF8.self) == "Quote line\nlazy line")
        } else {
            Issue.record("Expected quote")
        }
        if case let .list(isOrdered, _, _) = children[2].kind {
            #expect(!isOrdered)
            #expect(children[2].children.count == 2)
            if case let .listItem(_, _, task0, _, _, _) = children[2].children[0].kind {
                #expect(task0 == .unchecked)
            } else {
                Issue.record("Expected unchecked list item")
            }
            if case let .listItem(_, _, task1, _, _, _) = children[2].children[1].kind {
                #expect(task1 == .checked)
            } else {
                Issue.record("Expected checked list item")
            }
        } else {
            Issue.record("Expected list")
        }
    }

    @Test func parsesTightAndLooseLists() {
        let tight = "- a\n- b\n"
        let rTight = parse(tight)
        let parserTight = GFMBlockParser.parse(bytes: Array(tight.utf8), options: .reading)
        _ = parserTight
        let listTight = rTight.root.children[0]
        #expect(!listTight.children[0].lastLineBlank)

        let loose = "- a\n\n- b\n"
        let rLoose = parse(loose)
        let listLoose = rLoose.root.children[0]
        #expect(listLoose.children[0].lastLineBlank)
    }

    @Test func parsesTablesLinkDefsAndFootnotes() {
        let md = """
        [ref]: https://example.org "Title"

        | A | B |
        | :--- | ---: |
        | x\\|y | z |

        [^fn]: Footnote body.
        """
        let res = parse(md)
        #expect(res.references["ref"]?.destination == "https://example.org")
        #expect(res.references["ref"]?.title == "Title")
        #expect(res.footnoteDefinitions["fn"] != nil)
        #expect(res.root.children.count == 2) // table + footnote def in root (filtered later)
        if case let .table(alignments, _) = res.root.children[0].kind {
            let rows = res.root.children[0].tableRows
            #expect(alignments == [.left, .right])
            #expect(rows.count == 2)
            #expect(String(decoding: rows[1].cells[0].buffer.bytes, as: UTF8.self) == "x|y")
        } else {
            Issue.record("Expected table")
        }
    }
}
