import cmark_gfm
import Foundation

/// Associates saved caption text with top-level image paragraphs in the shared cmark tree.
struct ReadingImageCaptions {
    struct Caption {
        let first: ReadingNode
        let image: ReadingNode
        let lineBreak: ReadingNode?
        let repeatsImageDescription: Bool
    }

    private(set) var paragraphs: [ReadingNode: Caption] = [:]

    init(root: ReadingNode, confirmed: Set<String>) {
        var child = cmark_node_first_child(root)
        while let paragraph = child {
            child = cmark_node_next(paragraph)
            guard cmark_node_get_type(paragraph) == CMARK_NODE_PARAGRAPH else { continue }
            var end = cmark_node_first_child(paragraph)
            var lastImage: ReadingNode?
            while let node = end, let image = Self.image(at: node) {
                lastImage = image
                end = cmark_node_next(node)
            }
            guard let image = lastImage else { continue }
            if let end {
                paragraphs[paragraph] = Self.caption(end, after: image, confirmed: confirmed)
            } else if let next = child, cmark_node_get_type(next) == CMARK_NODE_PARAGRAPH,
                      let first = cmark_node_first_child(next), Self.image(at: first) == nil {
                paragraphs[next] = Self.caption(first, after: image, confirmed: confirmed)
            }
        }
    }

    /// Add reader-only markup without replacing any Markdown inline or its link.
    func decorateHTML() -> [ReadingNode: ReadingNode] {
        var repeatedCaptions: [ReadingNode: ReadingNode] = [:]
        for (paragraph, caption) in paragraphs {
            guard let opening = cmark_node_new(CMARK_NODE_CUSTOM_INLINE) else { continue }
            guard let closing = cmark_node_new(CMARK_NODE_CUSTOM_INLINE) else {
                cmark_node_free(opening)
                continue
            }
            cmark_node_set_on_enter(opening, "<span class=\"image-caption\">")
            cmark_node_set_on_enter(closing, "</span>")
            cmark_node_insert_before(caption.first, opening)
            cmark_node_append_child(paragraph, closing)
            if let lineBreak = caption.lineBreak { cmark_node_free(lineBreak) }
            if caption.repeatsImageDescription { repeatedCaptions[caption.image] = opening }
        }
        return repeatedCaptions
    }

    private static func image(at node: ReadingNode) -> ReadingNode? {
        if cmark_node_get_type(node) == CMARK_NODE_IMAGE { return node }
        guard cmark_node_get_type(node) == CMARK_NODE_LINK, let label = cmark_node_first_child(node),
              cmark_node_get_type(label) == CMARK_NODE_IMAGE, cmark_node_next(label) == nil else { return nil }
        return label
    }

    private static func caption(
        _ candidate: ReadingNode, after image: ReadingNode, confirmed: Set<String>
    ) -> Caption? {
        // cmark can leave an empty text node before a hard break written with two trailing spaces.
        let emptyText = cmark_node_get_type(candidate) == CMARK_NODE_TEXT
            && cmark_node_get_literal(candidate)?.pointee == 0
        guard let start = emptyText ? cmark_node_next(candidate) : candidate else { return nil }
        let isHardBreak = cmark_node_get_type(start) == CMARK_NODE_LINEBREAK
        let isBreak = isHardBreak || cmark_node_get_type(start) == CMARK_NODE_SOFTBREAK
        guard let first = isBreak ? cmark_node_next(start) : start else { return nil }
        let isEmphasizedCaption = isHardBreak && cmark_node_get_type(first) == CMARK_NODE_EMPH
            && cmark_node_next(first) == nil
        guard isEmphasizedCaption || !confirmed.isEmpty,
              let content = ReadingMarkdown.captionText(from: first), !content.text.isEmpty,
              isEmphasizedCaption || confirmed.contains(content.text) else { return nil }
        let description = cmark_node_first_child(image).flatMap { ReadingMarkdown.captionText(from: $0) }
        return Caption(first: first, image: image, lineBreak: isBreak ? start : nil,
                       repeatsImageDescription: !content.hasLink && content.text == description?.text)
    }
}
