struct SequenceLayoutBuilder {
    let diagram: SequenceDiagram
    let rows: SequenceRows
    let columns: SequenceColumns
    let metrics: MermaidLayoutMetrics

    init(
        _ diagram: SequenceDiagram, metrics: MermaidLayoutMetrics, text: LayoutTextMeasurer
    ) throws(MermaidLayoutFailure) {
        self.diagram = diagram
        self.metrics = metrics
        rows = try SequenceRows(diagram, text: text)
        columns = SequenceColumns(rows, metrics: metrics)
    }

    func layout() throws(MermaidLayoutFailure) -> SequenceLayout {
        let headHeight = diagram.participants.indices.map { index in
            headerContentHeight(index) + 2 * metrics.padding
        }.max() ?? 0
        let height = max(38, headHeight)
        let start = metrics.padding + height
        var timeline = SequenceTimeline(columns: columns, participants: diagram.participants,
                                        metrics: metrics, start: start)
        timeline.cursor += timeline.gap
        let bounds = timeline.place(rows.events, depth: 0)
        let end = timeline.cursor
        timeline.finishActivations(at: end)
        let size = MermaidSize(width: max(columns.rightEdge, bounds?.maxX ?? 0) + metrics.padding,
                               height: end + (metrics.mirrorsParticipants ? height : 0) + metrics.padding)
        try MermaidLayoutLimits.checkSize(size)
        let participants = diagram.participants.enumerated().map { index, participant in
            let header = header(index, top: metrics.padding, height: height)
            let footer = metrics.mirrorsParticipants ? self.header(index, top: end, height: height) : nil
            let lifeline = lifeline(for: index, from: start, to: end, timeline: timeline)
            return SequenceLayout.Participant(id: participant.id, kind: participant.kind, header: header,
                                              footer: footer, lifeline: lifeline)
        }
        return .init(size: size, participants: participants, activations: timeline.activations,
                     messages: timeline.messages, notes: timeline.notes, blocks: timeline.blocks)
    }

    private func headerContentHeight(_ index: Int) -> Double {
        rows.headerLabels[index].size.height + (diagram.participants[index].kind == .participant ? 0 : 40)
    }

    private func header(_ index: Int, top: Double, height: Double) -> SequenceLayout.ParticipantHeader {
        let center = columns.centers[index]
        let width = columns.widths[index]
        let frame = MermaidRect(x: center - width / 2, y: top, width: width, height: height)
        let text = rows.headerLabels[index]
        let contentTop = frame.midY - headerContentHeight(index) / 2
        let symbol = diagram.participants[index].kind == .participant ? nil
            : MermaidRect(x: center - 16, y: contentTop, width: 32, height: 32)
        let label = text.placed(at: .init(x: center - text.size.width / 2,
                                         y: symbol.map { $0.maxY + 8 } ?? contentTop))
        return .init(frame: frame, cornerRadius: frame.radius(metrics.cornerRadius), label: label, symbolFrame: symbol)
    }

    private func lifeline(
        for index: Int, from start: Double, to end: Double, timeline: SequenceTimeline
    ) -> [MermaidLine] {
        let center = columns.centers[index]
        let id = diagram.participants[index].id
        let covered = timeline.activations.filter { $0.participantID == id }.map(\.frame) + timeline.notes.map(\.frame)
        let intervals = covered.filter { center >= $0.minX && center <= $0.maxX }.sorted { $0.minY < $1.minY }
        var segments: [MermaidLine] = []
        var top = start
        for frame in intervals {
            appendSegment(from: top, to: min(end, frame.minY), at: center, into: &segments)
            top = max(top, frame.maxY)
        }
        appendSegment(from: top, to: end, at: center, into: &segments)
        return segments
    }

    private func appendSegment(
        from top: Double, to bottom: Double, at center: Double, into lines: inout [MermaidLine]
    ) {
        guard bottom > top else { return }
        lines.append(.init(start: .init(x: center, y: top), end: .init(x: center, y: bottom)))
    }
}
