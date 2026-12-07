import cmark_gfm
import cmark_gfm_extensions
import Foundation

extension ReadingMarkdown {
    /// What the caller puts in place of an image.
    public enum ImageReplacement: Sendable, Equatable {
        /// Keep the image and load it from this address.
        case address(String)
        /// Show this HTML in place of the image.
        case html(String)
    }

    /// Where the HTML conversion ended.
    public enum HTMLOutcome: Sendable, Equatable {
        case rendered
        /// The parser could not be created.
        case allocateFailed
        /// The parser returned no document.
        case parseFailed
        /// The document could not be written as HTML.
        case renderFailed
    }

    public struct HTML: Sendable, Equatable {
        /// The converted body. After a failure it is the escaped Markdown.
        public let text: String
        public let outcome: HTMLOutcome
    }

    /// Converts body Markdown to HTML.
    ///
    /// Raw HTML keeps only the allow-listed tags. A link keeps only an `http` or `https` destination.
    /// - Parameters:
    ///   - baseURL: The original page address. Relative link destinations resolve against it.
    ///   - omittingImages: Removes every image. `image` is not called then.
    ///   - image: Decides what replaces each image. It receives the image destination as written.
    public static func html(
        _ markdown: String, baseURL: URL?, omittingImages: Bool, confirmedCaptions: Set<String>? = nil,
        tableOfContents: (([ReadingHeading]) -> Void)? = nil, image: (String) -> ImageReplacement
    ) -> HTML {
        _ = extensionsRegistered
        let options = Int32(CMARK_OPT_UNSAFE | CMARK_OPT_FOOTNOTES)
        guard let parser = cmark_parser_new(options) else {
            return HTML(text: escape(markdown), outcome: .allocateFailed)
        }
        defer { cmark_parser_free(parser) }
        for name in readingExtensions {
            cmark_parser_attach_syntax_extension(parser, cmark_find_syntax_extension(name))
        }
        let protected = protectingMath(markdown)
        protected.text.withCString { cmark_parser_feed(parser, $0, protected.text.utf8.count) }
        guard let root = cmark_parser_finish(parser) else {
            return HTML(text: escape(markdown), outcome: .parseFailed)
        }
        defer { cmark_node_free(root) }
        correctTaskStates(in: root, markdown: protected.text)
        let repeatedCaptions = confirmedCaptions.map { ReadingImageCaptions(root: root, confirmed: $0).decorateHTML() }
            ?? [:]
        let rawHTML = ReadingHTML(root: root, baseURL: baseURL)
        let headings = tableOfContents.map { _ in
            ReadingNodeConverter(math: protected, locateImage: { _ in nil }, baseURL: baseURL,
                                 rawHTML: rawHTML, imageCaptions: [:]).anchorHeadings(in: root)
        }
        sanitizeChildren(
            of: root, rawHTML: rawHTML,
            baseURL: baseURL, omittingImages: omittingImages
        ) { node in
            let replacement = image(String(cString: cmark_node_get_url(node)))
            if case .address = replacement, let caption = repeatedCaptions[node] {
                cmark_node_set_on_enter(caption, "<span class=\"image-caption\" aria-hidden=\"true\">")
            }
            return replacement
        }
        guard let html = cmark_render_html(root, options, cmark_parser_get_syntax_extensions(parser)) else {
            return HTML(text: escape(markdown), outcome: .renderFailed)
        }
        defer { free(html) }
        var text = String(cString: html)
        if let headings {
            tableOfContents?(headings)
            text = text.replacing(#/<(h[1-6])><span data-reader-anchor="(heading-[0-9]+)"></span>/#) {
                "<\($0.1) id=\"\($0.2)\">"
            }
        }
        return HTML(text: text, outcome: .rendered)
    }

    private static func sanitizeChildren(
        of parent: UnsafeMutablePointer<cmark_node>, rawHTML: ReadingHTML, baseURL: URL?,
        omittingImages: Bool, image: (ReadingNode) -> ImageReplacement
    ) {
        var child = cmark_node_first_child(parent)
        while let node = child {
            child = cmark_node_next(node)
            sanitizeChildren(
                of: node, rawHTML: rawHTML, baseURL: baseURL, omittingImages: omittingImages, image: image
            )
            switch cmark_node_get_type(node) {
            case CMARK_NODE_HTML_BLOCK, CMARK_NODE_HTML_INLINE:
                cmark_node_set_literal(node, rawHTML.sanitizeHTML(node))
            case CMARK_NODE_LINK:
                let destination = webURL(String(cString: cmark_node_get_url(node)), relativeTo: baseURL)
                cmark_node_set_url(node, destination?.absoluteString ?? "")
            case CMARK_NODE_IMAGE:
                if omittingImages {
                    cmark_node_free(node)
                } else {
                    replaceImage(node, with: image(node))
                }
            default:
                break
            }
        }
    }

    private static func replaceImage(_ node: UnsafeMutablePointer<cmark_node>, with replacement: ImageReplacement) {
        switch replacement {
        case let .address(address):
            cmark_node_set_url(node, address)
        case let .html(html):
            guard let inline = cmark_node_new(CMARK_NODE_HTML_INLINE) else {
                cmark_node_set_url(node, "")
                return
            }
            cmark_node_set_literal(inline, html)
            cmark_node_replace(node, inline)
            cmark_node_free(node)
        }
    }
}
