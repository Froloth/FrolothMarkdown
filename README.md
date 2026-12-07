# FrolothMarkdown

FrolothMarkdown provides five Swift libraries for parsing GitHub Flavored Markdown, math, code syntax, Mermaid diagrams, and local document images without UIKit, AppKit, or WebKit.

The package exposes each library as a separate SwiftPM product so targets link only what they need. `FrolothMarkdown` wraps `swift-cmark` 0.9.0. The other four libraries have no external package dependencies. All five target iOS 16+ and macOS 13+ with Swift 6.2, include 115 tests, and use the MIT license.

## Products

| Product | Description |
| --- | --- |
| `FrolothMarkdown` | Parse GitHub Flavored Markdown into `ReadingBlocks` with UTF-8 source ranges, render sanitized body HTML, or extract plain text. |
| `FrolothMarkdownImage` | Validate and resolve image paths inside a document subfolder with `MarkdownImageFolder` and decode raster or SVG metadata with `MarkdownImageDecoder`. |
| `FrolothLaTeX` | Parse TeX math expressions into a platform-independent `MathNode` tree with size and nesting limits. |
| `FrolothCodeSyntax` | Tokenize source code into UTF-16 `NSRange` runs with built-in Python, Bash, SQL, and JSON grammars or custom `CodeSyntaxGrammar` definitions. |
| `FrolothMermaid` | Parse and lay out Mermaid flowcharts and sequence diagrams into platform-independent geometry. |

## Installation

Add `FrolothMarkdown` to your `Package.swift` and link only the products you need:

```swift
dependencies: [
    .package(url: "https://github.com/Froloth/FrolothMarkdown.git", from: "0.2.0")
],
targets: [
    .target(
        name: "YourTarget",
        dependencies: [
            .product(name: "FrolothMarkdown", package: "FrolothMarkdown"),
            // Optional products:
            // .product(name: "FrolothMarkdownImage", package: "FrolothMarkdown"),
            // .product(name: "FrolothLaTeX", package: "FrolothMarkdown"),
            // .product(name: "FrolothCodeSyntax", package: "FrolothMarkdown"),
            // .product(name: "FrolothMermaid", package: "FrolothMarkdown"),
        ]
    )
]
```

## Quick start

```swift
import FrolothMarkdown
import FrolothLaTeX
import FrolothCodeSyntax
import FrolothMermaid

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

- [FrolothHTML](https://github.com/Froloth/FrolothHTML) is a zero-dependency pure Swift HTML5 parser, Readability article extractor, and HTML-to-Markdown converter.
- [FrolothReader](https://github.com/Froloth/FrolothReader) provides read-only `WKWebView` and native TextKit 2 and CoreText readers built on `FrolothMarkdown`.
- [Devlog: Building Ribbonpage in 12 Days](https://oozoofrog.dev/blog/ribbonpage-12-day-devlog-en/)

## License

MIT. See [LICENSE](LICENSE).

`FrolothMarkdown` depends on `swift-cmark` 0.9.0 under the BSD-2-Clause and MIT licenses. Its notices are in [THIRD_PARTY_LICENSES/swift-cmark-COPYING.txt](THIRD_PARTY_LICENSES/swift-cmark-COPYING.txt).
