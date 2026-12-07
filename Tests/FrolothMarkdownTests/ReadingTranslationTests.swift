import Foundation
import FrolothMarkdown
import Testing

struct ReadingTranslationTests {
    private typealias Segment = ReadingTranslatedUnit.Segment

    private static func model(_ markdown: String) -> ReadingBlocks {
        ReadingBlocks(markdown: markdown, baseURL: URL(string: "https://example.org/a/")) { destination in
            destination.hasPrefix("images/") ? ReadingImage.Location(path: destination, isAvailable: true) : nil
        }
    }

    /// A text form of inlines that shows styles, links, and fixed content.
    private static func outline(_ inlines: [ReadingInline]) -> String {
        inlines.map { inline in
            switch inline.kind {
            case let .text(text): text
            case .softBreak: "⏎"
            case .lineBreak: "<br>"
            case let .code(text): "`\(text)`"
            case let .math(tex): "$\(tex)$"
            case let .styled(style, children): "<\(style)>\(outline(children))</>"
            case let .link(url, children): "[\(outline(children))](\(url?.absoluteString ?? "nil"))"
            case let .image(image): "![\(image.alt)]"
            case let .footnoteReference(reference): "[^\(reference.number)]"
            }
        }.joined()
    }

    private static func firstInlines(_ model: ReadingBlocks) -> [ReadingInline] {
        switch model.blocks.first?.kind {
        case let .paragraph(inlines), let .heading(_, inlines), let .plain(inlines): inlines
        default: []
        }
    }

    /// Block kinds and ranges without inline content.
    private static func shape(_ blocks: [ReadingBlock]) -> [String] {
        blocks.flatMap { block -> [String] in
            let here = "\(block.range)"
            switch block.kind {
            case .heading: return ["h" + here]
            case .paragraph: return ["p" + here]
            case .plain: return ["plain" + here]
            case let .list(list): return ["list" + here] + list.items.flatMap { shape($0.blocks) }
            case let .quote(children): return ["quote" + here] + shape(children)
            case .code: return ["code" + here]
            case .preformatted: return ["pre" + here]
            case .math: return ["math" + here]
            case let .table(table):
                return ["table" + here] + table.rows.flatMap { $0.cells.flatMap { shape($0.blocks) } }
            case .rule: return ["hr" + here]
            }
        }
    }

    @Test func translationUnits_coverTextContainers() {
        let markdown = """
        # Title here

        First paragraph.

        - Item one
        - Item two

        > Quoted words

        | Head | Other |
        | --- | --- |
        | Cell | More |

        Note[^1].

        [^1]: Footnote body.
        """
        let units = Self.model(markdown).translationUnits
        #expect(units.map(\.plainText) == [
            "Title here", "First paragraph.", "Item one", "Item two", "Quoted words",
            "Head", "Other", "Cell", "More", "Note⟦1⟧.", "Footnote body."
        ])
        #expect(units.map(\.id) == Array(0..<units.count))
    }

    @Test func translationUnits_excluded() {
        let markdown = """
        ```swift
        let value = 1
        ```

        $$x^2$$

        `only code`

        ---

        Text with `code`, $y^2$ and [a link](https://example.org/x).
        """
        let units = Self.model(markdown).translationUnits
        #expect(units.count == 1)
        #expect(units[0].plainText == "Text with code, y^2 and a link.")
        #expect(units[0].fixedPieces.map { units[0].pieces[$0].text } == ["code", "y^2"])
        #expect(!units[0].plainText.contains("https://"))
    }

    @Test func translationUnits_splitAtImagesAndLineBreaks() {
        let units = Self.model("Before ![A cat](images/cat.png) after\\\nnext line").translationUnits
        #expect(units.map(\.plainText) == ["Before ", "A cat", " after", "next line"])
    }

    @Test func translationUnits_textCarriesPieceAttribute() {
        let unit = Self.model("Plain **bold** text.").translationUnits[0]
        let runs = unit.text.runs.map { run in
            "\(run[ReadingTranslationPieceAttribute.self] ?? -1):\(String(unit.text[run.range].characters))"
        }
        #expect(runs == ["0:Plain ", "1:bold", "2: text."])
    }

    @Test func translationUnits_sourceRange() {
        let markdown = "First **bold** line.\n\nSecond paragraph."
        let units = Self.model(markdown).translationUnits
        let bytes = Array(markdown.utf8)
        let texts = units.map { String(bytes: bytes[$0.sourceRange], encoding: .utf8) }
        #expect(texts == ["First **bold** line.", "Second paragraph."])
    }

    @Test func translationApply_inlineStyles() {
        let model = Self.model("See **bold** and [the note](https://example.org/n).")
        // Pieces: 0 "See ", 1 "bold", 2 " and ", 3 "the note", 4 "."
        let translation = ReadingTranslatedUnit(segments: [
            Segment(piece: 0, text: "보기 "), Segment(piece: 1, text: "굵게"), Segment(piece: 2, text: " 그리고 "),
            Segment(piece: 3, text: "메모"), Segment(piece: 4, text: ".")
        ])
        let translated = model.translated([0: translation])
        #expect(Self.outline(Self.firstInlines(translated))
            == "보기 <strong>굵게</> 그리고 [메모](https://example.org/n).")
    }

    @Test func translationApply_reorderedRuns() {
        let model = Self.model("The reader shows **saved documents** as [the note](https://example.org/n) says.")
        // Pieces: 0 "The reader shows ", 1 "saved documents", 2 " as ", 3 "the note", 4 " says."
        let translation = ReadingTranslatedUnit(segments: [
            Segment(piece: 3, text: "메모에"), Segment(piece: 2, text: " 따르면 "), Segment(piece: 0, text: "리더는 "),
            Segment(piece: 1, text: "저장된 문서를"), Segment(piece: 0, text: " 표시합니다"), Segment(piece: 4, text: ".")
        ])
        let translated = model.translated([0: translation])
        #expect(Self.outline(Self.firstInlines(translated))
            == "[메모에](https://example.org/n) 따르면 리더는 <strong>저장된 문서를</> 표시합니다.")
    }

    @Test func translationApply_placeholders() {
        let model = Self.model("Call `render(doc)` where $x^2$ is the cost[^1].\n\n[^1]: Note.")
        let unit = model.translationUnits[0]
        let fixed = unit.fixedPieces
        #expect(fixed.map { unit.pieces[$0].text } == ["render(doc)", "x^2", "⟦1⟧"])
        let translation = ReadingTranslatedUnit(segments: [
            Segment(piece: fixed[1], text: "x^2"), Segment(piece: nil, text: "가 비용인 "),
            Segment(piece: fixed[0], text: "render(doc)"), Segment(piece: nil, text: "를 호출"),
            Segment(piece: fixed[2], text: "⟦1⟧"), Segment(piece: nil, text: ".")
        ])
        #expect(unit.accepts(translation))
        #expect(Self.outline(Self.firstInlines(model.translated([0: translation])))
            == "$x^2$가 비용인 `render(doc)`를 호출[^1].")
    }

    @Test func translationApply_lostRuns() {
        let model = Self.model("Call `render(doc)` **now**.")
        let unit = model.translationUnits[0]
        let original = Self.outline(Self.firstInlines(model))
        // Formatting lost: the text shows without the style.
        let unformatted = ReadingTranslatedUnit(segments: [
            Segment(piece: unit.fixedPieces[0], text: "render(doc)"), Segment(piece: nil, text: "를 지금 호출.")
        ])
        #expect(Self.outline(Self.firstInlines(model.translated([0: unformatted]))) == "`render(doc)`를 지금 호출.")
        // Fixed piece missing, changed, or repeated: the original stays.
        let missing = ReadingTranslatedUnit(segments: [Segment(piece: nil, text: "지금 호출.")])
        let changed = ReadingTranslatedUnit(segments: [Segment(piece: unit.fixedPieces[0], text: "렌더(문서)")])
        let repeated = ReadingTranslatedUnit(segments: [
            Segment(piece: unit.fixedPieces[0], text: "render(doc)"), Segment(piece: nil, text: " "),
            Segment(piece: unit.fixedPieces[0], text: "render(doc)")
        ])
        for translation in [missing, changed, repeated] {
            #expect(!unit.accepts(translation))
            #expect(Self.outline(Self.firstInlines(model.translated([0: translation]))) == original)
        }
    }

    @Test func translationApply_plain() throws {
        let model = Self.model("Call `render(doc)` where $x^2$ is **the cost**.")
        let unit = model.translationUnits[0]
        let translation = try #require(ReadingTranslatedUnit(plain: "x^2가 비용인 render(doc)를 호출하십시오.", of: unit))
        #expect(Self.outline(Self.firstInlines(model.translated([0: translation])))
            == "$x^2$가 비용인 `render(doc)`를 호출하십시오.")
        #expect(ReadingTranslatedUnit(plain: "비용인 render(doc)를 호출하십시오.", of: unit) == nil)
        #expect(ReadingTranslatedUnit(plain: "render(doc) x^2 render(doc)", of: unit) == nil)
    }

    @Test func translationApply_plainWithoutFixedPieces() throws {
        let model = Self.model("Just **words** here.")
        let unit = model.translationUnits[0]
        let translation = try #require(ReadingTranslatedUnit(plain: "그냥 낱말입니다.", of: unit))
        #expect(Self.outline(Self.firstInlines(model.translated([0: translation]))) == "그냥 낱말입니다.")
    }

    @Test func translationApply_partial() {
        let model = Self.model("One.\n\nTwo.\n\nThree.")
        let translated = model.translated([1: ReadingTranslatedUnit(segments: [Segment(piece: 0, text: "둘.")])])
        let texts = translated.blocks.map { block -> String in
            if case let .paragraph(inlines) = block.kind { return Self.outline(inlines) }
            return ""
        }
        #expect(texts == ["One.", "둘.", "Three."])
    }

    @Test func translationApply_imageDescription() {
        let model = Self.model("![A cat](images/cat.png)")
        let translated = model.translated([0: ReadingTranslatedUnit(segments: [Segment(piece: 0, text: "고양이")])])
        #expect(Self.outline(Self.firstInlines(translated)) == "![고양이]")
    }

    @Test func translationApply_keepsStructure() {
        let markdown = """
        # Title

        Text with **bold**, `code` and a break\\
        after it.

        1. One
        2. Two
           - Nested

        > Quote [link](https://example.org)

        | A | B |
        | --- | --- |
        | 1 | two |

        ![Alt](images/a.png)
        Caption text.

        ```
        code
        ```
        """
        let model = Self.model(markdown)
        var translations: [Int: ReadingTranslatedUnit] = [:]
        for unit in model.translationUnits {
            let segments = unit.pieces.indices.map { index in
                Segment(piece: index, text: unit.pieces[index].isFixed ? unit.pieces[index].text : "가")
            }
            translations[unit.id] = ReadingTranslatedUnit(segments: segments)
        }
        let translated = model.translated(translations)
        #expect(Self.shape(translated.blocks) == Self.shape(model.blocks))
        #expect(translated.markdown == model.markdown)
        #expect(translated != model)
        #expect(translated.translationUnits.count == model.translationUnits.count)
        #expect(model.translated([:]) == model)
    }

    @Test func translatedUnit_readsAttributedRuns() {
        let unit = Self.model("Plain **bold** text.").translationUnits[0]
        var target = AttributedString()
        for (piece, text) in [(1, "굵은"), (0, " 평범한"), (0, " 글"), (2, ".")] {
            var run = AttributedString(text)
            run[ReadingTranslationPieceAttribute.self] = piece
            target += run
        }
        target += AttributedString("!")
        let translation = ReadingTranslatedUnit(attributed: target)
        #expect(translation.segments == [
            Segment(piece: 1, text: "굵은"), Segment(piece: 0, text: " 평범한 글"), Segment(piece: 2, text: "."),
            Segment(piece: nil, text: "!")
        ])
        #expect(unit.accepts(translation))
    }
}
