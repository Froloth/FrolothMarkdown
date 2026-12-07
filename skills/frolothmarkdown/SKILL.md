---
name: frolothmarkdown
description: Integrate and use the FrolothMarkdown Swift package (FrolothMarkdown, FrolothMarkdownImage, FrolothLaTeX, FrolothCodeSyntax, FrolothMermaid) for GFM Markdown parsing/HTML rendering, TeX math AST parsing, UTF-16 code syntax tokenization, Mermaid diagram parsing/layout, and safe local document image decoding on iOS 16+ and macOS 13+ with Swift 6.2+. Use when adding FrolothMarkdown products to Package.swift, choosing which module to import, or writing Swift code against ReadingBlocks, ReadingMarkdown, MarkdownImageFolder, MarkdownImageDecoder, MathParser, CodeSyntaxHighlighter, MermaidParser, or MermaidLayouter.
---

# FrolothMarkdown

Use this skill when integrating any of the five libraries from `https://github.com/Froloth/FrolothMarkdown.git` (Swift 6.2+, iOS 16+, macOS 13+, no UIKit/AppKit/WebKit).

## 1. Choose & Link Only the Products You Need

Each library is a separate SwiftPM product and Swift module. Importing `FrolothMarkdown` does **not** import the other four modules.

| Need | SwiftPM Product & `import` | Key Entry Points | External Deps |
| --- | --- | --- | --- |
| GFM AST, source ranges, sanitized HTML, plain text, TOC, tables, translation | `FrolothMarkdown` | `ReadingBlocks`, `ReadingMarkdown`, `ReadingHeading`, `ReadingTable` | `swift-cmark` 0.9.0 |
| Safe `<subfolder>/<file>` image lookup and bounded raster/SVG decoding | `FrolothMarkdownImage` | `MarkdownImageFolder`, `MarkdownImageDecoder` | None |
| TeX math parsing to platform-independent AST | `FrolothLaTeX` | `MathParser`, `MathNode`, `MathParseResult` | None |
| Code syntax tokenization into UTF-16 `NSRange` runs | `FrolothCodeSyntax` | `CodeSyntaxHighlighter`, `CodeSyntaxGrammar` | None |
| Mermaid flowchart/sequence parsing and 2D geometry layout | `FrolothMermaid` | `MermaidParser`, `MermaidLayouter`, `MermaidLayout` | None |

## 2. Key Usage Rules

- **Image closures**: `ReadingBlocks(markdown:image:)` and `ReadingMarkdown.html(_:baseURL:omittingImages:image:)` require an `image` closure. Pass `{ _ in nil }` or `{ _ in .html("") }` when not resolving images.
- **Range units**: `ReadingBlocks` source ranges (`ReadingBlock.range`, `ReadingInline.range`, `markdown(in:)`) are **UTF-8 byte offsets**. `CodeSyntaxHighlighter.Token.range` is a **UTF-16 `NSRange`**.
- **Math input**: Pass raw TeX without `$` or `$$` delimiters to `MathParser.parse(_:)`, and handle `.fallback(source:reason:)`.
- **Syntax grammars**: Built-in markers are Python (`py`/`python`/`python3`), Bash (`sh`/`bash`/`shell`/`zsh`), SQL (`sql`), and JSON (`json`). Define a `CodeSyntaxGrammar` for other languages.
- **Image decoding thread**: Call `MarkdownImageDecoder` synchronously off the main thread; validate paths first with `MarkdownImageFolder.file(path:in:)`.
- **Mermaid layout**: Parse with `MermaidParser.parse(_:)`, then call `MermaidLayouter.layout(_:metrics:measure:)` with a line-measurement closure returning `MermaidSize`.

## 3. Reference Files

Read these repository docs for exact signatures, `Sendable` notes, and minimal verified snippets:
- `docs/ai-reference.md` — full verified API reference, concurrency notes, pitfalls, and examples for all 5 modules.
- `llms.txt` — quick index of documentation and source entry points.
