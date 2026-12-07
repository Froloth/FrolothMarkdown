import cmark_gfm
import cmark_gfm_extensions
import Foundation

extension ReadingMarkdown {
    /// The text of `markdown` without its formatting. White space runs become one space.
    public static func plainText(_ markdown: String) -> String {
        plainTexts(markdown, excludingLeadingHeading: false).search
    }

    /// Search text and the prose used to estimate reading time, from one parse.
    public static func plainTexts(
        _ markdown: String, excludingLeadingHeading: Bool
    ) -> (search: String, prose: String) {
        guard !markdown.isEmpty, let parser = cmark_parser_new(CMARK_OPT_FOOTNOTES) else { return ("", "") }
        defer { cmark_parser_free(parser) }
        _ = extensionsRegistered
        for name in readingExtensions {
            cmark_parser_attach_syntax_extension(parser, cmark_find_syntax_extension(name))
        }
        markdown.withCString { cmark_parser_feed(parser, $0, markdown.utf8.count) }
        guard let root = cmark_parser_finish(parser) else { return ("", "") }
        defer { cmark_node_free(root) }
        return plainTexts(in: root, excludingLeadingHeading: excludingLeadingHeading)
    }

    private static func plainTexts(
        in root: UnsafeMutablePointer<cmark_node>, excludingLeadingHeading: Bool
    ) -> (search: String, prose: String) {
        guard let iterator = cmark_iter_new(root) else { return ("", "") }
        defer { cmark_iter_free(iterator) }

        let excludedHeading = excludingLeadingHeading ? cmark_node_first_child(root) : nil
        var insideExcludedHeading = false
        var search = ""
        var prose = ""
        var event = cmark_iter_next(iterator)
        while event != CMARK_EVENT_DONE {
            defer { event = cmark_iter_next(iterator) }
            guard let node = cmark_iter_get_node(iterator) else { continue }
            let type = cmark_node_get_type(node)
            if node == excludedHeading, type == CMARK_NODE_HEADING {
                insideExcludedHeading = event == CMARK_EVENT_ENTER
            }
            guard let part = textPart(of: node, event: event, type: type) else { continue }
            search += part.text
            if !insideExcludedHeading {
                prose += part.isCodeBlock ? " " : part.text
            }
        }
        return (search.split(whereSeparator: \.isWhitespace).joined(separator: " "), prose)
    }

    private static func textPart(
        of node: UnsafeMutablePointer<cmark_node>, event: cmark_event_type, type: cmark_node_type
    ) -> (text: String, isCodeBlock: Bool)? {
        switch (event, type) {
        case (CMARK_EVENT_ENTER, CMARK_NODE_TEXT), (CMARK_EVENT_ENTER, CMARK_NODE_CODE):
            return (String(cString: cmark_node_get_literal(node)), false)
        case (CMARK_EVENT_ENTER, CMARK_NODE_CODE_BLOCK):
            return (" " + String(cString: cmark_node_get_literal(node)) + " ", true)
        case (CMARK_EVENT_ENTER, CMARK_NODE_HTML_BLOCK):
            let html = String(cString: cmark_node_get_literal(node))
            return (" " + ReadingHTML.plainText(html) + " ", html.prefixMatch(of: #/(?i)\s*<pre(?=[\s>])/#) != nil)
        case (CMARK_EVENT_ENTER, CMARK_NODE_HTML_INLINE):
            return (ReadingHTML.plainText(String(cString: cmark_node_get_literal(node))), false)
        case (CMARK_EVENT_ENTER, CMARK_NODE_LINEBREAK), (CMARK_EVENT_ENTER, CMARK_NODE_SOFTBREAK),
             (CMARK_EVENT_EXIT, CMARK_NODE_PARAGRAPH), (CMARK_EVENT_EXIT, CMARK_NODE_HEADING):
            return (" ", false)
        case (CMARK_EVENT_EXIT, _) where String(cString: cmark_node_get_type_string(node)) == "table_cell":
            return (" ", false)
        default: return nil
        }
    }

    static func captionText(from first: ReadingNode) -> (text: String, hasLink: Bool)? {
        var text = ""
        var hasLink = false
        var sibling: ReadingNode? = first
        while let node = sibling {
            sibling = cmark_node_next(node)
            guard let iterator = cmark_iter_new(node) else { return nil }
            defer { cmark_iter_free(iterator) }
            var event = cmark_iter_next(iterator)
            while event != CMARK_EVENT_DONE {
                defer { event = cmark_iter_next(iterator) }
                guard let part = cmark_iter_get_node(iterator) else { continue }
                let type = cmark_node_get_type(part)
                if type == CMARK_NODE_IMAGE || type == CMARK_NODE_HTML_INLINE { return nil }
                if type == CMARK_NODE_LINK || type == CMARK_NODE_FOOTNOTE_REFERENCE { hasLink = true }
                text += textPart(of: part, event: event, type: type)?.text ?? ""
            }
        }
        return (normalizedCaption(text), hasLink)
    }

    static func normalizedCaption(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Produces the text used to match an HTML caption against a Markdown image caption.
    public static func normalizedCaption(html: String) -> String {
        normalizedCaption(ReadingHTML.plainText(html))
    }

    /// The step of `rewritingImages` that failed.
    public enum RewriteFailure: Error, Sendable, Equatable {
        /// The parser or the tree iterator could not be created.
        case allocate
        /// The parser returned no document.
        case parse
        /// The document could not be written as Markdown.
        case render
    }

    /// Changes image destinations and writes the document as CommonMark again.
    /// - Parameter destination: Receives each image destination as written. It returns the new destination,
    ///   or `nil` to keep the image.
    /// - Returns: The rewritten Markdown, or `nil` when no destination changed.
    public static func rewritingImages(
        in markdown: String, destination: (String) -> String?
    ) throws(RewriteFailure) -> String? {
        _ = extensionsRegistered
        guard let parser = cmark_parser_new(0) else { throw .allocate }
        defer { cmark_parser_free(parser) }
        for name in ["table", "strikethrough", "autolink"] {
            cmark_parser_attach_syntax_extension(parser, cmark_find_syntax_extension(name))
        }
        markdown.withCString { cmark_parser_feed(parser, $0, markdown.utf8.count) }
        guard let root = cmark_parser_finish(parser) else { throw .parse }
        defer { cmark_node_free(root) }
        guard let iterator = cmark_iter_new(root) else { throw .allocate }
        defer { cmark_iter_free(iterator) }
        var changed = false
        while cmark_iter_next(iterator) != CMARK_EVENT_DONE {
            guard cmark_iter_get_event_type(iterator) == CMARK_EVENT_ENTER,
                  let node = cmark_iter_get_node(iterator),
                  cmark_node_get_type(node) == CMARK_NODE_IMAGE else { continue }
            if let replacement = destination(String(cString: cmark_node_get_url(node))) {
                cmark_node_set_url(node, replacement)
                changed = true
            }
        }
        guard changed else { return nil }
        guard let rendered = cmark_render_commonmark(root, 0, 0) else { throw .render }
        defer { free(rendered) }
        return String(cString: rendered)
    }
}
