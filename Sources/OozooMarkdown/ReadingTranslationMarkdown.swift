import Foundation

/// A translated unit in the Markdown source: the range it replaces and the inlines that replace it.
struct ReadingTranslationReplacement {
    let range: Range<Int>
    let inlines: [ReadingInline]
    /// The unit is in a raw HTML table cell, so its text is written as HTML.
    let html: Bool
}

public extension ReadingBlocks {
    /// The Markdown source with each translated unit in place of its original text.
    ///
    /// Everything outside the units stays byte for byte: block markup, code blocks, display math, tables,
    /// images, and link addresses. Code spans, inline math, and footnote references inside a unit are copied
    /// from the source. A unit without an accepted translation keeps its original text.
    func translatedMarkdown(_ translations: [Int: ReadingTranslatedUnit]) -> String {
        var walk = ReadingTranslationWalk(translations: translations)
        _ = walk.document(self)
        var bytes = Array(markdown.utf8)
        for replacement in walk.replacements.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            let range = replacement.range.clamped(to: 0..<bytes.count)
            let text = ReadingTranslationWriter(source: self, html: replacement.html).write(replacement.inlines)
            bytes.replaceSubrange(range, with: Array(text.utf8))
        }
        // Replacements start and end at inline boundaries, so the bytes stay valid UTF-8.
        return String(bytes: bytes, encoding: .utf8) ?? markdown
    }
}

/// Writes translated inlines as Markdown, or as HTML inside a raw HTML table.
struct ReadingTranslationWriter {
    let source: ReadingBlocks
    let html: Bool

    func write(_ inlines: [ReadingInline]) -> String {
        let text = inlines.map(write).joined()
        return html ? text : Self.escapeLineStart(text)
    }

    private func write(_ inline: ReadingInline) -> String {
        switch inline.kind {
        case let .text(text):
            return escape(text.replacingOccurrences(of: "\n", with: " "))
        case .softBreak:
            return " "
        case .lineBreak:
            return html ? "<br>" : "\\\n"
        case .code, .math, .footnoteReference, .image, .styled(.code, _):
            // Fixed content keeps its original markup.
            return source.markdown(in: inline.range)
        case let .styled(style, children):
            return wrap(children.map(write).joined(), style: style)
        case let .link(url, children):
            let inner = children.map(write).joined()
            guard let url else { return inner }
            return html
                ? "<a href=\"\(Self.escapeHTML(url.absoluteString))\">\(inner)</a>"
                : "[\(inner)](<\(url.absoluteString)>)"
        }
    }

    /// The translator often leaves a space inside a styled run ("**혜택을 **"). A Markdown delimiter next to a
    /// space or a punctuation mark does not close, so the spaces move outside and such runs use HTML tags.
    private func wrap(_ inner: String, style: ReadingInline.Style) -> String {
        let core = inner.trimmingCharacters(in: .whitespaces)
        guard !core.isEmpty else { return inner }
        let leading = String(inner.prefix { $0 == " " })
        let trailing = String(inner.reversed().prefix { $0 == " " })
        let edges = [core.unicodeScalars.first, core.unicodeScalars.last].compactMap { $0 }
        let punctuation = edges.contains { CharacterSet.punctuationCharacters.union(.symbols).contains($0) }
        let (open, close) = markers(for: style, tags: html || punctuation)
        return leading + open + core + close + trailing
    }

    private func markers(for style: ReadingInline.Style, tags: Bool) -> (String, String) {
        switch style {
        case .emphasis: tags ? ("<em>", "</em>") : ("*", "*")
        case .strong: tags ? ("<strong>", "</strong>") : ("**", "**")
        case .strikethrough: tags ? ("<del>", "</del>") : ("~~", "~~")
        case .superscript: ("<sup>", "</sup>")
        case .subscript: ("<sub>", "</sub>")
        case .code: ("<code>", "</code>")
        }
    }

    private func escape(_ text: String) -> String {
        if html { return Self.escapeHTML(text) }
        var result = ""
        for character in text {
            if "\\`*_[]<>|~$".contains(character) { result.append("\\") }
            result.append(character)
        }
        return result
    }

    static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Text that starts like block markup ("# ", "- ", "1. ") would start another block.
    static func escapeLineStart(_ text: String) -> String {
        if let first = text.first, "#+-=".contains(first) { return "\\" + text }
        if let match = text.prefixMatch(of: #/(\d+)([.)])/#) {
            return String(match.1) + "\\" + String(match.2) + text[match.range.upperBound...]
        }
        return text
    }
}
