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
| `Sources/FrolothMarkdown` | Pure Swift GFM parser/renderer (`ReadingBlocks`, `ReadingMarkdown`), tables, selection, translation | None |
| `Sources/FrolothMarkdownImage` | Safe subfolder image lookup (`MarkdownImageFolder`) & bounded decoding (`MarkdownImageDecoder`) | None |
| `Sources/FrolothLaTeX` | TeX math parser (`MathParser`) and `MathNode` tree | None |
| `Sources/FrolothCodeSyntax` | UTF-16 `NSRange` syntax tokenizer (`CodeSyntaxHighlighter`, `CodeSyntaxGrammar`) | None |
| `Sources/FrolothMermaid` | Flowchart & sequence parser (`MermaidParser`) and layouter (`MermaidLayouter`) | None |

Each target has a matching test target under `Tests/<TargetName>Tests`.

## Dependency & License Boundary

- Keep all five libraries free of external SwiftPM package dependencies (pure Swift 6.2 + Apple system frameworks for `FrolothMarkdownImage` only).
- Attribution for the WHATWG HTML entities table generated into `Sources/FrolothMarkdown/GFM/GFMEntities.swift` lives in `THIRD_PARTY.md`.
- Keep public models `Sendable` under Swift 6.2 strict concurrency and keep UIKit/AppKit/WebKit out of all five targets.
