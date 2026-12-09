import Foundation
@testable import FrolothMarkdown
import Testing

struct GFMEntitiesAndUnicodeTests {
    @Test func decodesNamedAndNumericEntities() {
        #expect(GFMEntities.table.count == 2125)
        #expect(GFMEntities.unescapeHTML("&nbsp;&amp;&copy;&ngE;") == "\u{00A0}&\u{00A9}\u{2267}\u{0338}")
        #expect(GFMEntities.unescapeHTML("&#35; &#1234; &#X22; &#xD06; &#xcab;") == "# Ӓ \" ആ ಫ")
        #expect(GFMEntities.unescapeHTML("&#0; &#xD800; &#x110000;") == "\u{FFFD} \u{FFFD} \u{FFFD}")
        #expect(GFMEntities.unescapeHTML("&copy &MadeUpEntity; &#; &#x;") == "&copy &MadeUpEntity; &#; &#x;")
        #expect(GFMEntities.unescapeBackslashesAndEntities(#"\&amp; \&copy; &ouml; \*"#) == "&amp; &copy; ö *")
        // Markdown limits vs Houdini limits
        let overflowBytes = Array("&#987654321; &#abcdef0;".utf8)
        #expect(GFMEntities.decodeEntity(in: overflowBytes, at: 0) == nil)
        #expect(GFMEntities.decodeEntity(in: overflowBytes, at: 13) == nil)
    }

    @Test func normalizesReferenceLabelsWithFullUnicodeCaseFold() {
        #expect(GFMUnicode.normalizeReferenceLabel("  Foo\t\n  BAR  ") == "foo bar")
        #expect(GFMUnicode.normalizeReferenceLabel("ẞ") == "ss")
        #expect(GFMUnicode.normalizeReferenceLabel("ß") == "ss")
        #expect(GFMUnicode.normalizeReferenceLabel("STRASSE") == "strasse")
        #expect(GFMUnicode.normalizeReferenceLabel("İ") == "i\u{0307}")
        #expect(GFMUnicode.normalizeReferenceLabel("  \t\n ") == nil)
        #expect(GFMUnicode.decodeTextReplacingNUL(Array("a\0b".utf8)[...]) == "a\u{FFFD}b")
    }

    @Test func scansBlockAndInlineConstructs() {
        let heading = Array("### Hello ###  ".utf8)
        let atx = GFMScanners.scanATXHeading(in: heading, from: 0, end: heading.count)
        #expect(atx?.level == 3)
        #expect(atx.map { String(decoding: heading[$0.contentRange], as: UTF8.self) } == "Hello")

        let setext = Array("---  ".utf8)
        #expect(GFMScanners.scanSetextHeadingUnderline(in: setext, from: 0, end: setext.count) == 2)
        let rule = Array("* * * *".utf8)
        #expect(GFMScanners.scanThematicBreak(in: rule, from: 0, end: rule.count))

        let taskUnchecked = Array("[ ] todo [x]".utf8)
        #expect(GFMScanners.scanTaskListMarker(in: taskUnchecked, from: 0, end: taskUnchecked.count) == .unchecked)
        let taskChecked = Array("[X] done".utf8)
        #expect(GFMScanners.scanTaskListMarker(in: taskChecked, from: 0, end: taskChecked.count) == .checked)

        let delim = Array("| :--- | :---: | ---: | --- |".utf8)
        #expect(GFMScanners.parseTableDelimiterRow(in: delim, start: 0, end: delim.count)
            == [.left, .center, .right, .none])

        let row = Array(#"| a\|b | `c\|d` | e\\| f |"#.utf8)
        let split = GFMScanners.splitTableRowCells(in: row, start: 0, end: row.count)
        #expect(split.hasPipe)
        #expect(split.cells.map { String(decoding: row[$0], as: UTF8.self) } == [#"a\|b"#, #"`c\|d`"#, #"e\\"#, "f"])

        #expect(GFMScanners.isDangerousURL("javascript:alert(1)"))
        #expect(GFMScanners.isDangerousURL("DATA:text/html,<script>"))
        #expect(!GFMScanners.isDangerousURL("data:image/png;base64,AAA"))
    }
}
