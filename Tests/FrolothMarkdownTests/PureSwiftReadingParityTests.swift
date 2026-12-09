import Foundation
import FrolothMarkdown
import Testing

struct PureSwiftReadingParityTests {
    @Test func htmlCapturesCaptionsRepeatedAriaHiddenAndTOCBeforeImageOmission() {
        let md = """
        # ![Hero Alt](images/hero.png) Leading Heading

        ![A cat](images/cat.png)  
        *A cat*

        ![Dog](images/dog.png)
        Confirmed next paragraph.

        ![Replaced](images/rep.png)  
        *Replaced*

        [![Linked](images/linked.png)](https://example.org/target)  
        *Linked*
        """

        var capturedTOC: [ReadingHeading] = []
        let rendered = ReadingMarkdown.html(
            md,
            baseURL: URL(string: "https://example.org/docs/"),
            omittingImages: false,
            confirmedCaptions: ["A cat", "Confirmed next paragraph.", "Replaced", "Linked"],
            tableOfContents: { capturedTOC = $0 }
        ) { dest in
            if dest == "images/rep.png" {
                return .html("<figure>custom</figure>")
            }
            return .address("asset://\(dest)")
        }

        #expect(rendered.outcome == .rendered)
        #expect(capturedTOC.map(\.title) == ["Hero Alt Leading Heading"])
        #expect(capturedTOC.map(\.anchor) == ["heading-0"])
        #expect(rendered.text.contains("<h1 id=\"heading-0\">"))
        #expect(rendered.text.contains("<span class=\"image-caption\" aria-hidden=\"true\"><em>A cat</em></span>"))
        #expect(rendered.text.contains("<span class=\"image-caption\">Confirmed next paragraph.</span>"))
        // Custom HTML replacement does not get aria-hidden="true" even when caption matches alt text.
        #expect(rendered.text.contains("<figure>custom</figure><span class=\"image-caption\"><em>Replaced</em></span>"))
        #expect(rendered.text.contains("<span class=\"image-caption\" aria-hidden=\"true\"><em>Linked</em></span>"))

        var omittedTOC: [ReadingHeading] = []
        let omitted = ReadingMarkdown.html(
            md,
            baseURL: URL(string: "https://example.org/docs/"),
            omittingImages: true,
            confirmedCaptions: ["A cat"],
            tableOfContents: { omittedTOC = $0 }
        ) { _ in
            Issue.record("image closure must not run when omittingImages is true")
            return .address("unused")
        }
        #expect(omittedTOC.map(\.title) == ["Hero Alt Leading Heading"])
        #expect(!omitted.text.contains("<img"))
        #expect(omitted.text.contains("<span class=\"image-caption\"><em>A cat</em></span>"))
    }

    @Test func rawHTMLSanitizationTableAnchorsAndEntityDecoding() {
        let md = """
        <script>alert(1)</script>

        <table>
        <tr><td><a href="next?a=1&amp;b=2" onclick="x()">paired</a></td><td><a href="blocked"><span>inner</span></a></td></tr>
        </table>

        Text <a href="page">split *em* anchor</a> end.

        <a href="javascript:alert(1)">bad</a>

        Entities: &amp; &copy; &lt;
        """
        let html = ReadingMarkdown.html(
            md,
            baseURL: URL(string: "https://example.org/dir/"),
            omittingImages: false
        ) { .address($0) }

        #expect(!html.text.contains("<script>"))
        #expect(html.text.contains("<a href=\"https://example.org/dir/next?a=1&amp;b=2\">paired</a>"))
        #expect(!html.text.contains("onclick"))
        #expect(!html.text.contains("<span>"))
        // Raw HTML anchors outside tables remain literal text in body HTML.
        #expect(html.text.contains("Text &lt;a href=\"page\">split <em>em</em> anchor&lt;/a> end."))

        // Split raw <a> wrapping an interactive Markdown link inside a table cell degrades to literal text.
        let splitInTable = """
        <table><tr><td>

        <a href="https://example.org">ok</a> <a href="https://example.org">bad [m](https://example.org)</a>

        </td></tr></table>
        """
        let splitHTML = ReadingMarkdown.html(splitInTable, baseURL: nil, omittingImages: false) { .address($0) }
        #expect(splitHTML.text.contains("<a href=\"https://example.org\">ok</a> bad <a href=\"https://example.org\">m</a>"))
    }

    @Test func plainTextsWithAndWithoutExcludedHeading() {
        let md = """
        # Lead Title

        Body *text* and `code`.

        ```swift
        let hiddenFromProse = 1
        ```

        <pre>preformatted</pre>

        | Col1 | Col2 |
        | --- | --- |
        | c1 | c2 |

        Note[^1]

        [^1]: Footnote body
        """

        let withHeading = ReadingMarkdown.plainTexts(md, excludingLeadingHeading: false)
        let withoutHeading = ReadingMarkdown.plainTexts(md, excludingLeadingHeading: true)

        #expect(withHeading.search.contains("Lead Title"))
        #expect(withHeading.search.contains("hiddenFromProse"))
        #expect(withHeading.search.contains("Footnote body"))
        #expect(withoutHeading.search == withHeading.search)
        #expect(!withoutHeading.prose.contains("Lead Title"))
        #expect(withoutHeading.prose.hasPrefix(" Body text and code."))
        #expect(!withoutHeading.prose.contains("hiddenFromProse"))
        #expect(!withoutHeading.prose.contains("preformatted"))
        #expect(withoutHeading.prose.contains("Footnote body"))
    }

    @Test func rewritingImagesPreservesSourceFormatting() throws {
        let md = """
        # Title

        Intro $x + y$, [ref][r], ~~strike~~, and:

        | A | B |
        | :--- | ---: |
        | ![one](img/a.png) | [![nested](<img/b c.png> "T\\"1")](https://example.org) |

        - [ ] todo with [x] label
        - ![refimg *alt*][img] and ![empty]()

        $$\\sum_{k=1}^n k$$

        [r]: https://example.org/ref "R"
        [img]: img/ref.png
        """

        let unchanged = try ReadingMarkdown.rewritingImages(in: md) { _ in nil }
        #expect(unchanged == nil)

        let rewritten = try #require(ReadingMarkdown.rewritingImages(in: md) { dest in
            switch dest {
            case "img/a.png": "assets/new name.png"
            case "img/b c.png": "assets/b>c.png"
            case "img/ref.png": "assets/ref.png"
            default: nil
            }
        })

        #expect(rewritten.contains("![one](<assets/new name.png>)"))
        #expect(rewritten.contains("[![nested](<assets/b\\>c.png> \"T\\\"1\")](https://example.org)"))
        #expect(rewritten.contains("![refimg *alt*](assets/ref.png)"))
        #expect(rewritten.contains("![empty]()"))
        // Unrelated syntax stays byte-for-byte intact.
        #expect(rewritten.contains("Intro $x + y$, [ref][r], ~~strike~~, and:"))
        #expect(rewritten.contains("- [ ] todo with [x] label"))
        #expect(rewritten.contains("[r]: https://example.org/ref \"R\""))
    }

    @Test func exactUTF8SourceRangesAndTranslationParity() throws {
        let md = """
        Email: a@example.org. Line  \r
        Next\\
        Tail

        <div>

        *inner*

        </div>

        | Col | Val |
        | :--- | ---: |
        | a\\|b | [^fn] |

        - [ ] keep [x] unchecked

        [Straße][STRASSE] and [ẞ][ss] and [İ][i\u{0307}]

        [STRASSE]: https://example.org/1
        [ss]: https://example.org/2
        [i\u{0307}]: https://example.org/3
        [^fn]: Footnote *content*
        """

        let model = ReadingBlocks(markdown: md) { _ in nil }
        #expect(model.blocks.count >= 5)

        // Check translation preserves escaped pipe in table and line breaks without eating characters.
        var translations: [Int: ReadingTranslatedUnit] = [:]
        for unit in model.translationUnits {
            if unit.plainText.contains("a|b") {
                translations[unit.id] = ReadingTranslatedUnit(segments: [.init(piece: 0, text: "TCell")])
            } else if unit.plainText.contains("<div>") {
                translations[unit.id] = ReadingTranslatedUnit(segments: [.init(piece: 0, text: "T0")])
            }
        }
        let translated = model.translatedMarkdown(translations)
        #expect(translated.contains("| TCell | [^fn] |"))
        #expect(translated.contains("T0\n\n*inner*"))

        // Check tasklist accuracy and Unicode case-folding reference resolution.
        let listBlock = try #require(model.blocks.first {
            if case .list = $0.kind { return true }
            return false
        })
        if case let .list(list) = listBlock.kind {
            #expect(list.items.first?.task == .unchecked)
        }
        let refParagraph = try #require(model.blocks.last)
        if case let .paragraph(inlines) = refParagraph.kind {
            let urls = inlines.compactMap { inline -> String? in
                if case let .link(url, _) = inline.kind { return url?.absoluteString }
                return nil
            }
            #expect(urls == ["https://example.org/1", "https://example.org/2", "https://example.org/3"])
        }

        // Check NUL byte range preservation and valid copy/selection extraction.
        let withNUL = "abc\0def\n\n\0"
        let nulModel = ReadingBlocks(markdown: withNUL) { _ in nil }
        #expect(nulModel.blocks.count == 2)
        #expect(nulModel.blocks[0].range == 0..<7)
        #expect(nulModel.blocks[1].range == 9..<10)
        #expect(nulModel.markdown(in: nulModel.blocks[0].range) == "abc\0def")
    }
}
