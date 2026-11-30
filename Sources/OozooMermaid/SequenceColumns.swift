struct SequenceColumns {
    static let activationWidth = 12.0
    static let activationStep = 6.0
    static let noteGap = 12.0

    let centers: [Double]
    let activationReach: [Double]
    let widths: [Double]
    let rightEdge: Double

    init(_ rows: SequenceRows, metrics: MermaidLayoutMetrics) {
        widths = rows.headerLabels.map { max(68, $0.size.width + 2 * metrics.padding) }
        var requirements = Requirements(widths: widths, padding: metrics.padding)
        requirements.countActivationDepths(in: rows.events)
        requirements.reserveSpace(for: rows.events)
        let inset = Self.blockInset(metrics)
        let first = requirements.rooms[0].left + Double(rows.maxDepth) * inset + metrics.padding
        var centers = [first]
        for index in widths.indices.dropFirst() {
            let gap = requirements.rooms[index - 1].right + requirements.rooms[index].left
                + max(12, metrics.nodeSpacing)
            var center = centers[index - 1] + gap
            for span in requirements.spans[index] {
                center = max(center, centers[span.start] + span.distance)
            }
            centers.append(center)
        }
        self.centers = centers
        activationReach = requirements.activationReach
        rightEdge = (centers.last ?? 0) + (requirements.rooms.last?.right ?? 0)
    }

    static func blockInset(_ metrics: MermaidLayoutMetrics) -> Double { max(10, metrics.padding) }
}

private struct Requirements {
    struct Room {
        var left: Double
        var right: Double
    }

    struct Span {
        let start: Int
        let distance: Double
    }

    private let padding: Double
    var rooms: [Room]
    var spans: [[Span]]
    var activationReach: [Double]
    private var depth: [Int]

    init(widths: [Double], padding: Double) {
        self.padding = padding
        rooms = widths.map { Room(left: $0 / 2, right: $0 / 2) }
        spans = Array(repeating: [], count: widths.count)
        activationReach = Array(repeating: 0, count: widths.count)
        depth = Array(repeating: 0, count: widths.count)
    }

    mutating func countActivationDepths(in events: [SequenceRows.Event]) {
        for event in events {
            switch event {
            case .activation(let index, let active):
                depth[index] = max(0, depth[index] + (active ? 1 : -1))
                if active {
                    let reach = Double(depth[index] - 1) * SequenceColumns.activationStep
                        + SequenceColumns.activationWidth / 2
                    activationReach[index] = max(activationReach[index], reach)
                    rooms[index].right = max(rooms[index].right, reach)
                }
            case .block(let block):
                for section in block.sections { countActivationDepths(in: section.events) }
            default: break
            }
        }
    }

    mutating func reserveSpace(for events: [SequenceRows.Event]) {
        for event in events {
            switch event {
            case .message(let message): reserveMessage(message)
            case .note(let note): reserveNote(note)
            case .block(let block):
                for section in block.sections { reserveSpace(for: section.events) }
            case .activation: break
            }
        }
    }

    private mutating func reserveMessage(_ message: SequenceRows.Message) {
        let source = message.sender
        let target = message.recipient
        if source == target {
            rooms[source].right = max(rooms[source].right, activationReach[source] + message.loopWidth)
        } else {
            let left = min(source, target)
            let clearance = activationReach[left] + SequenceColumns.activationWidth / 2 + 24
            spans[max(source, target)].append(.init(start: left, distance: message.textWidth + clearance))
        }
    }

    private mutating func reserveNote(_ note: SequenceRows.Note) {
        let first = note.first
        let width = note.label.size.width + 2 * padding
        let gap = SequenceColumns.noteGap
        switch note.position {
        case .leftOf: rooms[first].left = max(rooms[first].left, width + gap)
        case .rightOf: rooms[first].right = max(rooms[first].right, width + gap + activationReach[first])
        case .over where first == note.last:
            rooms[first].left = max(rooms[first].left, width / 2)
            rooms[first].right = max(rooms[first].right, width / 2)
        case .over:
            spans[note.last].append(.init(start: first, distance: width - 2 * gap))
        }
    }
}
