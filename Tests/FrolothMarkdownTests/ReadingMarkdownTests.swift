import Foundation
import FrolothMarkdown
import Testing

/// The engine entry points take values and functions only. These tests pass functions that read no file.
struct ReadingMarkdownTests {
    private static func images(in model: ReadingBlocks) -> [ReadingImage] {
        model.blocks.flatMap { block -> [ReadingImage] in
            guard case let .paragraph(inlines) = block.kind else { return [] }
            return inlines.compactMap {
                if case let .image(image) = $0.kind { return image }
                return nil
            }
        }
    }

    @Test func modelRecordsWhatTheImageFunctionDecides() {
        let markdown = "![There](pictures/a.png) ![Later](pictures/b.png) ![Never](https://example.org/c.png)"
        var asked: [String] = []
        let model = ReadingBlocks(markdown: markdown, baseURL: URL(string: "https://example.org/article/")) {
            asked.append($0)
            switch $0 {
            case "pictures/a.png": return ReadingImage.Location(path: "stored/a.png", isAvailable: true)
            case "pictures/b.png": return ReadingImage.Location(path: "stored/b.png", isAvailable: false)
            default: return nil
            }
        }
        #expect(asked == ["pictures/a.png", "pictures/b.png", "https://example.org/c.png"])
        let images = Self.images(in: model)
        #expect(images.map(\.status) == [.available, .missing, .blocked])
        #expect(images.map(\.path) == ["stored/a.png", "stored/b.png", nil])
        #expect(images.map(\.link?.absoluteString)
            == [nil, "https://example.org/article/pictures/b.png", "https://example.org/c.png"])
    }

    @Test func linkedImageKeepsItsDestinationSeparateFromItsSource() throws {
        let markdown = "[![Linked badge](badge.svg)](../saved)\n\n![Plain badge](badge.svg)"
        let model = ReadingBlocks(markdown: markdown, baseURL: URL(string: "https://example.org/article/page")) { _ in
            ReadingImage.Location(path: "images/badge.svg", isAvailable: true)
        }
        let first = try #require(model.blocks.first)
        guard case let .paragraph(inlines) = first.kind, let link = inlines.first,
              case let .link(destination, label) = link.kind,
              let child = label.first, case let .image(image) = child.kind else {
            Issue.record("Expected a link with an image label")
            return
        }
        #expect(destination?.absoluteString == "https://example.org/saved")
        #expect(image.alt == "Linked badge")
        #expect(image.path == "images/badge.svg")
        #expect(image.link == nil)
        #expect(Self.images(in: model).map(\.alt) == ["Plain badge"])
    }

    @Test func htmlAsksTheCallerForEachImage() {
        let markdown = """
        ![Kept](pictures/a.png) ![Replaced](pictures/b.png) [relative](../next) [unsafe](file:///etc/hosts)

        <table><tr><td onclick="bad()">X</td></tr></table> <script>alert(1)</script>

        Math $a*b*c$ stays literal.
        """
        var asked: [String] = []
        let base = URL(string: "https://example.org/article/page")
        let result = ReadingMarkdown.html(
            markdown, baseURL: base, omittingImages: false
        ) { destination in
            asked.append(destination)
            return destination == "pictures/a.png" ? .address("app-image://a") : .html("<span>gone</span>")
        }
        #expect(result.outcome == .rendered)
        #expect(asked == ["pictures/a.png", "pictures/b.png"])
        #expect(result.text.contains(#"<img src="app-image://a" alt="Kept" />"#))
        #expect(result.text.contains("<span>gone</span>"))
        #expect(!result.text.contains("pictures/b.png"))
        #expect(result.text.contains(#"<a href="https://example.org/next">relative</a>"#))
        #expect(result.text.contains(#"<a href="">unsafe</a>"#))
        #expect(result.text.contains("<td>X</td>"))
        #expect(!result.text.contains("onclick"))
        #expect(!result.text.contains("<script"))
        #expect(result.text.contains("<code>a*b*c</code>"))

        asked = []
        let omitted = ReadingMarkdown.html(
            markdown, baseURL: base, omittingImages: true
        ) { destination in
            asked.append(destination)
            return .address(destination)
        }
        #expect(asked.isEmpty)
        #expect(!omitted.text.contains("<img"))
    }

    @Test func plainTextDropsFormatting() {
        let markdown = """
        # Title

        Some *emphasis*, `code` and a [link](https://example.org).

        | A | B |
        |---|---|
        | 1 | 2 |

        ```
        let x = 1
        ```
        """
        #expect(ReadingMarkdown.plainText(markdown) == "Title Some emphasis, code and a link. A B 1 2 let x = 1")
        #expect(ReadingMarkdown.plainText("").isEmpty)
    }

    @Test func mathProtectionDistinguishesPricesFromClosingDelimiters() {
        let prices = "Costs $10 or $20."
        #expect(ReadingMarkdown.protectingMath(prices).edits.isEmpty)
        #expect(ReadingMarkdown.protectingMath("$x$1").edits.isEmpty)
        #expect(ReadingMarkdown.protectingMath("$a\r\nb$").edits.map(\.tex) == ["a\r\nb"])
        #expect(ReadingMarkdown.protectingMath("$$x$$1").edits.map(\.tex) == ["x"])
    }

    @Test func rewritingImagesChangesOnlyWhatTheCallerReturns() throws {
        let markdown = "Text ![One](pictures/a.png) and ![Two](https://example.org/b.png).\n"
        var asked: [String] = []
        let rewritten = try ReadingMarkdown.rewritingImages(in: markdown) { destination in
            asked.append(destination)
            return destination.hasPrefix("pictures/") ? "assets/a.png" : nil
        }
        #expect(asked == ["pictures/a.png", "https://example.org/b.png"])
        #expect(rewritten == "Text ![One](assets/a.png) and ![Two](https://example.org/b.png).\n")
        #expect(try ReadingMarkdown.rewritingImages(in: markdown) { _ in nil } == nil)
    }

    @Test func webAddressesAreHTTPOnly() {
        let base = URL(string: "https://example.org/a/b")
        #expect(ReadingMarkdown.webURL("../c", relativeTo: base)?.absoluteString == "https://example.org/c")
        #expect(ReadingMarkdown.webURL("HTTP://example.org", relativeTo: nil) != nil)
        for value in ["", "file:///etc/hosts", "javascript:alert(1)", "relative", "mailto:a@example.org"] {
            #expect(ReadingMarkdown.webURL(value, relativeTo: nil) == nil, "\(value)")
        }
        #expect(ReadingMarkdown.escape(#"<a href="x">&</a>"#) == "&lt;a href=&quot;x&quot;&gt;&amp;&lt;/a&gt;")
    }

    /// ADR-0002 decisions 4 and 6: the engine reads no file, writes no log, and holds no Ribbonpage convention.
    /// The caller passes the image folder, the image address, and the placeholder as functions.
    @Test func engineHoldsNoHostConventions() throws {
        let folder = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../Sources/FrolothMarkdown").standardized
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        let expectedFiles: Set = [
            "ReadingBlocks.swift", "ReadingBlocksBuilder.swift", "ReadingBlocksNodes.swift", "ReadingFlow.swift",
            "ReadingHTML.swift", "ReadingMarkdown.swift", "ReadingMarkdownHTML.swift", "ReadingMarkdownText.swift",
            "ReadingSourceMap.swift", "ReadingTable.swift"
        ]
        #expect(expectedFiles.isSubset(of: files.map(\.lastPathComponent)))
        let hostTerms = ["ReadingDocument", "ribbonpage", "DiagnosticLog", "images/", "\"images\"",
                         "FileManager", "resourceValues", "contentsOf", "fileExists"]
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            let found = hostTerms.filter { text.range(of: $0, options: .caseInsensitive) != nil }
            #expect(found.isEmpty, "\(file.lastPathComponent) contains \(found)")
        }
    }
}
