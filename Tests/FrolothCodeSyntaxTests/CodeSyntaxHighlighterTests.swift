import Foundation
import FrolothCodeSyntax
import Testing

@Test func ac1_15Python() throws {
    let code = #"""
    def greet(name):
        """Read "name".
        Keep # in the docstring."""
        note = '''It's ready.'''
        return f"Hi, \"{name}\"", r'C:\temp', 0x2A, 1_000, .5e+2, 2j  # example
    """#
    let expected: [(CodeSyntaxHighlighter.Kind, String)] = [
        (.keyword, "def"), (.string, "\"\"\"Read \"name\".\n    Keep # in the docstring.\"\"\""),
        (.string, "'''It's ready.'''"), (.keyword, "return"),
        (.string, #"f"Hi, \"{name}\"""#), (.string, #"r'C:\temp'"#),
        (.number, "0x2A"), (.number, "1_000"), (.number, ".5e+2"), (.number, "2j"), (.comment, "# example")
    ]
    for marker in ["pY", "PYTHON", "python3"] {
        try expectTokens(in: code, language: marker, matching: expected)
    }
}

@Test func ac1_15Bash() throws {
    let code = #"""
    if [ "$count" -gt 2 ]; then
        printf '%s\n' "a\"b $count" $'x\tit\'s' path#keep "$#" ${path#./} # retry
        printf '%s' 'C:\'
    fi
    """#
    let expected: [(CodeSyntaxHighlighter.Kind, String)] = [
        (.keyword, "if"), (.string, #""$count""#), (.number, "2"), (.keyword, "then"),
        (.string, #"'%s\n'"#), (.string, #""a\"b $count""#), (.string, #"$'x\tit\'s'"#),
        (.string, #""$#""#), (.comment, "# retry"), (.string, "'%s'"), (.string, #"'C:\'"#), (.keyword, "fi")
    ]
    for marker in ["SH", "bAsH", "shell", "zsh"] {
        try expectTokens(in: code, language: marker, matching: expected)
    }
}

@Test func ac1_15SQL() throws {
    let code = #"""
    SeLeCt "select", 'it''s -- data', 1.25e-2
    FROM events -- visible rows
    WHERE id >= 42 /* outer /* nested */ still comment */ AND note = 'C:\';
    """#
    try expectTokens(in: code, language: "sQL", matching: [
        (.keyword, "SeLeCt"), (.string, "'it''s -- data'"), (.number, "1.25e-2"),
        (.keyword, "FROM"), (.comment, "-- visible rows"), (.keyword, "WHERE"), (.number, "42"),
        (.comment, "/* outer /* nested */ still comment */"), (.keyword, "AND"), (.string, #"'C:\'"#)
    ])
}

@Test func ac1_15JSON() throws {
    let code = #"""
    {
      // Flags copied from the example.
      "name": "a \"quote\" and \\ slash",
      "values": [true, false, null, -1.2e+3, 0] /* end of values */
    }
    """#
    try expectTokens(in: code, language: "JsOn", matching: [
        (.comment, "// Flags copied from the example."), (.string, #""name""#),
        (.string, #""a \"quote\" and \\ slash""#), (.string, #""values""#),
        (.keyword, "true"), (.keyword, "false"), (.keyword, "null"), (.number, "-1.2e+3"),
        (.number, "0"), (.comment, "/* end of values */")
    ])
}

@Test func ac1_15UnsupportedAndMissingMarkers() {
    for marker in [nil, "", "swift", "python snippet"] {
        #expect(CodeSyntaxHighlighter.tokens(in: "return 42 # example", language: marker).isEmpty)
    }
}

@Test func ac1_15UnterminatedStrings() throws {
    try expectTokens(in: "\"unfinished\r\nreturn 42", language: "python", matching: [
        (.string, "\"unfinished"), (.keyword, "return"), (.number, "42")
    ])
    try expectTokens(in: "'''unfinished\nreturn 42", language: "python", matching: [
        (.string, "'''unfinished\nreturn 42")
    ])
    try expectTokens(in: "echo $'unfinished\\", language: "bash", matching: [(.string, "$'unfinished\\")])
    try expectTokens(in: "SELECT 'unfinished", language: "sql", matching: [
        (.keyword, "SELECT"), (.string, "'unfinished")
    ])
    try expectTokens(in: "\"unfinished\\\ntrue", language: "json", matching: [
        (.string, "\"unfinished\\"), (.keyword, "true")
    ])
}

@Test func ac1_15UnterminatedComments() throws {
    try expectTokens(in: "/* unfinished\nSELECT 42", language: "sql", matching: [
        (.comment, "/* unfinished\nSELECT 42")
    ])
    try expectTokens(in: "/* unfinished\ntrue", language: "json", matching: [(.comment, "/* unfinished\ntrue")])
    try expectTokens(in: "# no final line break", language: "python", matching: [(.comment, "# no final line break")])
}

@Test func ac1_15TwentyThousandCharacterLine() {
    let identifier = String(repeating: "x", count: 20_000)
    #expect(CodeSyntaxHighlighter.tokens(in: identifier, language: "python").isEmpty)
    let quoted = "\"" + String(repeating: "x", count: 19_998) + "\""
    let tokens = CodeSyntaxHighlighter.tokens(in: quoted, language: "json")
    #expect(tokens.map(\.kind) == [.string])
    #expect(tokens.map(\.range) == [NSRange(location: 0, length: 20_000)])
}

@Test func ac1_15EmptyCode() {
    #expect(CodeSyntaxHighlighter.tokens(in: "", language: "python").isEmpty)
}

@Test func ac1_15UTF16Ranges() throws {
    let code = "🐸 한글return = '한🐸e\u{0301}'; return 42 # 🐸"
    try expectTokens(in: code, language: "python", matching: [
        (.string, "'한🐸e\u{0301}'"), (.keyword, "return"), (.number, "42"), (.comment, "# 🐸")
    ])
    let tokens = CodeSyntaxHighlighter.tokens(in: code, language: "python")
    #expect(tokens.first?.range == NSRange(location: 14, length: 7))
}

private func expectTokens(
    in code: String, language: String, matching expected: [(CodeSyntaxHighlighter.Kind, String)]
) throws {
    let source = code as NSString
    let tokens = CodeSyntaxHighlighter.tokens(in: code, language: language)
    #expect(tokens.map(\.kind) == expected.map(\.0))
    let slices = try tokens.map { token in
        let range = token.range
        try #require(range.location >= 0 && range.location <= source.length)
        try #require(range.length > 0 && range.length <= source.length - range.location)
        return source.substring(with: range)
    }
    #expect(slices == expected.map(\.1))
}
