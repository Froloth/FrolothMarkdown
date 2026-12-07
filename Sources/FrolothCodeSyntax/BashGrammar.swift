extension CodeSyntaxGrammar {
    static let bash = Self(
        markers: ["sh", "bash", "shell", "zsh"],
        keywords: "case coproc do done elif else esac fi for function if in select then time until while",
        strings: StringRule.quoted(["'"])
            + StringRule.quoted(["\""], escape: .backslash())
            + StringRule.quoted(["'", "\""], prefixes: ["$"], escape: .backslash()),
        lineComments: [.init("#", requiresWordStart: true)],
        numbers: .init(integerRadices: ["x": 16, "X": 16], rejectsWordSuffix: true),
        words: .init(
            separators: [" ", "\t", "\n", "\r", "|", "&", ";", "(", ")", "<", ">"],
            bareEscape: "\\", expansionPrefix: "$"
        )
    )
}
