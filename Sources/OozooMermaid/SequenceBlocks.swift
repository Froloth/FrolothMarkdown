extension SequenceTimeline {
    mutating func placeBlock(_ block: SequenceRows.Block, depth: Int) -> MermaidRect {
        let index = blocks.count
        let top = cursor
        let inset = SequenceColumns.blockInset(metrics)
        blocks.append(.init(kind: block.kind, depth: depth, frame: .init(size: .zero), keyword: nil, sections: []))
        var bounds: MermaidRect?
        var sectionTops: [Double] = []
        var minimumWidth = 0.0
        for (sectionIndex, section) in block.sections.enumerated() {
            sectionTops.append(cursor)
            let keyword = sectionIndex == 0 ? block.keyword : nil
            let headerHeight = max(keyword?.size.height ?? 0, section.label?.size.height ?? 0)
            let keywordWidth = keyword.map { $0.size.width + inset } ?? 0
            minimumWidth = max(minimumWidth, keywordWidth + (section.label?.size.width ?? 0) + 2 * inset)
            cursor += inset + headerHeight + (headerHeight > 0 ? inset / 2 : 0)
            activationY = cursor
            if let sectionBounds = place(section.events, depth: depth + 1) {
                bounds = bounds?.union(sectionBounds) ?? sectionBounds
            }
            cursor += inset / 2
        }
        let left = (bounds?.minX ?? columns.centers[0]) - inset
        let right = (bounds?.maxX ?? columns.centers[columns.centers.count - 1]) + inset
        let frame = MermaidRect(x: left, y: top, width: max(minimumWidth, right - left), height: cursor - top)
        let keyword = block.keyword?.placed(at: .init(x: left + inset, y: top + inset))
        let sections = block.sections.enumerated().map { sectionIndex, section in
            let sectionTop = sectionTops[sectionIndex]
            let shift = sectionIndex == 0 ? (keyword.map { $0.frame.size.width + inset } ?? 0) : 0
            let label = section.label?.placed(at: .init(x: left + inset + shift, y: sectionTop + inset))
            let divider = sectionIndex == 0 ? nil : MermaidLine(
                start: .init(x: left, y: sectionTop), end: .init(x: frame.maxX, y: sectionTop)
            )
            return SequenceLayout.BlockSection(label: label, divider: divider)
        }
        blocks[index] = .init(kind: block.kind, depth: depth, frame: frame, keyword: keyword, sections: sections)
        activationY = cursor
        cursor += gap
        return frame
    }
}
