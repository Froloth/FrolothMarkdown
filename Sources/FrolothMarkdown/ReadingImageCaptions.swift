import Foundation

/// Associates saved caption text with top-level image paragraphs in the parsed document.
struct ReadingImageCaptions {
    struct Caption {
        let firstInlineIndex: Int
        let firstInlineRange: Range<Int>
        let imageID: Int
        let skipBreakIndex: Int?
        let repeatsImageDescription: Bool
    }

    private(set) var paragraphs: [Int: Caption] = [:]

    init(document: GFMDocument, confirmed: Set<String>) {
        var index = 0
        while index < document.blocks.count {
            let paragraph = document.blocks[index]
            index += 1
            guard case let .paragraph(inlines) = paragraph.kind else { continue }
            var endIndex = 0
            var lastImage: GFMInline?
            while endIndex < inlines.count, let image = Self.image(at: inlines[endIndex]) {
                lastImage = image
                endIndex += 1
            }
            guard let image = lastImage else { continue }
            if endIndex < inlines.count {
                paragraphs[paragraph.id] = Self.caption(in: inlines, from: endIndex, after: image, confirmed: confirmed)
            } else if index < document.blocks.count,
                      case let .paragraph(nextInlines) = document.blocks[index].kind,
                      let first = nextInlines.first, Self.image(at: first) == nil {
                let nextParagraph = document.blocks[index]
                paragraphs[nextParagraph.id] = Self.caption(
                    in: nextInlines, from: 0, after: image, confirmed: confirmed
                )
            }
        }
    }

    /// Produces HTML renderer hooks for caption spans without altering AST structure.
    func htmlHooks() -> (captionParagraphs: [Int: GFMHTMLRenderer.CaptionWrap], repeatedCaptionImageIDs: Set<Int>) {
        var captionParagraphs: [Int: GFMHTMLRenderer.CaptionWrap] = [:]
        var repeatedImageIDs: Set<Int> = []
        for (blockID, caption) in paragraphs {
            captionParagraphs[blockID] = GFMHTMLRenderer.CaptionWrap(
                firstInlineIndex: caption.firstInlineIndex,
                skipBreakIndex: caption.skipBreakIndex,
                imageID: caption.imageID
            )
            if caption.repeatsImageDescription {
                repeatedImageIDs.insert(caption.imageID)
            }
        }
        return (captionParagraphs, repeatedImageIDs)
    }

    private static func image(at inline: GFMInline) -> GFMInline? {
        if case .image = inline.kind { return inline }
        guard case let .link(_, _, children) = inline.kind,
              children.count == 1,
              case .image = children[0].kind else { return nil }
        return children[0]
    }

    private static func caption(
        in inlines: [GFMInline], from candidateIndex: Int, after image: GFMInline, confirmed: Set<String>
    ) -> Caption? {
        var startIndex = candidateIndex
        if startIndex < inlines.count, case let .text(text) = inlines[startIndex].kind, text.isEmpty {
            startIndex += 1
        }
        guard startIndex < inlines.count else { return nil }
        let isHardBreak: Bool
        let isBreak: Bool
        switch inlines[startIndex].kind {
        case .lineBreak:
            isHardBreak = true
            isBreak = true
        case .softBreak:
            isHardBreak = false
            isBreak = true
        default:
            isHardBreak = false
            isBreak = false
        }
        let firstIndex = isBreak ? (startIndex + 1) : startIndex
        guard firstIndex < inlines.count else { return nil }
        let isEmphasizedCaption: Bool
        if isHardBreak, firstIndex == inlines.count - 1, case .emphasis = inlines[firstIndex].kind {
            isEmphasizedCaption = true
        } else {
            isEmphasizedCaption = false
        }
        guard isEmphasizedCaption || !confirmed.isEmpty,
              let content = ReadingMarkdown.captionText(from: inlines[firstIndex...]),
              !content.text.isEmpty,
              isEmphasizedCaption || confirmed.contains(content.text) else { return nil }
        let imageChildren: [GFMInline] = if case let .image(_, _, children, _) = image.kind { children } else { [] }
        let description = ReadingMarkdown.captionText(from: imageChildren[...])
        return Caption(
            firstInlineIndex: firstIndex,
            firstInlineRange: inlines[firstIndex].range,
            imageID: image.id,
            skipBreakIndex: isBreak ? startIndex : nil,
            repeatsImageDescription: !content.hasLink && content.text == description?.text
        )
    }
}
