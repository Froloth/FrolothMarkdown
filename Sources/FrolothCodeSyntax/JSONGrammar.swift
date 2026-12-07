extension CodeSyntaxGrammar {
    static let json = Self(
        markers: ["json"],
        keywords: "false null true",
        strings: StringRule.quoted(["\""], escape: .backslash(allowNewline: false), singleLine: true),
        lineComments: [.init("//")],
        blockComments: [.init("/*", "*/")],
        numbers: .init(leadingMinus: true)
    )
}
