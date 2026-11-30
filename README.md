# OozooMarkdown

Five modular Swift libraries for parsing GitHub Flavored Markdown, math, code syntax, Mermaid diagrams, and local document images — without UIKit, AppKit, or WebKit.

- **Five independent products**: import only the library your target needs (`OozooMarkdown`, `OozooMarkdownImage`, `OozooLaTeX`, `OozooCodeSyntax`, `OozooMermaid`).
- **No UI framework dependencies**: runs cleanly in headless targets, extensions, and background workers (`OozooMarkdown` wraps `swift-cmark` 0.9.0; the other four libraries have zero external package dependencies).
- **Apple platforms**: iOS 16+ / macOS 13+, Swift 6.2.
- **Tested**: 115 tests covering GFM blocks, UTF-8 source ranges, LaTeX parsing, syntax tokenization, Mermaid layout, and safe image path resolution.
- **MIT licensed** (with `swift-cmark` BSD-2-Clause / MIT notices included).

## Products

| Product | Description |
| --- | --- |
| `OozooMarkdown` | Parse GitHub Flavored Markdown into `ReadingBlocks` with UTF-8 source ranges, render sanitized body HTML, or extract plain text. |
| `OozooMarkdownImage` | Validate and resolve image paths inside a document subfolder (`MarkdownImageFolder`) and decode raster/SVG metadata (`MarkdownImageDecoder`). |
| `OozooLaTeX` | Parse TeX math expressions into a platform-independent `MathNode` tree with size and nesting limits. |
| `OozooCodeSyntax` | Tokenize source code into UTF-16 `NSRange` runs using built-in grammars (Python, Bash, SQL, JSON) or custom `CodeSyntaxGrammar` definitions. |
| `OozooMermaid` | Parse and lay out Mermaid flowcharts and sequence diagrams into platform-independent geometry. |

## Installation

Add `OozooMarkdown` to your `Package.swift` and link only the products you need:

```swift
dependencies: [
    .package(url: "https://github.com/oozoofrog/OozooMarkdown.git", from: "0.1.0")
],
targets: [
    .target(
        name: "YourTarget",
        dependencies: [
            .product(name: "OozooMarkdown", package: "OozooMarkdown"),
            // Optional products:
            // .product(name: "OozooMarkdownImage", package: "OozooMarkdown"),
            // .product(name: "OozooLaTeX", package: "OozooMarkdown"),
            // .product(name: "OozooCodeSyntax", package: "OozooMarkdown"),
            // .product(name: "OozooMermaid", package: "OozooMarkdown"),
        ]
    )
]
```

## Quick Start

```swift
import OozooMarkdown
import OozooLaTeX
import OozooCodeSyntax
import OozooMermaid

let markdown = "# Hello\n\nRead **bold** text with $E = mc^2$."
let blocks = ReadingBlocks(markdown: markdown) { _ in nil }
let html = ReadingMarkdown.html(markdown, baseURL: nil, omittingImages: true) { _ in .html("") }
let plain = ReadingMarkdown.plainText("Some **bold** text.") // "Some bold text."

let math = MathParser.parse(#"\frac{a + b}{c}"#)
let tokens = CodeSyntaxHighlighter.tokens(in: "def hi(): return 42", language: "python")
let diagram = MermaidParser.parse("flowchart LR\n  A[Parse] --> B[Render]")
```

## Testing

Run the test suite with Swift 6.2 or later:

```sh
swift test
```

## Related

- [OozooHTML](https://github.com/oozoofrog/OozooHTML) — Zero-dependency pure Swift HTML5 parser, Readability article extractor, and HTML-to-Markdown converter.
- [OozooReader](https://github.com/oozoofrog/OozooReader) — Read-only `WKWebView` and native TextKit 2 / CoreText readers built on `OozooMarkdown`.
- [Devlog: Building Ribbonpage in 12 Days](https://oozoofrog.dev/blog/ribbonpage-12-day-devlog-en/)

## License

MIT. See [LICENSE](LICENSE).

`OozooMarkdown` depends on `swift-cmark` 0.9.0 (BSD-2-Clause / MIT). Its notices are in [THIRD_PARTY_LICENSES/swift-cmark-COPYING.txt](THIRD_PARTY_LICENSES/swift-cmark-COPYING.txt).
