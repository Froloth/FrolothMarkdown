import Foundation
@testable import FrolothMarkdown
import Testing

struct GFMSpecConformanceTests {
    private struct SpecExample {
        let file: String
        let number: Int
        let section: String
        let markdown: String
        let expectedHTML: String
        let extensions: [String]
    }

    @Test func rendersHTMLAndFiltersTagsAndEscapesHref() {
        let md = """
        # Title

        - [ ] todo
        - [x] done

        | L | C | R |
        | :--- | :---: | ---: |
        | a | b | c |

        Text <script>alert(1)</script> [link](https://example.org/a'b&c "T\\"")
        """
        let doc = GFMParser.parse(md, options: [.reading, .tagFilter])
        let html = GFMHTMLRenderer.render(doc, options: [.reading, .tagFilter])
        #expect(html.contains("<input type=\"checkbox\" disabled=\"\" /> todo"))
        #expect(html.contains("<input type=\"checkbox\" checked=\"\" disabled=\"\" /> done"))
        #expect(html.contains("<th align=\"left\">L</th>"))
        #expect(html.contains("<th align=\"center\">C</th>"))
        #expect(html.contains("<th align=\"right\">R</th>"))
        #expect(html.contains("&lt;script>alert(1)&lt;/script>"))
        #expect(html.contains("href=\"https://example.org/a&#x27;b&amp;c\""))
        #expect(html.contains("title=\"T&quot;\""))
    }

    @Test func handlesPathologicalInputsInLinearTime() {
        var cases: [(String, String)] = [
            ("nested strong emph", String(repeating: "*a **a ", count: 30_000) + "b" + String(repeating: " a** a*", count: 30_000)),
            ("many emph closers", String(repeating: "a_ ", count: 30_000)),
            ("many emph openers", String(repeating: "_a ", count: 30_000)),
            ("many link closers", String(repeating: "a]", count: 30_000)),
            ("many link openers", String(repeating: "[a", count: 30_000)),
            ("mismatched openers/closers", String(repeating: "*a_ ", count: 30_000)),
            ("openers/closers mult of 3", "a**b" + String(repeating: "c* ", count: 30_000)),
            ("link openers and emph closers", String(repeating: "[ a_", count: 30_000)),
            ("pattern [ (](", String(repeating: "[ (](", count: 30_000)),
            ("pattern ![[]()", String(repeating: "![[]()", count: 30_000)),
            ("nested brackets", String(repeating: "[", count: 30_000) + "a" + String(repeating: "]", count: 30_000)),
            ("nested blockquotes", String(repeating: "> ", count: 1_000) + "a"),
            ("deeply nested lists", (0..<500).map { String(repeating: "  ", count: $0) + "* a\n" }.joined()),
            ("backticks", (1..<2_000).map { "e" + String(repeating: "`", count: $0) }.joined()),
            ("unclosed links A", String(repeating: "[a](<b", count: 20_000)),
            ("unclosed links B", String(repeating: "[a](b", count: 20_000)),
            ("unclosed <!--", "</" + String(repeating: "<!--", count: 60_000)),
            ("tables", String(repeating: "aaa\rbbb\n-\u{0B}\n", count: 10_000)),
            ("many image openers", String(repeating: "![p", count: 40_000)),
            ("many references", (0..<10_000).map { "[\($0)]: u\n" }.joined() + "[0] ")
        ]
        cases.append(("nul bytes", "abc\0de\0"))

        let clock = ContinuousClock()
        for (label, input) in cases {
            let start = clock.now
            let doc = GFMParser.parse(input, options: [.unsafe, .table, .autolink])
            let _ = GFMHTMLRenderer.render(doc, options: [.unsafe, .table, .autolink])
            let elapsed = start.duration(to: clock.now)
            #expect(elapsed < .milliseconds(500), "\(label) took \(elapsed)")
            assertValidRanges(doc, byteCount: input.utf8.count)
        }
    }

    @Test func passesOfficialSpecWhenGFMSpecDirProvided() throws {
        guard let specDir = ProcessInfo.processInfo.environment["GFM_SPEC_DIR"], !specDir.isEmpty else {
            return
        }
        let dirURL = URL(fileURLWithPath: specDir)
        let suites: [(file: String, defaultOptions: GFMOptions)] = [
            ("spec.txt", [.unsafe]),
            ("extensions.txt", [.unsafe, .table, .strikethrough, .autolink, .tasklist, .tagFilter, .footnotes]),
            ("regression.txt", [.unsafe])
        ]

        var totalPassed = 0
        var totalFailed = 0
        var failureReports: [String] = []

        for suite in suites {
            let text = try String(contentsOf: dirURL.appendingPathComponent(suite.file), encoding: .utf8)
            let examples = parseSpecExamples(text, file: suite.file)
            var suitePassed = 0
            var suiteFailed = 0

            for example in examples {
                if example.expectedHTML.trimmingCharacters(in: .whitespacesAndNewlines) == "<IGNORE>" {
                    suitePassed += 1
                    continue
                }
                var opts = suite.defaultOptions
                for ext in example.extensions {
                    switch ext {
                    case "table": opts.insert(.table)
                    case "strikethrough": opts.insert(.strikethrough)
                    case "autolink": opts.insert(.autolink)
                    case "tasklist": opts.insert(.tasklist)
                    case "tagfilter": opts.insert(.tagFilter)
                    case "footnotes": opts.insert(.footnotes)
                    default: break
                    }
                }
                let doc = GFMParser.parse(example.markdown, options: opts)
                assertValidRanges(doc, byteCount: example.markdown.utf8.count)
                let actual = GFMHTMLRenderer.render(doc, options: opts)
                    .replacingOccurrences(of: "\r\n", with: "\n")
                let expected = example.expectedHTML
                    .replacingOccurrences(of: "\r\n", with: "\n")
                if actual == expected {
                    suitePassed += 1
                } else {
                    suiteFailed += 1
                    if failureReports.count < 40 {
                        failureReports.append("""
                        [\(example.file) #\(example.number) (\(example.section)) exts=\(example.extensions)]
                        MD:  \(example.markdown.debugDescription)
                        EXP: \(expected.debugDescription)
                        ACT: \(actual.debugDescription)
                        """)
                    }
                }
            }
            totalPassed += suitePassed
            totalFailed += suiteFailed
            print("GFMSpec \(suite.file): \(suitePassed) passed, \(suiteFailed) failed (of \(examples.count))")
        }

        if totalFailed > 0 {
            Issue.record("GFMSpec failures (\(totalFailed) failed, \(totalPassed) passed):\n\(failureReports.joined(separator: "\n---\n"))")
        }
    }

    private func parseSpecExamples(_ text: String, file: String) -> [SpecExample] {
        let prefix = String(repeating: "`", count: 32) + " example"
        let fence = String(repeating: "`", count: 32)
        var examples: [SpecExample] = []
        var state = 0 // 0 text, 1 md, 2 html
        var extensions: [String] = []
        var mdLines: [String] = []
        var htmlLines: [String] = []
        var section = ""
        var number = 0

        // Preserve exact line endings from file (important for CR/CRLF regression tests).
        var rawLines: [String] = []
        var start = text.startIndex
        for idx in text.indices where text[idx] == "\n" {
            let next = text.index(after: idx)
            rawLines.append(String(text[start..<next]))
            start = next
        }
        if start < text.endIndex {
            rawLines.append(String(text[start..<text.endIndex]))
        }

        for line in rawLines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix(prefix) {
                state = 1
                let rest = String(trimmed.dropFirst(prefix.count))
                extensions = rest.split(whereSeparator: \.isWhitespace).map(String.init)
            } else if trimmed == fence {
                state = 0
                number += 1
                if !extensions.contains("disabled") {
                    examples.append(SpecExample(
                        file: file,
                        number: number,
                        section: section,
                        markdown: mdLines.joined().replacingOccurrences(of: "→", with: "\t"),
                        expectedHTML: htmlLines.joined().replacingOccurrences(of: "→", with: "\t"),
                        extensions: extensions
                    ))
                }
                mdLines.removeAll()
                htmlLines.removeAll()
            } else if trimmed == "." && state == 1 {
                state = 2
            } else if state == 1 {
                mdLines.append(line)
            } else if state == 2 {
                htmlLines.append(line)
            } else if state == 0 && line.hasPrefix("#") {
                section = line.drop(while: { $0 == "#" || $0 == " " }).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return examples
    }

    private func assertValidRanges(_ doc: GFMDocument, byteCount: Int) {
        var inlineStack: [GFMInline] = []
        var blockStack: [GFMBlock] = doc.blocks + doc.footnotes.flatMap(\.blocks)
        for fn in doc.footnotes {
            #expect(fn.range.lowerBound >= 0 && fn.range.upperBound <= byteCount)
            #expect(fn.range.lowerBound <= fn.range.upperBound)
        }
        while let block = blockStack.popLast() {
            #expect(block.range.lowerBound >= 0 && block.range.upperBound <= byteCount)
            #expect(block.range.lowerBound <= block.range.upperBound)
            switch block.kind {
            case let .paragraph(ins), let .heading(_, ins):
                inlineStack.append(contentsOf: ins)
            case let .blockQuote(ch):
                blockStack.append(contentsOf: ch)
            case let .list(list):
                for item in list.items {
                    #expect(item.range.lowerBound >= 0 && item.range.upperBound <= byteCount)
                    blockStack.append(contentsOf: item.blocks)
                }
            case let .table(table):
                for row in table.rows {
                    #expect(row.range.lowerBound >= 0 && row.range.upperBound <= byteCount)
                    for cell in row.cells {
                        #expect(cell.range.lowerBound >= 0 && cell.range.upperBound <= byteCount)
                        inlineStack.append(contentsOf: cell.inlines)
                    }
                }
            case .codeBlock, .htmlBlock, .thematicBreak:
                break
            }
        }
        while let inline = inlineStack.popLast() {
            #expect(inline.range.lowerBound >= 0 && inline.range.upperBound <= byteCount)
            #expect(inline.range.lowerBound <= inline.range.upperBound)
            switch inline.kind {
            case let .emphasis(ch), let .strong(ch), let .strikethrough(ch), let .link(_, _, ch):
                inlineStack.append(contentsOf: ch)
            case let .image(_, _, ch, syntax):
                if case let .inline(destRange, _) = syntax {
                    #expect(destRange.lowerBound >= 0 && destRange.upperBound <= byteCount)
                }
                inlineStack.append(contentsOf: ch)
            case .text, .softBreak, .lineBreak, .code, .htmlInline, .footnoteReference:
                break
            }
        }
    }
}
