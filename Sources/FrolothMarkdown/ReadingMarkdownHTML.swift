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
        let protected = protectingMath(markdown)
        let document = GFMParser.parse(protected.text, options: .reading)
        let rawHTML = ReadingHTML(document: document, baseURL: baseURL)
        let captions = confirmedCaptions.map { ReadingImageCaptions(document: document, confirmed: $0) }
        let headingsAndAnchors = tableOfContents.map { _ in
            ReadingNodeConverter(
                math: protected, locateImage: { _ in nil }, baseURL: baseURL,
                rawHTML: rawHTML, imageCaptions: [:]
            ).anchorHeadings(in: document)
        }
        let captionHooks = captions?.htmlHooks() ?? (captionParagraphs: [:], repeatedCaptionImageIDs: [])
        let text = withoutActuallyEscaping(image) { escapingImage in
            let hooks = GFMHTMLRenderer.ReaderHooks(
                headingAnchors: headingsAndAnchors?.anchors ?? [:],
                captionParagraphs: captionHooks.captionParagraphs,
                repeatedCaptionImageIDs: captionHooks.repeatedCaptionImageIDs,
                sanitizeHTML: { id, raw in rawHTML.sanitizeHTML(id: id, fallback: raw) },
                resolveLinkURL: { destination in webURL(destination, relativeTo: baseURL)?.absoluteString ?? "" },
                omitImages: omittingImages,
                replaceImage: { _, destination in
                    switch escapingImage(destination) {
                    case let .address(address): .address(address)
                    case let .html(html): .rawHTML(html)
                    }
                }
            )
            return GFMHTMLRenderer.render(document, options: .reading, hooks: hooks)
        }
        if let headings = headingsAndAnchors?.headings {
            tableOfContents?(headings)
        }
        return HTML(text: text, outcome: .rendered)
    }
}
