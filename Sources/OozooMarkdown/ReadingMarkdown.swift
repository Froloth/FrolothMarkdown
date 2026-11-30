import cmark_gfm
import cmark_gfm_extensions
import Foundation

/// The Markdown engine functions outside the document model: body HTML conversion, plain text,
/// image destination rewriting, and the tools that they share with the model.
///
/// The functions take values and functions only. They do not read files and they write no log.
public enum ReadingMarkdown {
    static let extensionsRegistered: Void = { cmark_gfm_core_extensions_ensure_registered() }()
    static let readingExtensions = ["table", "strikethrough", "autolink", "tasklist"]

    /// cmark may set a task to checked when its label contains "[x]". Use the marker at the item start.
    static func correctTaskStates(in root: ReadingNode, markdown: String) {
        guard markdown.contains("[ ]"), let iterator = cmark_iter_new(root) else { return }
        defer { cmark_iter_free(iterator) }
        let lines = ReadingLines(markdown)
        var event = cmark_iter_next(iterator)
        while event != CMARK_EVENT_DONE {
            defer { event = cmark_iter_next(iterator) }
            guard event == CMARK_EVENT_ENTER, let node = cmark_iter_get_node(iterator),
                  cmark_node_get_type(node) == CMARK_NODE_ITEM,
                  cmark_gfm_extensions_get_tasklist_item_checked(node) else { continue }
            let line = Int(cmark_node_get_start_line(node))
            let start = lines.offset(line: line, column: Int(cmark_node_get_start_column(node)))
            let end = lines.end(of: line)
            guard let bracket = lines.bytes[start..<end].firstIndex(of: UInt8(ascii: "[")),
                  bracket + 2 < end,
                  lines.bytes[bracket + 1] == UInt8(ascii: " "), lines.bytes[bracket + 2] == UInt8(ascii: "]")
            else { continue }
            cmark_gfm_extensions_set_tasklist_item_checked(node, false)
        }
    }

    /// The `http` or `https` address that `value` names, resolved against `base`. Any other value gives `nil`.
    public static func webURL(_ value: String, relativeTo base: URL?) -> URL? {
        guard !value.isEmpty, let url = URL(string: value, relativeTo: base)?.absoluteURL,
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host() != nil else { return nil }
        return url
    }

    /// Escapes text for HTML content and for a double-quoted attribute value.
    public static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func protectMath(_ markdown: String) -> String {
        protectingMath(markdown).text
    }

    /// Rewrites math spans as code so that cmark does not parse them as Markdown.
    /// The edits record each rewritten span for the document model.
    public static func protectingMath(_ markdown: String) -> ProtectedMath {
        guard mayContainMath(markdown) else {
            return ProtectedMath(text: markdown, edits: [])
        }
        let notation = #/
            (?m) ^\x20{0,3}(?:`{3,}|~{3,})[^\n]*\n(?s:.*?)^\x20{0,3}(?:`{3,}|~{3,})[^\n]*
            | (`+)[^\n]*?\1
            | \$\$([\s\S]+?)\$\$
            | \$([^$\n]+?)\$(?![\d$])
            /#
        var edits: [ProtectedMath.Edit] = []
        let text = markdown.replacing(notation) { match in
            guard let tex = match.output.2 ?? match.output.3 else { return String(match.output.0) }
            if match.range.lowerBound != markdown.startIndex {
                let previous = markdown[markdown.index(before: match.range.lowerBound)]
                if previous == "\\" || previous == "$" { return String(match.output.0) }
            }
            let longest = tex.matches(of: #/`+/#).map { $0.output.count }.max() ?? 0
            let replacement: String
            let source: String
            if match.output.2 != nil {
                let fence = String(repeating: "`", count: max(3, longest + 1))
                source = tex.trimmingCharacters(in: .newlines)
                replacement = "\n\n" + fence + "tex\n" + source + "\n" + fence + "\n\n"
            } else {
                let fence = String(repeating: "`", count: longest + 1)
                source = String(tex)
                replacement = fence + " " + tex + " " + fence
            }
            let start = markdown.utf8.distance(from: markdown.startIndex, to: match.range.lowerBound)
            let end = markdown.utf8.distance(from: markdown.startIndex, to: match.range.upperBound)
            edits.append(ProtectedMath.Edit(
                original: start..<end, length: replacement.utf8.count, tex: source, isDisplay: match.output.2 != nil
            ))
            return replacement
        }
        return ProtectedMath(text: text, edits: edits)
    }

    private static func mayContainMath(_ markdown: String) -> Bool {
        let bytes = markdown.utf8
        let dollar: UInt8 = 0x24
        guard let first = bytes.firstIndex(of: dollar) else { return false }
        var next = bytes.index(after: first)
        while let closing = bytes[next...].firstIndex(of: dollar) {
            next = bytes.index(after: closing)
            // Display math may close before a digit. Inline math cannot.
            if bytes[bytes.index(before: closing)] == dollar { return true }
            guard next != bytes.endIndex, (0x30...0x39).contains(bytes[next]),
                  let digit = next.samePosition(in: markdown), markdown[digit].isASCII else { return true }
        }
        return false
    }
}
