import Foundation
import FrolothMarkdown
import Testing

struct ReadingTranslationMarkdownTests {
    private typealias Segment = ReadingTranslatedUnit.Segment

    private static func model(_ markdown: String) -> ReadingBlocks {
        ReadingBlocks(markdown: markdown, baseURL: URL(string: "https://example.org/a/")) { destination in
            destination.hasPrefix("images/") ? ReadingImage.Location(path: destination, isAvailable: true) : nil
        }
    }

    /// Each unit becomes "가" plus its index, and fixed pieces stay.
    private static func translations(_ model: ReadingBlocks) -> [Int: ReadingTranslatedUnit] {
        var result: [Int: ReadingTranslatedUnit] = [:]
        for unit in model.translationUnits {
            result[unit.id] = ReadingTranslatedUnit(segments: unit.pieces.indices.map { index in
                let piece = unit.pieces[index]
                return Segment(piece: index, text: piece.isFixed ? piece.text : "가\(unit.id)")
            })
        }
        return result
    }

    @Test func translatedMarkdown_keepsStructure() {
        let markdown = """
        # Title here

        Text with **bold**, `code`, $x^2$ and [a link](https://example.org/n).

        - One
        - Two

        ![A cat](images/cat.png)

        | Head | Other |
        | --- | --- |
        | Cell | More |

        ```swift
        let value = 1
        ```

        Note[^1].

        [^1]: Footnote body.
        """
        let model = Self.model(markdown)
        let result = model.translatedMarkdown(Self.translations(model))
        #expect(result == """
        # 가0

        가1**가1**가1`code`가1$x^2$가1[가1](<https://example.org/n>)가1

        - 가2
        - 가3

        ![A cat](images/cat.png)

        | 가5 | 가6 |
        | --- | --- |
        | 가7 | 가8 |

        ```swift
        let value = 1
        ```

        가9[^1]가9

        [^1]: 가10
        """)
        // The result parses into a model with the same blocks.
        let again = Self.model(result)
        #expect(again.blocks.count == model.blocks.count)
        #expect(again.translationUnits.count == model.translationUnits.count)
    }

    @Test func translatedMarkdown_escapesMarkup() {
        let model = Self.model("Plain text.")
        let translation = ReadingTranslatedUnit(segments: [Segment(piece: 0, text: "# 1. a*b_c [d] | $5")])
        #expect(model.translatedMarkdown([0: translation]) == "\\# 1. a\\*b\\_c \\[d\\] \\| \\$5")
        let numbered = ReadingTranslatedUnit(segments: [Segment(piece: 0, text: "2026. 시작")])
        #expect(model.translatedMarkdown([0: numbered]) == "2026\\. 시작")
    }

    /// Seen in a translated PDF on an iPhone: "**숨겨진 혜택을 **놓치셨습니다" showed the asterisks.
    @Test func translatedMarkdown_styledRunsClose() {
        let model = Self.model("You missed **a hidden benefit** today and **paid (twice)** again.")
        let unit = model.translationUnits[0]
        // Pieces: 0 "You missed ", 1 "a hidden benefit", 2 " today and ", 3 "paid (twice)", 4 " again."
        let translation = ReadingTranslatedUnit(segments: [
            Segment(piece: 0, text: "사실 "), Segment(piece: 1, text: "숨겨진 혜택을 "), Segment(piece: 2, text: "놓쳤고 "),
            Segment(piece: 3, text: "(두 번) 냈습니다"), Segment(piece: 4, text: ".")
        ])
        #expect(unit.accepts(translation))
        let result = model.translatedMarkdown([0: translation])
        #expect(result == "사실 **숨겨진 혜택을** 놓쳤고 <strong>(두 번) 냈습니다</strong>.")
        // The result parses back into the same styled runs.
        guard case let .paragraph(inlines) = Self.model(result).blocks.first?.kind else {
            Issue.record("not a paragraph")
            return
        }
        let strong = inlines.filter { if case .styled(.strong, _) = $0.kind { true } else { false } }
        #expect(strong.count == 2)
    }

    @Test func translatedMarkdown_htmlTableCell() {
        let markdown = "<table><tr><td>Fish &amp; <b>chips</b></td></tr></table>"
        let model = Self.model(markdown)
        let units = model.translationUnits
        #expect(!units.isEmpty)
        var translations: [Int: ReadingTranslatedUnit] = [:]
        for unit in units {
            translations[unit.id] = ReadingTranslatedUnit(segments: [Segment(piece: 0, text: "생선 & <감자>")])
        }
        let result = model.translatedMarkdown(translations)
        #expect(result.contains("생선 &amp; &lt;감자&gt;"))
        #expect(result.hasPrefix("<table><tr><td>"))
    }

    @Test func translatedMarkdown_preservesMalformedTableAndPreformattedContent() throws {
        let markdown = """
        <table><tr>Outside before.<td><pre>  fixed
          text</pre></td>Outside between.<td>Second cell.</td>Outside after.</tr></table>
        """
        let model = Self.model(markdown)
        let outside = try #require(model.translationUnits.first {
            $0.plainText.contains("Outside before.") && $0.plainText.contains("Outside after.")
        })
        let cell = try #require(model.translationUnits.first { $0.plainText == "Second cell." })
        let result = model.translatedMarkdown([
            outside.id: ReadingTranslatedUnit(segments: [Segment(piece: 0, text: "셀 바깥 문장.")]),
            cell.id: ReadingTranslatedUnit(segments: [Segment(piece: 0, text: "두 번째 셀.")])
        ])
        #expect(result == markdown.replacingOccurrences(of: "Second cell.", with: "두 번째 셀."))
    }

    @Test(arguments: ["Readable prose.", "Readable prose with `code`."])
    func translatedMarkdown_rejectsWhitespaceOnlyProse(_ markdown: String) throws {
        let model = Self.model(markdown)
        let unit = try #require(model.translationUnits.first)
        let segments = [Segment(piece: nil, text: " \t\n\u{00A0}")] + unit.fixedPieces.map {
            Segment(piece: $0, text: unit.pieces[$0].text)
        }
        let translation = ReadingTranslatedUnit(segments: segments)
        #expect(!unit.accepts(translation))
        #expect(model.translated([unit.id: translation]) == model)
        #expect(model.translatedMarkdown([unit.id: translation]) == markdown)
    }

    @Test func translatedMarkdown_untranslatedUnitsStay() {
        let markdown = "One.\n\nTwo."
        let model = Self.model(markdown)
        #expect(model.translatedMarkdown([:]) == markdown)
        #expect(model.translatedMarkdown([1: ReadingTranslatedUnit(segments: [Segment(piece: 0, text: "둘.")])])
            == "One.\n\n둘.")
    }
}
