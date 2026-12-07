# FrolothMarkdown Contributor Guide

Swift 6.2 package (iOS 16+, macOS 13+) exposing five independent libraries without UIKit, AppKit, or WebKit.

## Build & Test

```sh
swift build
swift test
```

## Module Layout

| Target | Responsibility | External Deps |
| --- | --- | --- |
| `Sources/FrolothMarkdown` | GFM AST (`ReadingBlocks`), HTML/text (`ReadingMarkdown`), tables, selection, translation | `swift-cmark` 0.9.0 |
| `Sources/FrolothMarkdownImage` | Safe subfolder image lookup (`MarkdownImageFolder`) & bounded decoding (`MarkdownImageDecoder`) | None |
| `Sources/FrolothLaTeX` | TeX math parser (`MathParser`) and `MathNode` tree | None |
| `Sources/FrolothCodeSyntax` | UTF-16 `NSRange` syntax tokenizer (`CodeSyntaxHighlighter`, `CodeSyntaxGrammar`) | None |
| `Sources/FrolothMermaid` | Flowchart & sequence parser (`MermaidParser`) and layouter (`MermaidLayouter`) | None |

Each target has a matching test target under `Tests/<TargetName>Tests`.

## Dependency & License Boundary

- Keep `FrolothMarkdownImage`, `FrolothLaTeX`, `FrolothCodeSyntax`, and `FrolothMermaid` free of `swift-cmark` and other external SwiftPM dependencies.
- `FrolothMarkdown` pins `swift-cmark` to exact `0.9.0` (BSD-2-Clause / MIT). Preserve `THIRD_PARTY_LICENSES/swift-cmark-COPYING.txt` and update it if `swift-cmark` changes.
- Keep public models `Sendable` under Swift 6.2 strict concurrency and keep UIKit/AppKit/WebKit out of all five targets.
