import Foundation
import FrolothCodeSyntax
import Testing

@Test func scansTestOnlyGrammar() {
    let grammar = CodeSyntaxGrammar(
        markers: ["sample"],
        keywords: "emit",
        strings: CodeSyntaxGrammar.StringRule.quoted(["\""], escape: .backslash(), singleLine: true),
        lineComments: [.init("//")]
    )
    let code = #"emit "🐸 // string" // comment"#
    let tokens = CodeSyntaxHighlighter.tokens(in: code, grammar: grammar)

    #expect(tokens.map(\.kind) == [.keyword, .string, .comment])
    #expect(tokens.map(\.range) == [
        NSRange(location: 0, length: 4),
        NSRange(location: 5, length: 14),
        NSRange(location: 20, length: 10)
    ])
    #expect(CodeSyntaxHighlighter.tokens(in: code, language: "sample").isEmpty)
}
