import FrolothMermaid
import Testing

struct SequenceLayoutTests {
    @Test func ac1_19_sequenceParticipantsMessagesAndActivation() throws {
        let layout = try checkSequence("""
            sequenceDiagram
            actor A as Alice
            participant J as John<br/>Smith
            activate J
            A->>+J: A long message needs room between the participant columns
            J-->>-J: Work
            J-->>A: Great!
            deactivate J
            Note over A,J: The note spans two lifelines
            """, metrics: .init(mirrorsParticipants: true))
        #expect(layout.participants.map(\.id) == ["A", "J"])
        #expect(layout.participants[0].header.frame.midX < layout.participants[1].header.frame.midX)
        #expect(layout.participants[0].header.symbolFrame != nil)
        #expect(layout.participants[1].header.label.lines.map(\.text) == ["John", "Smith"])
        #expect(layout.participants.allSatisfy { $0.footer != nil && !$0.lifeline.isEmpty })
        let first = layout.messages[0]
        let work = layout.messages[1]
        let last = layout.messages[2]
        #expect(first.label.frame.maxY < work.label.frame.minY)
        #expect(work.label.frame.maxY < last.label.frame.minY)
        #expect(work.path.points.count == 4)
        #expect(work.endHead.tip.y > work.startHead.tip.y)
        #expect(work.dotted)
        #expect(first.label.frame.minX > layout.participants[0].header.frame.midX)
        #expect(first.label.frame.maxX < layout.participants[1].header.frame.midX)
        #expect(layout.activations.count == 2)
        #expect(first.endHead.tip.x == layout.activations[1].frame.minX)
        #expect(layout.activations[0].frame.minX < layout.activations[1].frame.minX)
        #expect(layout.activations[0].frame.minY < layout.activations[1].frame.minY)
        #expect(layout.activations[0].frame.maxY > layout.activations[1].frame.maxY)
        let note = try #require(layout.notes.first)
        #expect(note.frame.minX < layout.participants[0].header.frame.midX)
        #expect(note.frame.maxX > layout.participants[1].header.frame.midX)
    }

    @Test func ac1_19_sequenceNestedBlocksAndNumbering() throws {
        let layout = try checkSequence("""
            sequenceDiagram
            autonumber
            loop Every minute
                alt is sick
                    Bob->>Alice: Not so good :(
                else is well
                    Bob->>Alice: Feeling fresh
                end
                opt Extra response
                    Bob->>Alice: Thanks for asking
                end
            end
            autonumber 10.15 2.5
            par request
                Alice->>Bob: Hello
            and reply
                critical verify
                    Bob-->>Alice: Great!
                option fail
                    break stop
                        Bob-xAlice: Failed
                    end
                end
            end
            rect rgba(0, 0, 255, .1)
                Bob-)Alice: Later
            end
            """)
        #expect(layout.blocks.map(\.depth) == [0, 1, 1, 0, 1, 2, 0])
        #expect(layout.blocks.compactMap { $0.keyword?.lines.first?.text } ==
                ["loop", "alt", "opt", "par", "critical", "break"])
        let outer = layout.blocks[0]
        let inner = layout.blocks[1]
        #expect(outer.frame.contains(inner.frame))
        #expect(outer.frame.minX < inner.frame.minX)
        #expect(inner.sections.map { $0.label?.lines.first?.text } == ["is sick", "is well"])
        let divider = try #require(inner.sections[1].divider)
        #expect(divider.start.x == inner.frame.minX)
        #expect(divider.end.x == inner.frame.maxX)
        #expect(layout.messages[0].endHead.tip.y < divider.start.y)
        #expect(layout.messages[1].label.frame.minY > divider.start.y)
        #expect(layout.messages.compactMap { $0.number?.lines.first?.text } ==
                ["1", "2", "3", "10.15", "12.65", "15.15", "17.65"])
        #expect(layout.messages.allSatisfy { $0.numberFrame != nil })
        #expect(layout.participants.allSatisfy { $0.footer == nil })
    }
}

@discardableResult
func checkSequence(
    _ source: String, metrics: MermaidLayoutMetrics = .init()
) throws -> SequenceLayout {
    let diagram = try parsedDiagram(source)
    guard case .sequence(let layout) = try checkedLayout(diagram, metrics: metrics) else {
        throw MermaidLayoutFailure.invalidDiagram
    }
    let canvas = MermaidRect(x: 0, y: 0, width: layout.size.width, height: layout.size.height)
    for participant in layout.participants {
        #expect(canvas.contains(participant.header.frame))
        if let footer = participant.footer { #expect(canvas.contains(footer.frame)) }
        for segment in participant.lifeline {
            #expect(canvas.contains(segment.start))
            #expect(canvas.contains(segment.end))
            #expect(segment.start.x == participant.header.frame.midX)
            #expect(segment.start.y < segment.end.y)
        }
    }
    for message in layout.messages {
        #expect(canvas.contains(message.label.frame))
        #expect(message.path.points.allSatisfy { canvas.contains($0) })
        #expect(message.startHead.tip == message.path.points.first)
        #expect(message.endHead.tip == message.path.points.last)
    }
    for note in layout.notes { #expect(canvas.contains(note.frame) && note.frame.contains(note.label.frame)) }
    for activation in layout.activations { #expect(canvas.contains(activation.frame)) }
    for block in layout.blocks { #expect(canvas.contains(block.frame)) }
    return layout
}
