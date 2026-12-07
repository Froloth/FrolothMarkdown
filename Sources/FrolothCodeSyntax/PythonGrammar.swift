extension CodeSyntaxGrammar {
    static let python = {
        let prefixes = [
            "", "r", "R", "b", "B", "f", "F", "t", "T", "u", "U",
            "rb", "rB", "Rb", "RB", "br", "bR", "Br", "BR",
            "rf", "rF", "Rf", "RF", "fr", "fR", "Fr", "FR",
            "rt", "rT", "Rt", "RT", "tr", "tR", "Tr", "TR"
        ]
        return Self(
            markers: ["py", "python", "python3"],
            keywords: """
            False None True and as assert async await break case class continue def del elif else except finally
            for from global if import in is lambda match nonlocal not or pass raise return try while with yield
            """,
            strings: StringRule.quoted(["'''", "\"\"\""], prefixes: prefixes, escape: .backslash())
                + StringRule.quoted(["'", "\""], prefixes: prefixes, escape: .backslash(), singleLine: true),
            lineComments: [.init("#")],
            numbers: .init(
                leadingPoint: true, trailingPoint: true,
                integerRadices: ["x": 16, "X": 16, "o": 8, "O": 8, "b": 2, "B": 2],
                digitSeparators: true, suffixes: ["j", "J"]
            )
        )
    }()
}
