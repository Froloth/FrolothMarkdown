extension CodeSyntaxGrammar {
    static let sql = Self(
        markers: ["sql"],
        keywords: """
        add all alter analyze and any as asc begin between by case cast check collate column commit constraint
        create cross current_date current_time current_timestamp database default delete desc distinct drop else end
        escape except exists false fetch first following foreign from full grant group having in index inner insert
        intersect into is join key last lateral left like limit materialized natural not null nulls offset on only or
        order outer over partition preceding primary range recursive references returning revoke right rollback row
        rows schema select set table then ties transaction true truncate union unique unbounded update using values
        view when where window with
        """,
        keywordCase: .insensitive,
        strings: StringRule.quoted(["'"], escape: .doubled)
            + StringRule.quoted(["\""], escape: .doubled, kind: nil),
        lineComments: [.init("--")],
        blockComments: [.init("/*", "*/", nested: true)],
        numbers: .init(leadingPoint: true, trailingPoint: true)
    )
}
