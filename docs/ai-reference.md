# FrolothMarkdown AI Reference

Verified API reference for AI agents integrating `FrolothMarkdown` (Swift 6.2+, iOS 16+, macOS 13+). None of the five modules depend on UIKit, AppKit, or WebKit.

## Product-to-Module Map

Link only the SwiftPM products your target uses. Each product exports its own module; importing `FrolothMarkdown` does **not** re-export the other four libraries.

| SwiftPM Product | `import` Module | Primary Entry-Point Types | External Dependencies |
| --- | --- | --- | --- |
| `FrolothMarkdown` | `FrolothMarkdown` | `ReadingBlocks`, `ReadingMarkdown`, `ReadingHeading`, `ReadingTable`, `ReadingTableGrid`, `ReadingTableCellRange`, `ReadingSelectionEdge`, `ReadingTranslationUnit`, `ReadingTranslatedUnit`, `ReadingScroll`, `ReadingLineBreak`, `ProtectedMath` | `swift-cmark` 0.9.0 (`cmark-gfm`, `cmark-gfm-extensions`) |
| `FrolothMarkdownImage` | `FrolothMarkdownImage` | `MarkdownImageFolder`, `MarkdownImageDecoder` | None (uses Apple `CoreGraphics`, `ImageIO`, `UniformTypeIdentifiers`) |
| `FrolothLaTeX` | `FrolothLaTeX` | `MathParser`, `MathNode`, `MathParseResult`, `MathParseFailure` | None |
| `FrolothCodeSyntax` | `FrolothCodeSyntax` | `CodeSyntaxHighlighter`, `CodeSyntaxGrammar` | None |
| `FrolothMermaid` | `FrolothMermaid` | `MermaidParser`, `MermaidDiagram`, `MermaidLayouter`, `MermaidLayout`, `MermaidLayoutMetrics` | None |

## Verified API Summaries & Minimal Snippets

### 1. `FrolothMarkdown`

Key entry points:
- `ReadingBlocks(markdown:baseURL:confirmedCaptions:image:)` — parses GFM (`table`, `strikethrough`, `autolink`, `tasklist`, footnotes, raw HTML allow-list, and `$...$` / `$$...$$` math protection) into `[ReadingBlock]` and `[ReadingFootnote]` with UTF-8 byte `Range<Int>` values.
  - `markdown(in: Range<Int>) -> String`
  - `tableOfContents: [ReadingHeading]`
  - `tables: [(range: Range<Int>, model: ReadingTable)]`
  - `copySource(of: ReadingBlock) -> String?`, `copySource(of: ReadingInline) -> String?`, `copySource(at: Range<Int>) -> String?`
  - `markdown(from: ReadingSelectionEdge, to: ReadingSelectionEdge) -> String`
  - `tableMarkdown(table: Range<Int>, cells: ReadingTableCellRange) -> String?`, `tableMarkdown(table: Range<Int>) -> String?`
  - `translationUnits: [ReadingTranslationUnit]`, `translated(_:) -> ReadingBlocks`, `translatedMarkdown(_:) -> String`
- `ReadingMarkdown`:
  - `html(_:baseURL:omittingImages:confirmedCaptions:tableOfContents:image:) -> ReadingMarkdown.HTML` (`text: String`, `outcome: HTMLOutcome`)
  - `plainText(_:) -> String`
  - `plainTexts(_:excludingLeadingHeading:) -> (search: String, prose: String)`
  - `rewritingImages(in:destination:) throws(RewriteFailure) -> String?`
  - `protectingMath(_:) -> ProtectedMath`
  - `webURL(_:relativeTo:) -> URL?`, `escape(_:) -> String`, `normalizedCaption(html:) -> String`

```swift
import Foundation
import FrolothMarkdown

let markdown = "# Hello\n\nRead **bold** text with $E = mc^2$."
let model = ReadingBlocks(markdown: markdown, baseURL: nil) { _ in nil }
let headings = model.tableOfContents

let rendered = ReadingMarkdown.html(markdown, baseURL: nil, omittingImages: true) { _ in .html("") }
let htmlBody = rendered.outcome == .rendered ? rendered.text : ""
let plain = ReadingMarkdown.plainText(markdown)
```

### 2. `FrolothMarkdownImage`

Key entry points:
- `MarkdownImageFolder(name: String)`:
  - `isSafePath(_ path: String) -> Bool` — accepts `<name>/<file>` only; rejects traversal, hidden files, backslashes.
  - `file(path: String, in folder: URL) -> URL?` — verifies non-symlink directory and regular file.
- `MarkdownImageDecoder` (synchronous I/O; call off the main thread):
  - `displaySize(for intrinsicSize: CGSize, fitting width: CGFloat) -> CGSize`
  - `pixelSize(at file: URL) -> CGSize?` — orientation-corrected pixel dimensions without full decode.
  - `decode(at file: URL, targetPixelWidth: Int) -> MarkdownImageDecoder.Image?` — caps at 120 frames and 32 MiB decoded pixels.
  - `encodedImage(at file: URL) -> (Data, String)?` — original encoded raster bytes + UTType identifier (excludes SVG; max 32 MiB).
  - `svgData(at file: URL) -> Data?` — bounded SVG read (`.svg` extension, max 1 MiB).

```swift
import CoreGraphics
import Foundation
import FrolothMarkdownImage

func loadImage(named relativePath: String, in documentFolder: URL) -> MarkdownImageDecoder.Image? {
    let folder = MarkdownImageFolder(name: "images")
    guard let fileURL = folder.file(path: relativePath, in: documentFolder) else { return nil }
    // Run off the main thread.
    return MarkdownImageDecoder.decode(at: fileURL, targetPixelWidth: 1200)
}
```

### 3. `FrolothLaTeX`

Key entry points:
- `MathParser.parse(_ source: String) -> MathParseResult`
  - Enforces limits of 4,000 Unicode scalars and 40 nested groups/arguments.
  - Returns `.parsed(MathNode)` or `.fallback(source: String, reason: MathParseFailure)`.
  - `MathParseFailure`: `.unsupportedCommand(String)`, `.malformed`, `.empty`, `.tooLong`, `.tooDeep`.

```swift
import FrolothLaTeX

switch MathParser.parse(#"\frac{a + b}{c}"#) {
case .parsed(let node):
    // Traverse `MathNode` (.row, .fraction, .symbol, .scripts, .radical, .delimited, .grid, ...)
    print(node)
case .fallback(let source, let reason):
    print("Fallback (\(reason)): \(source)")
}
```

### 4. `FrolothCodeSyntax`

Key entry points:
- `CodeSyntaxHighlighter.tokens(in code: String, language marker: String?) -> [CodeSyntaxHighlighter.Token]`
  - Built-in case-insensitive language markers:
    - Python: `"py"`, `"python"`, `"python3"`
    - Bash/Shell: `"sh"`, `"bash"`, `"shell"`, `"zsh"`
    - SQL: `"sql"`
    - JSON: `"json"`
  - Unknown or `nil` markers return `[]`.
- `CodeSyntaxHighlighter.tokens(in code: String, grammar: CodeSyntaxGrammar) -> [CodeSyntaxHighlighter.Token]`
- `Token`: `kind: CodeSyntaxHighlighter.Kind` (`.keyword`, `.string`, `.comment`, `.number`) and `range: NSRange` (zero-based UTF-16 range).

```swift
import Foundation
import FrolothCodeSyntax

let pythonTokens = CodeSyntaxHighlighter.tokens(in: "def hi(): return 42", language: "python")

let swiftGrammar = CodeSyntaxGrammar(
    markers: ["swift"],
    keywords: "func let var return struct",
    strings: CodeSyntaxGrammar.StringRule.quoted(["\""], escape: .backslash(), singleLine: true),
    lineComments: [.init("//")],
    blockComments: [.init("/*", "*/", nested: true)],
    numbers: .init(digitSeparators: true)
)
let swiftTokens = CodeSyntaxHighlighter.tokens(in: "let x = 42 // answer", grammar: swiftGrammar)
```

### 5. `FrolothMermaid`

Key entry points:
- `MermaidParser.parse(_ source: String) -> MermaidParseResult`
  - Supports `flowchart` / `graph` (`TB`, `TD`, `BT`, `LR`, `RL`) and `sequenceDiagram`.
  - Limits: 20,000 Unicode scalars, 40 nested subgraphs/blocks, 10,000 flowchart edges.
  - Returns `.parsed(MermaidDiagram)` or `.fallback(source: String, reason: MermaidParseFailure)`.
- `MermaidLayouter.layout(_ diagram: MermaidDiagram, metrics: MermaidLayoutMetrics = .init(), measure: @escaping Measure) -> Result<MermaidLayout, MermaidLayoutFailure>`
  - `Measure = (String, MermaidTextRole) -> MermaidSize`
  - Produces top-left, y-down geometry (`FlowchartLayout` or `SequenceLayout`).
  - Limits: flowcharts up to 256 nodes+subgraphs, 512 edges, 512 ranks/scope, 8,192 virtual vertices; sequences up to 64 participants and 1,024 events+extra branches; metrics in `0...4_096`; canvas up to 1,000,000 units per axis.

```swift
import FrolothMermaid

let source = "flowchart LR\n  A[Parse] --> B[Render]"
if case .parsed(let diagram) = MermaidParser.parse(source) {
    let result = MermaidLayouter.layout(diagram) { line, _ in
        MermaidSize(width: Double(line.count) * 8, height: 18)
    }
    if case .success(let layout) = result {
        print(layout.size)
    }
}
```

## Concurrency & `Sendable` Notes

- All five targets compile under Swift 6.2 strict concurrency.
- Model types across all five targets conform to `Sendable` (and mostly `Equatable`):
  - `FrolothMarkdown`: `ReadingBlocks`, `ReadingBlock`, `ReadingList`, `ReadingListItem`, `ReadingCode`, `ReadingInline`, `ReadingImage`, `ReadingFootnote`, `ReadingFootnoteReference`, `ReadingHeading`, `ReadingTable`, `ReadingTableRow`, `ReadingTableCell`, `ReadingTableCellRange`, `ReadingSelectionEdge`, `ReadingScroll`, `ReadingTranslationUnit`, `ReadingTranslatedUnit`, `ProtectedMath`, `ReadingMarkdown.HTML`, `ReadingMarkdown.HTMLOutcome`, `ReadingMarkdown.ImageReplacement`, `ReadingMarkdown.RewriteFailure`.
    - Note: `ReadingTableGrid.Requirement` does not declare `Sendable` explicitly.
  - `FrolothMarkdownImage`: `MarkdownImageFolder`, `MarkdownImageDecoder.Frame`, `MarkdownImageDecoder.Image`.
    - `MarkdownImageDecoder` methods perform synchronous file I/O and ImageIO decoding; always call them off the main thread. `decode`, `encodedImage`, and `svgData` check `Task.isCancelled` and return `nil` when cancelled.
  - `FrolothLaTeX`: `MathNode`, `MathParseResult`, `MathParseFailure` are `Sendable` and `Equatable`.
  - `FrolothCodeSyntax`: `CodeSyntaxGrammar` (and nested rule types), `CodeSyntaxHighlighter.Kind`, `CodeSyntaxHighlighter.Token` are `Sendable`.
  - `FrolothMermaid`: `MermaidDiagram`, `MermaidParseResult`, `MermaidParseFailure`, `Flowchart`, `SequenceDiagram`, `MermaidLayout`, `MermaidLayoutFailure`, `MermaidLayoutMetrics`, `MermaidTextRole`, `FlowchartLayout`, `SequenceLayout`, and all `Mermaid*` geometry types are `Sendable` and `Equatable`.
    - `MermaidLayouter.layout(_:metrics:measure:)` takes `@escaping (String, MermaidTextRole) -> MermaidSize` and runs synchronously on the caller's thread.

## Common Mistakes & Fixes

1. **Importing only `FrolothMarkdown` for math, syntax, Mermaid, or images**
   - Fix: Add the required product in `Package.swift` and `import FrolothLaTeX`, `import FrolothCodeSyntax`, `import FrolothMermaid`, or `import FrolothMarkdownImage` explicitly.
2. **Mixing UTF-8 byte ranges with UTF-16 `NSRange`**
   - `ReadingBlock.range`, `ReadingInline.range`, `ReadingHeading.range`, and `ReadingBlocks.markdown(in:)` use **UTF-8 byte offsets** into `ReadingBlocks.markdown`.
   - `CodeSyntaxHighlighter.Token.range` is a **UTF-16 `NSRange`**, and `ReadingSelectionEdge.offset` is a **UTF-16 offset** inside `edge.text`.
3. **Passing `$ ... $` or `$$ ... $$` delimiters to `MathParser.parse`**
   - Fix: Pass the inner TeX string (for example from `ReadingBlock.Kind.math(tex)` or `ReadingInline.Kind.math(tex)`), without Markdown `$` delimiters.
4. **Treating `ReadingMarkdown.html(...)` as returning `String`**
   - Fix: It returns `ReadingMarkdown.HTML` (`text: String`, `outcome: ReadingMarkdown.HTMLOutcome`). Check `outcome == .rendered` if you need to distinguish failure fallback (escaped Markdown).
5. **Expecting arbitrary languages from `CodeSyntaxHighlighter.tokens(in:language:)`**
   - Fix: Built-in markers cover Python (`py`/`python`/`python3`), Bash (`sh`/`bash`/`shell`/`zsh`), SQL (`sql`), and JSON (`json`). For other languages (e.g. Swift), build a `CodeSyntaxGrammar` and call `tokens(in:grammar:)`.
6. **Passing absolute or nested paths to `MarkdownImageFolder.file(path:in:)`**
   - Fix: Paths must be exactly `<folderName>/<visibleFileName>` with no subdirectories, hidden files, backslashes, or symlinks.
