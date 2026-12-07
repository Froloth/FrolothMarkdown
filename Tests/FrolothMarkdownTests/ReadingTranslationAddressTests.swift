import Foundation
import FrolothMarkdown
import Testing

struct ReadingTranslationAddressTests {
    /// Link text that is a web address stays as it is. A translator changed such text in a screen check.
    @Test func translationUnits_keepAddressLinkText() throws {
        let markdown = "See [daringfireball.net/projects/markdown/](https://daringfireball.net/projects/markdown/)"
            + " and <https://example.org/a?b=1> or [the home page](https://example.org)."
        let model = ReadingBlocks(markdown: markdown) { _ in nil }
        let unit = try #require(model.translationUnits.first)
        #expect(unit.fixedPieces.map { unit.pieces[$0].text }
            == ["daringfireball.net/projects/markdown/", "https://example.org/a?b=1"])
        #expect(unit.pieces.contains { !$0.isFixed && $0.text == "the home page" })

        let kept = ReadingTranslatedUnit(segments: unit.pieces.indices.map { index in
            let piece = unit.pieces[index]
            return ReadingTranslatedUnit.Segment(piece: index, text: piece.isFixed ? piece.text : "가")
        })
        #expect(unit.accepts(kept))
        let changed = ReadingTranslatedUnit(segments: unit.pieces.indices.map { index in
            ReadingTranslatedUnit.Segment(piece: index, text: "daaringfireball.net/projects/markdown/")
        })
        #expect(!unit.accepts(changed))
    }

    @Test func translationUnits_keepAddressText() {
        let markdown = "| Website | daringfireball.net/projects/markdown/ |\n| --- | --- |"
        let model = ReadingBlocks(markdown: markdown) { _ in nil }
        #expect(model.translationUnits.map(\.plainText) == ["Website"])
    }

    /// Two references to one footnote have the same text. The plain path matches them in order.
    @Test func translationApply_repeatedFootnoteReference() throws {
        let model = ReadingBlocks(markdown: "First[^a] and second[^a] claim.\n\n[^a]: Note.") { _ in nil }
        let unit = try #require(model.translationUnits.first)
        #expect(unit.fixedPieces.map { unit.pieces[$0].text } == ["⟦1⟧", "⟦1⟧"])
        let plain = try #require(ReadingTranslatedUnit(plain: "첫째⟦1⟧와 둘째⟦1⟧ 주장.", of: unit))
        #expect(unit.accepts(plain))
        #expect(plain.segments.compactMap(\.piece) == unit.fixedPieces)
        #expect(ReadingTranslatedUnit(plain: "첫째⟦1⟧와 둘째 주장.", of: unit) == nil)
    }

    /// A fixed run that comes back with punctuation attached keeps the fixed content and shows the rest as text.
    @Test func translationApply_fixedRunWithExtraText() throws {
        let model = ReadingBlocks(markdown: "Call `render(doc)` now.") { _ in nil }
        let unit = try #require(model.translationUnits.first)
        let fixed = try #require(unit.fixedPieces.first)
        let translation = ReadingTranslatedUnit(segments: [
            .init(piece: nil, text: "지금 "), .init(piece: fixed, text: "render(doc)를"), .init(piece: nil, text: " 호출.")
        ])
        #expect(unit.accepts(translation))
        guard case let .paragraph(inlines) = model.translated([0: translation]).blocks[0].kind else {
            Issue.record("not a paragraph")
            return
        }
        let texts = inlines.map { inline -> String in
            switch inline.kind {
            case let .text(text): text
            case let .code(code): "`\(code)`"
            default: "?"
            }
        }
        #expect(texts == ["지금 ", "`render(doc)`", "를", " 호출."])
    }

    /// The translator capitalized an address at the start of a sentence (iPhone, iOS 27.2.1).
    @Test func translationApply_capitalizedFixedRun() throws {
        let model = ReadingBlocks(markdown: "打开 https://me.developers.google.com/benefits") { _ in nil }
        let unit = try #require(model.translationUnits.first)
        let fixed = try #require(unit.fixedPieces.first)
        let formatted = ReadingTranslatedUnit(segments: [
            .init(piece: fixed, text: "Https://me.developers.google.com/benefits "), .init(piece: 0, text: "를 열어 주세요")
        ])
        #expect(unit.accepts(formatted))
        let plain = try #require(
            ReadingTranslatedUnit(plain: "Https://me.developers.google.com/benefits 를 열어 주세요", of: unit))
        #expect(unit.accepts(plain))
        #expect(plain.segments.first?.text == "https://me.developers.google.com/benefits")
    }

    @Test func translationUnits_title() throws {
        let unit = try #require(ReadingTranslationUnit(text: "Markdown *syntax* guide", id: 7))
        #expect(unit.id == 7)
        #expect(unit.plainText == "Markdown *syntax* guide")
        #expect(unit.fixedPieces.isEmpty)
        let translation = ReadingTranslatedUnit(segments: [.init(piece: 0, text: " 마크다운 문법 안내 ")])
        #expect(unit.text(of: translation) == "마크다운 문법 안내")
        #expect(ReadingTranslationUnit(text: "2026 · 42", id: 0) == nil)
        #expect(ReadingTranslationUnit(text: "Markdown", id: 0) == nil)
        #expect(ReadingTranslationUnit(text: " CommonMark ", id: 0) == nil)
        #expect(ReadingTranslationUnit(text: "Markdown syntax", id: 0) != nil)
        #expect(ReadingTranslationUnit(text: "마크다운", id: 0) != nil)
    }
}
