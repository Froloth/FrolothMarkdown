import Foundation
@testable import FrolothMarkdown
import Testing

struct GFMInlineParserTests {
    @Test func parsesEmphasisRuleOf3AndStrikethrough() {
        let doc = GFMParser.parse("*a* **b** ***c*** ~d~ ~~e~~ ~~~f~~~")
        guard case let .paragraph(inlines) = doc.blocks.first?.kind else {
            Issue.record("Expected paragraph")
            return
        }
        let kinds = inlines.map { inline -> String in
            switch inline.kind {
            case let .text(s): "t(\(s))"
            case .emphasis: "em"
            case .strong: "strong"
            case .strikethrough: "del"
            default: "other"
            }
        }
        #expect(kinds == ["em", "t( )", "strong", "t( )", "em", "t( )", "del", "t( )", "del", "t( ~~~f~~~)"])
    }

    @Test func parsesCodeSpansLinksImagesAndFootnotes() {
        let md = """
        Use `` `b` `` and ``a `b` `` and ![pic](images/a.png) and [ref][id] and note[^a] and missing[^~~x~~].

        [id]: https://example.org "Title"
        [^a]: Body with nested[^b].
        [^b]: Nested.
        """
        let doc = GFMParser.parse(md)
        guard case let .paragraph(inlines) = doc.blocks.first?.kind else {
            Issue.record("Expected paragraph")
            return
        }
        let hasCode = inlines.contains { if case .code("`b`") = $0.kind { true } else { false } }
        let hasUnstrippedCode = inlines.contains { if case .code("a `b` ") = $0.kind { true } else { false } }
        #expect(hasCode && hasUnstrippedCode)
        let image = inlines.compactMap { inline -> (String, GFMInline.ImageSyntax, Range<Int>)? in
            if case let .image(dest, _, _, syntax) = inline.kind { return (dest, syntax, inline.range) }
            return nil
        }.first
        #expect(image?.0 == "images/a.png")
        if case let .inline(destRange, isAngle) = image?.1 {
            #expect(!isAngle)
            let bytes = Array(md.utf8)
            #expect(String(decoding: bytes[destRange], as: UTF8.self) == "images/a.png")
        } else {
            Issue.record("Expected inline image syntax")
        }
        #expect(doc.footnotes.map(\.label) == ["a", "b"])
        #expect(doc.footnotes.map(\.number) == [1, 2])
        let hasLiteralMissing = inlines.contains {
            if case let .text(s) = $0.kind { s.contains("missing[^~~x~~].") } else { false }
        }
        #expect(hasLiteralMissing)
    }

    @Test func parsesExtendedAutolinksWithExactRanges() {
        let md = "See www.example.org/a_(b). and https://example.org/x?y=1&amp; and user@example.org!"
        let bytes = Array(md.utf8)
        let doc = GFMParser.parse(md)
        guard case let .paragraph(inlines) = doc.blocks.first?.kind else {
            Issue.record("Expected paragraph")
            return
        }
        let links = inlines.compactMap { inline -> (String, String)? in
            if case let .link(dest, _, _) = inline.kind {
                return (dest, String(decoding: bytes[inline.range], as: UTF8.self))
            }
            return nil
        }
        #expect(links.count == 3)
        #expect(links[0].0 == "http://www.example.org/a_(b)")
        #expect(links[0].1 == "www.example.org/a_(b)")
        #expect(links[1].0 == "https://example.org/x?y=1")
        #expect(links[2].0 == "mailto:user@example.org")
        #expect(links[2].1 == "user@example.org")
    }
}
