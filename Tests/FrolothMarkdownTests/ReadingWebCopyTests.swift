import Foundation
import FrolothMarkdown
import Testing

struct ReadingWebCopyTests {
    @Test func imageCaptionTextsReadFigureAndCreditMarkup() {
        let html = """
        <FIGCAPTION class=x>Ink &amp; paper</FigCaption >
        <figure><figcaption>Two
        lines <b>bold</b></figcaption></figure>
        <P CLASS="caption">Upper tag</p>
        <div data-x=1 class='photo caption wide'>Single quoted</div>
        <span class = "Image-styles__CreditStyled-sc-abc">Credit</span>
        <span class="captioned">Not a class token</span>
        <pre class="caption">Not a caption element</pre>
        <p class="caption">   </p>
        """
        #expect(ReadingMarkdown.imageCaptionTexts(in: html)
            == ["Ink & paper", "Two lines bold", "Upper tag", "Single quoted", "Credit"])
        #expect(ReadingMarkdown.imageCaptionTexts(in: #"<p class="caption">Mismatched</div>"#).isEmpty)
    }

    @Test func webCopyItemsFollowTheReaderHTMLOrder() {
        let markdown = "Inline `code` and $x^2$.\n\n```\nlet a = 1\n```\n\n```mermaid\ngraph TD; A-->B\n```\n\n"
            + "<pre>  a &lt; b</pre>\n\n<pre></pre>\n"
        let model = ReadingBlocks(markdown: markdown) { _ in nil }
        let blocks = model.webCopyBlocks
        let kinds: [ReadingWebCopyItem.Kind?] = blocks.map { $0?.kind }
        #expect(kinds == [.text, .mermaid, .text, nil])
        let sources: [String?] = blocks.map { $0?.source }
        #expect(model.copyControlSources == sources)
        #expect(sources[2] == "  a < b")
        let inlineKinds: [ReadingWebCopyItem.Kind?] = model.webCopyInlineCodes.map { $0?.kind }
        #expect(inlineKinds == [nil, .math])
        #expect(model.webCopyInlineCodes.last??.source == "x^2")
        #expect(model.webCopyPlaceholders.isEmpty)
    }
}
