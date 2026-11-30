# OozooMarkdown

Five Swift libraries for iOS 16 and macOS 13 or later. Add the product your target needs.

| Product | Use |
| --- | --- |
| OozooMarkdown | Parse GitHub Flavored Markdown into reading blocks, render HTML, or extract plain text. |
| OozooMarkdownImage | Resolve image paths within a document folder and decode images. |
| OozooLaTeX | Parse TeX expressions into a math model. |
| OozooCodeSyntax | Classify source code tokens using built-in or custom grammars. |
| OozooMermaid | Parse and lay out supported Mermaid diagrams. |

```swift
import OozooMarkdown

let text = ReadingMarkdown.plainText("Some **bold** text.")
// "Some bold text."
```

Run `swift test` from this directory with Swift 6.2 or later.
OozooMarkdown uses swift-cmark 0.9.0. Its notices are in [THIRD_PARTY_LICENSES](THIRD_PARTY_LICENSES/swift-cmark-COPYING.txt).
