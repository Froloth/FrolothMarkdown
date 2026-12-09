import Foundation

enum GFMHTMLRenderer {
    struct CaptionWrap {
        let firstInlineIndex: Int
        let skipBreakIndex: Int?
        let imageID: Int?
    }

    struct ReaderHooks {
        var headingAnchors: [Int: String] = [:]
        var captionParagraphs: [Int: CaptionWrap] = [:]
        var repeatedCaptionImageIDs: Set<Int> = []
        var sanitizeHTML: ((Int, String) -> String)?
        var resolveLinkURL: ((String) -> String)?
        var omitImages: Bool = false
        var replaceImage: ((Int, String) -> ImageAction)?

        enum ImageAction {
            case address(String)
            case rawHTML(String)
        }
    }

    private static let tagFilterNames: Set<String> = [
        "title", "textarea", "style", "xmp", "iframe", "noembed", "noframes", "script", "plaintext"
    ]

    // ASCII URL characters kept unescaped in rendered `href`/`src` attributes.
    private static let hrefSafeTable: [Bool] = {
        var table = [Bool](repeating: false, count: 256)
        let safeASCII = Array(
            "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-_.+!*(),%#@?=;:/,$~".utf8
        )
        for b in safeASCII {
            table[Int(b)] = true
        }
        return table
    }()

    static func render(
        _ document: GFMDocument,
        options: GFMOptions,
        hooks: ReaderHooks? = nil
    ) -> String {
        var renderer = State(options: options, hooks: hooks)
        renderer.renderDocument(document)
        return renderer.output
    }

    static func escapeHTML(_ text: String) -> String {
        let bytes = Array(text.utf8)
        guard bytes.contains(where: { $0 == 0x26 || $0 == 0x3C || $0 == 0x3E || $0 == 0x22 }) else {
            return text
        }
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count + 16)
        for b in bytes {
            switch b {
            case 0x26: out.append(contentsOf: Array("&amp;".utf8))
            case 0x3C: out.append(contentsOf: Array("&lt;".utf8))
            case 0x3E: out.append(contentsOf: Array("&gt;".utf8))
            case 0x22: out.append(contentsOf: Array("&quot;".utf8))
            default: out.append(b)
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    static func escapeHref(_ text: String) -> String {
        let hexDigits = Array("0123456789ABCDEF".utf8)
        var out: [UInt8] = []
        let bytes = Array(text.utf8)
        out.reserveCapacity(bytes.count)
        for b in bytes {
            if hrefSafeTable[Int(b)] {
                out.append(b)
            } else if b == UInt8(ascii: "&") {
                out.append(contentsOf: Array("&amp;".utf8))
            } else if b == UInt8(ascii: "'") {
                out.append(contentsOf: Array("&#x27;".utf8))
            } else {
                out.append(UInt8(ascii: "%"))
                out.append(hexDigits[Int((b >> 4) & 0xF)])
                out.append(hexDigits[Int(b & 0xF)])
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    static func filterDisallowedHTMLTags(_ html: String) -> String {
        let bytes = Array(html.utf8)
        guard bytes.contains(UInt8(ascii: "<")) else { return html }
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var i = 0
        while i < bytes.count {
            if bytes[i] == UInt8(ascii: "<"),
               let match = matchTagFilterTag(in: bytes, at: i),
               match {
                out.append(contentsOf: Array("&lt;".utf8))
                i += 1
            } else {
                out.append(bytes[i])
                i += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func matchTagFilterTag(in bytes: [UInt8], at ltIndex: Int) -> Bool? {
        var cursor = ltIndex + 1
        if cursor < bytes.count && bytes[cursor] == UInt8(ascii: "/") {
            cursor += 1
        }
        let nameStart = cursor
        while cursor < bytes.count && GFMUnicode.isASCIIAlpha(bytes[cursor]) {
            cursor += 1
        }
        guard cursor > nameStart else { return nil }
        let name = String(decoding: bytes[nameStart..<cursor], as: UTF8.self).lowercased()
        guard tagFilterNames.contains(name) else { return nil }
        if cursor == bytes.count { return true }
        let next = bytes[cursor]
        return GFMUnicode.isASCIIWhitespace(next) || next == UInt8(ascii: ">") || next == UInt8(ascii: "/")
    }

    private struct State {
        let options: GFMOptions
        let hooks: ReaderHooks?
        var output = ""
        var keptAddressImages: Set<Int> = []

        mutating func cr() {
            if !output.isEmpty && !output.hasSuffix("\n") {
                output.append("\n")
            }
        }

        mutating func renderDocument(_ doc: GFMDocument) {
            renderBlocks(doc.blocks, inTightList: false, footnoteBackrefs: nil)
            if !doc.footnotes.isEmpty {
                cr()
                output.append("<section class=\"footnotes\" data-footnotes>\n<ol>\n")
                for fn in doc.footnotes {
                    renderFootnoteDefinition(fn)
                }
                output.append("</ol>\n</section>\n")
            }
        }

        mutating func renderFootnoteDefinition(_ fn: GFMFootnoteDefinition) {
            let escapedLabel = GFMHTMLRenderer.escapeHref(fn.label)
            output.append("<li id=\"fn-\(escapedLabel)\">\n")
            let backrefs = renderFootnoteBackrefHTML(fn)
            if case .paragraph? = fn.blocks.last?.kind {
                renderBlocks(fn.blocks, inTightList: false, footnoteBackrefs: backrefs)
            } else {
                renderBlocks(fn.blocks, inTightList: false, footnoteBackrefs: nil)
                if !backrefs.isEmpty {
                    cr()
                    output.append(backrefs)
                    output.append("\n")
                }
            }
            output.append("</li>\n")
        }

        private func renderFootnoteBackrefHTML(_ fn: GFMFootnoteDefinition) -> String {
            guard fn.referenceCount > 0 else { return "" }
            let escapedLabel = GFMHTMLRenderer.escapeHref(fn.label)
            var parts: [String] = []
            parts.append(
                "<a href=\"#fnref-\(escapedLabel)\" class=\"footnote-backref\" "
                + "data-footnote-backref data-footnote-backref-idx=\"\(fn.number)\" "
                + "aria-label=\"Back to reference \(fn.number)\">↩</a>"
            )
            if fn.referenceCount > 1 {
                for occ in 2...fn.referenceCount {
                    parts.append(
                        "<a href=\"#fnref-\(escapedLabel)-\(occ)\" class=\"footnote-backref\" "
                        + "data-footnote-backref data-footnote-backref-idx=\"\(fn.number)-\(occ)\" "
                        + "aria-label=\"Back to reference \(fn.number)-\(occ)\">↩"
                        + "<sup class=\"footnote-ref\">\(occ)</sup></a>"
                    )
                }
            }
            return parts.joined(separator: " ")
        }

        mutating func renderBlocks(_ blocks: [GFMBlock], inTightList: Bool, footnoteBackrefs: String?) {
            for (idx, block) in blocks.enumerated() {
                let isLastFootnotePara = (footnoteBackrefs != nil && idx == blocks.count - 1)
                renderBlock(block, inTightList: inTightList, trailingFootnoteBackrefs: isLastFootnotePara ? footnoteBackrefs : nil)
            }
        }

        mutating func renderBlock(_ block: GFMBlock, inTightList: Bool, trailingFootnoteBackrefs: String?) {
            switch block.kind {
            case let .paragraph(inlines):
                if !inTightList {
                    cr()
                    output.append("<p>")
                }
                renderParagraphInlines(blockID: block.id, inlines: inlines)
                if let backrefs = trailingFootnoteBackrefs, !backrefs.isEmpty {
                    output.append(" ")
                    output.append(backrefs)
                }
                if !inTightList {
                    output.append("</p>\n")
                }

            case let .heading(level, inlines):
                cr()
                if let anchor = hooks?.headingAnchors[block.id] {
                    output.append("<h\(level) id=\"\(anchor)\">")
                } else {
                    output.append("<h\(level)>")
                }
                renderInlines(inlines)
                output.append("</h\(level)>\n")

            case let .blockQuote(children):
                cr()
                output.append("<blockquote>\n")
                renderBlocks(children, inTightList: false, footnoteBackrefs: nil)
                cr()
                output.append("</blockquote>\n")

            case let .list(list):
                cr()
                if list.isOrdered {
                    if list.start != 1 {
                        output.append("<ol start=\"\(list.start)\">\n")
                    } else {
                        output.append("<ol>\n")
                    }
                } else {
                    output.append("<ul>\n")
                }
                for item in list.items {
                    cr()
                    output.append("<li>")
                    if let task = item.taskState {
                        if task == .checked {
                            output.append("<input type=\"checkbox\" checked=\"\" disabled=\"\" /> ")
                        } else {
                            output.append("<input type=\"checkbox\" disabled=\"\" /> ")
                        }
                    }
                    renderBlocks(item.blocks, inTightList: list.isTight, footnoteBackrefs: nil)
                    output.append("</li>\n")
                }
                output.append(list.isOrdered ? "</ol>\n" : "</ul>\n")

            case let .codeBlock(info, literal, _):
                cr()
                if let info, !info.isEmpty {
                    let firstTag = info.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init) ?? ""
                    if !firstTag.isEmpty {
                        output.append("<pre><code class=\"language-\(GFMHTMLRenderer.escapeHTML(firstTag))\">")
                    } else {
                        output.append("<pre><code>")
                    }
                } else {
                    output.append("<pre><code>")
                }
                output.append(GFMHTMLRenderer.escapeHTML(literal))
                output.append("</code></pre>\n")

            case let .htmlBlock(literal, _):
                cr()
                if let sanitize = hooks?.sanitizeHTML {
                    output.append(sanitize(block.id, literal))
                } else if !options.contains(.unsafe) {
                    output.append("<!-- raw HTML omitted -->")
                } else if options.contains(.tagFilter) {
                    output.append(GFMHTMLRenderer.filterDisallowedHTMLTags(literal))
                } else {
                    output.append(literal)
                }
                cr()

            case .thematicBreak:
                cr()
                output.append("<hr />\n")

            case let .table(table):
                cr()
                output.append("<table>\n")
                let headerRows = table.rows.filter(\.isHeader)
                let bodyRows = table.rows.filter { !$0.isHeader }
                if !headerRows.isEmpty {
                    output.append("<thead>\n")
                    for row in headerRows {
                        renderTableRow(row, alignments: table.alignments, cellTag: "th")
                    }
                    output.append("</thead>\n")
                }
                if !bodyRows.isEmpty {
                    output.append("<tbody>\n")
                    for row in bodyRows {
                        renderTableRow(row, alignments: table.alignments, cellTag: "td")
                    }
                    output.append("</tbody>\n")
                }
                output.append("</table>\n")
            }
        }

        mutating func renderTableRow(_ row: GFMTableRow, alignments: [GFMTableAlignment], cellTag: String) {
            output.append("<tr>\n")
            for (idx, cell) in row.cells.enumerated() {
                let alignment = idx < alignments.count ? alignments[idx] : .none
                switch alignment {
                case .left: output.append("<\(cellTag) align=\"left\">")
                case .center: output.append("<\(cellTag) align=\"center\">")
                case .right: output.append("<\(cellTag) align=\"right\">")
                case .none: output.append("<\(cellTag)>")
                }
                renderInlines(cell.inlines)
                output.append("</\(cellTag)>\n")
            }
            output.append("</tr>\n")
        }

        mutating func renderParagraphInlines(blockID: Int, inlines: [GFMInline]) {
            guard let caption = hooks?.captionParagraphs[blockID] else {
                renderInlines(inlines)
                return
            }
            for (idx, inline) in inlines.enumerated() {
                if idx == caption.skipBreakIndex {
                    continue
                }
                if idx == caption.firstInlineIndex {
                    let isAriaHidden: Bool
                    if let imageID = caption.imageID,
                       hooks?.repeatedCaptionImageIDs.contains(imageID) == true,
                       keptAddressImages.contains(imageID) {
                        isAriaHidden = true
                    } else {
                        isAriaHidden = false
                    }
                    output.append(isAriaHidden
                        ? "<span class=\"image-caption\" aria-hidden=\"true\">"
                        : "<span class=\"image-caption\">")
                }
                renderInline(inline)
            }
            output.append("</span>")
        }

        private struct InlineRenderFrame {
            let inlines: [GFMInline]
            var index: Int
            let parentIsStrong: Bool
            let closingTag: String
        }

        mutating func renderInlines(_ inlines: [GFMInline]) {
            guard !inlines.isEmpty else { return }
            var stack: [InlineRenderFrame] = [
                InlineRenderFrame(inlines: inlines, index: 0, parentIsStrong: false, closingTag: "")
            ]
            while !stack.isEmpty {
                let topIdx = stack.count - 1
                let itemIdx = stack[topIdx].index
                if itemIdx >= stack[topIdx].inlines.count {
                    let closing = stack.removeLast().closingTag
                    if !closing.isEmpty {
                        output.append(closing)
                    }
                    continue
                }
                stack[topIdx].index = itemIdx + 1
                let inline = stack[topIdx].inlines[itemIdx]
                let inStrong = stack[topIdx].parentIsStrong

                switch inline.kind {
                case let .text(s):
                    output.append(GFMHTMLRenderer.escapeHTML(s))

                case .softBreak:
                    output.append("\n")

                case .lineBreak:
                    output.append("<br />\n")

                case let .code(s):
                    output.append("<code>\(GFMHTMLRenderer.escapeHTML(s))</code>")

                case let .htmlInline(raw):
                    if let sanitize = hooks?.sanitizeHTML {
                        output.append(sanitize(inline.id, raw))
                    } else if !options.contains(.unsafe) {
                        output.append("<!-- raw HTML omitted -->")
                    } else if options.contains(.tagFilter) {
                        output.append(GFMHTMLRenderer.filterDisallowedHTMLTags(raw))
                    } else {
                        output.append(raw)
                    }

                case let .emphasis(children):
                    output.append("<em>")
                    stack.append(InlineRenderFrame(inlines: children, index: 0, parentIsStrong: false, closingTag: "</em>"))

                case let .strong(children):
                    if !inStrong { output.append("<strong>") }
                    stack.append(InlineRenderFrame(
                        inlines: children, index: 0, parentIsStrong: true, closingTag: inStrong ? "" : "</strong>"
                    ))

                case let .strikethrough(children):
                    output.append("<del>")
                    stack.append(InlineRenderFrame(inlines: children, index: 0, parentIsStrong: false, closingTag: "</del>"))

                case let .link(destination, title, children):
                    let resolvedURL: String
                    if let resolver = hooks?.resolveLinkURL {
                        resolvedURL = resolver(destination)
                    } else if !options.contains(.unsafe) && GFMScanners.isDangerousURL(destination) {
                        resolvedURL = ""
                    } else {
                        resolvedURL = destination
                    }
                    output.append("<a href=\"\(GFMHTMLRenderer.escapeHref(resolvedURL))\"")
                    if let title, !title.isEmpty {
                        output.append(" title=\"\(GFMHTMLRenderer.escapeHTML(title))\"")
                    }
                    output.append(">")
                    stack.append(InlineRenderFrame(inlines: children, index: 0, parentIsStrong: false, closingTag: "</a>"))

                case let .image(destination, title, children, _):
                    if hooks?.omitImages == true {
                        continue
                    }
                    let srcURL: String
                    if let replace = hooks?.replaceImage {
                        switch replace(inline.id, destination) {
                        case let .address(address):
                            keptAddressImages.insert(inline.id)
                            srcURL = address
                        case let .rawHTML(html):
                            output.append(html)
                            continue
                        }
                    } else if !options.contains(.unsafe) && GFMScanners.isDangerousURL(destination) {
                        srcURL = ""
                    } else {
                        srcURL = destination
                    }
                    output.append("<img src=\"\(GFMHTMLRenderer.escapeHref(srcURL))\"")
                    output.append(" alt=\"\(GFMHTMLRenderer.escapeHTML(flattenedAltText(children)))\"")
                    if let title, !title.isEmpty {
                        output.append(" title=\"\(GFMHTMLRenderer.escapeHTML(title))\"")
                    }
                    output.append(" />")

                case let .footnoteReference(label, number, occurrence):
                    let escapedLabel = GFMHTMLRenderer.escapeHref(label)
                    let suffix = occurrence > 1 ? "-\(occurrence)" : ""
                    output.append(
                        "<sup class=\"footnote-ref\"><a href=\"#fn-\(escapedLabel)\" "
                        + "id=\"fnref-\(escapedLabel)\(suffix)\" data-footnote-ref>\(number)</a></sup>"
                    )
                }
            }
        }

        mutating func renderInline(_ inline: GFMInline) {
            renderInlines([inline])
        }

        private func flattenedAltText(_ inlines: [GFMInline]) -> String {
            var text = ""
            var stack: [(inlines: [GFMInline], index: Int)] = [(inlines, 0)]
            while !stack.isEmpty {
                let topIdx = stack.count - 1
                let idx = stack[topIdx].index
                if idx >= stack[topIdx].inlines.count {
                    stack.removeLast()
                    continue
                }
                stack[topIdx].index = idx + 1
                let inline = stack[topIdx].inlines[idx]
                switch inline.kind {
                case let .text(s), let .code(s):
                    text.append(s)
                case .softBreak, .lineBreak:
                    text.append("\n")
                case let .emphasis(ch), let .strong(ch), let .strikethrough(ch),
                     let .link(_, _, ch), let .image(_, _, ch, _):
                    stack.append((ch, 0))
                case .htmlInline, .footnoteReference:
                    break
                }
            }
            return text
        }
    }
}
