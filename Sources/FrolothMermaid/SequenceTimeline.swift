struct SequenceTimeline {
    let columns: SequenceColumns
    let participants: [SequenceDiagram.Participant]
    let metrics: MermaidLayoutMetrics
    var cursor: Double
    var activationY: Double
    var messages: [SequenceLayout.Message] = []
    var notes: [SequenceLayout.Note] = []
    var blocks: [SequenceLayout.Block] = []
    private(set) var activations: [SequenceLayout.Activation] = []
    private var openActivations: [[Int]]

    init(
        columns: SequenceColumns, participants: [SequenceDiagram.Participant],
        metrics: MermaidLayoutMetrics, start: Double
    ) {
        self.columns = columns
        self.participants = participants
        self.metrics = metrics
        cursor = start
        activationY = start
        openActivations = Array(repeating: [], count: participants.count)
    }

    var gap: Double { max(10, metrics.rankSpacing / 2) }

    mutating func place(_ events: [SequenceRows.Event], depth: Int) -> MermaidRect? {
        var bounds: MermaidRect?
        for (index, event) in events.enumerated() {
            let frame: MermaidRect
            switch event {
            case .message(let message):
                let next = events.dropFirst(index + 1).first
                let activatesRecipient = if case .activation(let participant, true)? = next {
                    participant == message.recipient
                } else {
                    false
                }
                frame = placeMessage(message, activatesRecipient: activatesRecipient)
            case .activation(let participant, let active): frame = activate(participant, active: active)
            case .note(let note): frame = placeNote(note)
            case .block(let block): frame = placeBlock(block, depth: depth)
            }
            bounds = bounds?.union(frame) ?? frame
        }
        return bounds
    }

    mutating func finishActivations(at end: Double) {
        for stack in openActivations {
            for index in stack { close(index, at: end) }
        }
        activations.removeAll { $0.frame.size.height == 0 }
    }

    private mutating func activate(_ participant: Int, active: Bool) -> MermaidRect {
        if active {
            let frame = activationFrame(participant)
            openActivations[participant].append(activations.count)
            activations.append(.init(participantID: participants[participant].id, frame: frame))
            return frame
        }
        if let index = openActivations[participant].popLast() {
            close(index, at: activationY)
            let frame = activations[index].frame
            return .init(x: frame.minX, y: activationY, width: frame.size.width, height: 0)
        }
        return .init(x: columns.centers[participant], y: activationY, width: 0, height: 0)
    }

    private func activationFrame(_ participant: Int) -> MermaidRect {
        let offset = Double(openActivations[participant].count) * SequenceColumns.activationStep
        let width = SequenceColumns.activationWidth
        return .init(x: columns.centers[participant] + offset - width / 2, y: activationY, width: width, height: 0)
    }

    private mutating func close(_ index: Int, at end: Double) {
        let bar = activations[index]
        let frame = bar.frame
        let height = max(0, end - frame.minY)
        activations[index] = .init(participantID: bar.participantID,
                                   frame: .init(x: frame.minX, y: frame.minY, width: frame.size.width, height: height))
    }

    private func connection(_ participant: Int, toRight: Bool, center: Bool, entering: Bool = false) -> Double {
        guard !center else { return columns.centers[participant] }
        let bar = entering ? activationFrame(participant)
            : openActivations[participant].last.map { activations[$0].frame }
        guard let bar else { return columns.centers[participant] }
        return toRight ? bar.maxX : bar.minX
    }

    private mutating func placeMessage(_ message: SequenceRows.Message, activatesRecipient: Bool) -> MermaidRect {
        let model = message.model
        let sender = message.sender
        let recipient = message.recipient
        let loop = sender == recipient
        let toRight = sender <= recipient
        let from = connection(sender, toRight: toRight, center: model.startsAtCenter)
        let targetX = connection(recipient, toRight: loop || !toRight, center: model.endsAtCenter,
                                 entering: activatesRecipient)
        let textHeight = max(message.label.size.height, message.badgeSize.height)
        let rowY = cursor + textHeight + 8
        let endY = rowY + (loop ? 24 : 0)
        let path = messagePath(from: from, to: targetX, rowY: rowY, endY: endY, loopWidth: message.loopWidth)
        let center = loop ? max(from, targetX) + message.loopWidth / 2 : (from + targetX) / 2
        let textLeft = center - message.textWidth / 2
        let textY = cursor + textHeight / 2
        let badgeWidth = message.number == nil ? 0 : message.badgeSize.width + 6
        let label = message.label.centered(at: .init(
            x: textLeft + (toRight ? badgeWidth : 0) + message.label.size.width / 2, y: textY
        ))
        let badgeX = toRight ? textLeft : textLeft + message.label.size.width + 6
        let numberFrame = message.number.map { _ in
            MermaidRect(x: badgeX, y: textY - message.badgeSize.height / 2,
                        width: message.badgeSize.width, height: message.badgeSize.height)
        }
        messages.append(.init(sourceID: model.sourceID, destinationID: model.destinationID, dotted: model.dotted,
                              path: path, startHead: path.head(model.startHead, atStart: true),
                              endHead: path.head(model.endHead, atStart: false), label: label,
                              number: numberFrame.flatMap { message.number?.centered(at: $0.center) },
                              numberFrame: numberFrame))
        activationY = endY
        let bounds = messageBounds(path: path, left: min(columns.centers[sender], columns.centers[recipient]),
                                   right: max(columns.centers[sender], columns.centers[recipient]), bottom: endY)
        cursor = endY + gap
        return bounds
    }

    private func messagePath(
        from: Double, to targetX: Double, rowY: Double, endY: Double, loopWidth: Double
    ) -> MermaidPath {
        let start = MermaidPoint(x: from, y: rowY)
        let end = MermaidPoint(x: targetX, y: endY)
        guard endY > rowY else { return .init(points: [start, end]) }
        let side = max(from, targetX) + loopWidth
        return .init(points: [start, .init(x: side, y: rowY), .init(x: side, y: endY), end])
    }

    private func messageBounds(path: MermaidPath, left: Double, right: Double, bottom: Double) -> MermaidRect {
        let minX = min(left, path.points.map(\.x).min() ?? left)
        let maxX = max(right, path.points.map(\.x).max() ?? right)
        return .init(x: minX, y: cursor, width: maxX - minX, height: bottom - cursor)
    }

    private mutating func placeNote(_ note: SequenceRows.Note) -> MermaidRect {
        let first = columns.centers[note.first]
        let last = columns.centers[note.last]
        let minimumWidth = note.label.size.width + 2 * metrics.padding
        let inset = SequenceColumns.noteGap
        let width = note.position == .over && note.first != note.last
            ? max(minimumWidth, last - first + 2 * inset) : minimumWidth
        let left = switch note.position {
        case .leftOf: first - inset - width
        case .rightOf: first + columns.activationReach[note.first] + inset
        case .over: (first + last - width) / 2
        }
        let frame = MermaidRect(x: left, y: cursor, width: width, height: note.label.size.height + 2 * metrics.padding)
        notes.append(.init(frame: frame, label: note.label.centered(at: frame.center)))
        cursor = frame.maxY + gap
        activationY = frame.maxY
        return frame
    }
}
