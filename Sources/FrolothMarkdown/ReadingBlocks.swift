import Foundation

/// A platform-independent model of a Markdown document for the native reader.
///
/// Every block and inline carries `range`, the UTF-8 byte range of its source in `markdown`.
/// The model uses the same parser, extensions, math protection, and raw HTML allow-list as
/// `ReadingMarkdown.html`, and adds GFM task list items.
public struct ReadingBlocks: Sendable, Equatable {
    /// The Markdown text that the ranges refer to.
    public let markdown: String
    public let blocks: [ReadingBlock]
    /// Footnote definitions in reference order, as the HTML conversion lists them.
    public let footnotes: [ReadingFootnote]

    /// Builds the model.
    /// - Parameters:
    ///   - baseURL: The original page address. Relative link destinations resolve against it.
    ///   - image: Decides each image destination. It returns `nil` for an image that must not be read.
    public init(
        markdown: String, baseURL: URL? = nil, confirmedCaptions: Set<String>? = nil,
        image: (String) -> ReadingImage.Location?
    ) {
        self = withoutActuallyEscaping(image) { image in
            ReadingBlocksBuilder(markdown: markdown, baseURL: baseURL, confirmedCaptions: confirmedCaptions,
                                 locateImage: image).build()
        }
    }

    init(markdown: String, blocks: [ReadingBlock], footnotes: [ReadingFootnote]) {
        self.markdown = markdown
        self.blocks = blocks
        self.footnotes = footnotes
    }

    /// The original Markdown of a block or inline range.
    public func markdown(in range: Range<Int>) -> String {
        let utf8 = markdown.utf8
        let lower = min(max(range.lowerBound, 0), utf8.count)
        let upper = min(max(range.upperBound, lower), utf8.count)
        return String(utf8[utf8.index(utf8.startIndex, offsetBy: lower)..<utf8.index(utf8.startIndex, offsetBy: upper)])
            ?? ""
    }
}

public struct ReadingBlock: Sendable, Equatable {
    /// The saved text below an image. The byte offset leaves any preceding image and link in the same source block.
    public struct ImageCaption: Sendable, Equatable {
        public let start: Int
        public let repeatsImageDescription: Bool
    }

    public enum Kind: Sendable, Equatable {
        case heading(level: Int, [ReadingInline])
        case paragraph([ReadingInline])
        /// Inline content outside a paragraph: GFM table cell text and literal text of raw HTML.
        case plain([ReadingInline])
        case list(ReadingList)
        case quote([ReadingBlock])
        case code(ReadingCode)
        /// Raw HTML `<pre>` content. Whitespace and line breaks are preserved.
        case preformatted([ReadingInline])
        /// Display math (`$$…$$`). The value is the raw TeX. It is never parsed as Markdown.
        case math(String)
        case table(ReadingTable)
        case rule
    }

    public let kind: Kind
    public let range: Range<Int>
    public let imageCaption: ImageCaption?

    init(kind: Kind, range: Range<Int>, imageCaption: ImageCaption? = nil) {
        self.kind = kind
        self.range = range
        self.imageCaption = imageCaption
    }
}

public struct ReadingList: Sendable, Equatable {
    public let isOrdered: Bool
    /// The first number of an ordered list. It is 1 for an unordered list.
    public let start: Int
    /// A tight list shows its item paragraphs without paragraph spacing.
    public let isTight: Bool
    public let items: [ReadingListItem]
}

public struct ReadingListItem: Sendable, Equatable {
    public enum Task: Sendable, Equatable {
        case unchecked
        case checked
    }

    /// The GFM task list state, or `nil` for an ordinary item.
    public let task: Task?
    public let blocks: [ReadingBlock]
    public let range: Range<Int>
}

public struct ReadingCode: Sendable, Equatable {
    /// The lowercased first word of the info string, or `nil`.
    public let language: String?
    /// The code text without the final line break. Whitespace and line breaks are preserved.
    public let text: String
}

public struct ReadingInline: Sendable, Equatable {
    public enum Style: Sendable, Equatable {
        case emphasis
        case strong
        case strikethrough
        case superscript
        case `subscript`
        /// Raw HTML `<code>` that contains formatted text.
        case code
    }

    public enum Kind: Sendable, Equatable {
        case text(String)
        case softBreak
        case lineBreak
        /// A Markdown code span.
        case code(String)
        /// Inline math (`$…$`). The value is the raw TeX. It is never parsed as Markdown.
        case math(String)
        case styled(Style, [ReadingInline])
        /// `url` is the resolved `http` or `https` address, or `nil` when the destination is not a web address.
        case link(url: URL?, [ReadingInline])
        case image(ReadingImage)
        case footnoteReference(ReadingFootnoteReference)
    }

    public let kind: Kind
    public let range: Range<Int>
    /// HTML's textContent includes the newline after a Markdown hard break, but not a raw br tag.
    public let isRawHTMLBreak: Bool

    init(kind: Kind, range: Range<Int>, isRawHTMLBreak: Bool = false) {
        self.kind = kind
        self.range = range
        self.isRawHTMLBreak = isRawHTMLBreak
    }
}

public struct ReadingImage: Sendable, Equatable {
    public enum Status: Sendable, Equatable {
        /// The file exists in the document folder.
        case available
        /// The reference points into the document folder, but the file is not there yet.
        case missing
        /// The reference points outside the document folder or to a remote address. It is never read.
        case blocked
    }

    /// What the caller of the model found for an image destination that it accepts.
    public struct Location: Sendable, Equatable {
        /// The path that the model records.
        public let path: String
        /// Whether the file is there now.
        public let isAvailable: Bool

        public init(path: String, isAvailable: Bool) {
            self.path = path
            self.isAvailable = isAvailable
        }
    }

    public let alt: String
    /// The document-folder-relative path that the caller accepted, or `nil` when the image is blocked.
    public let path: String?
    public let status: Status
    /// The web address that the placeholder links to, as the HTML conversion links it.
    public let link: URL?

    /// A placeholder is shown for `missing` and `blocked` images.
    public var showsPlaceholder: Bool { status != .available }
}

public struct ReadingFootnoteReference: Sendable, Equatable {
    /// The footnote label. It identifies the definition.
    public let label: String
    /// The displayed number. It is the definition's position in `ReadingBlocks.footnotes`, starting at 1.
    public let number: Int
    /// The position of this reference among the references to the same footnote, starting at 1.
    public let occurrence: Int

    /// The anchor of this reference. A definition's back link targets it.
    public var anchor: String {
        "fnref-" + label + (occurrence > 1 ? "-\(occurrence)" : "")
    }

    /// The anchor of the definition.
    public var target: String { "fn-" + label }
}

public struct ReadingFootnote: Sendable, Equatable {
    public let label: String
    public let number: Int
    public let blocks: [ReadingBlock]
    /// The anchors of the references to this footnote, in document order.
    public let backReferences: [String]
    public let range: Range<Int>

    public var anchor: String { "fn-" + label }
}
