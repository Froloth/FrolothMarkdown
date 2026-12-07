import FrolothMermaid
import Testing

// Examples adapted from https://mermaid.js.org/syntax/sequenceDiagram.html.
struct SequenceDiagramTests {
    @Test func implicitParticipants() throws {
        let diagram = try sequence("""
            sequenceDiagram
            Alice->>John: Hello John!
            John-->>Alice: Great!
            Alice-)John: See you later!
            """)
        #expect(diagram.participants.map(\.id) == ["Alice", "John"])
        #expect(diagram.participants.map(\.kind) == [.participant, .participant])
        let messages = diagram.events.compactMap(\.message)
        #expect(messages.map(\.sourceID) == ["Alice", "John", "Alice"])
        #expect(messages.map(\.destinationID) == ["John", "Alice", "John"])
        #expect(messages.map(\.text) == ["Hello John!", "Great!", "See you later!"])
    }

    @Test func declarationsAndAliases() throws {
        let diagram = try sequence("""
            sequenceDiagram
            actor A as Alice
            participant J as John<br/>Smith
            participant DB@{ "type": "database", "alias": "Internal DB" } as External DB
            actor API@{ "alias": "API Gateway" }
            J->>A: Hello
            A->>B: Hello
            """)
        #expect(diagram.participants.map(\.id) == ["A", "J", "DB", "API", "B"])
        #expect(diagram.participants.map(\.label) == ["Alice", "John\nSmith", "External DB", "API Gateway", "B"])
        #expect(diagram.participants.map(\.kind) == [.actor, .participant, .database, .actor, .participant])
    }

    @Test func standardMessages() throws {
        let kinds = ["->", "-->", "->>", "-->>", "<<->>", "<<-->>", "-x", "--x", "-)", "--)"]
        let source = kinds.map { "Alice\($0)John: Message" }.joined(separator: "; ")
        let messages = try sequence("sequenceDiagram; " + source).events.compactMap(\.message)
        #expect(messages.map(\.dotted) == [false, true, false, true, false, true, false, true, false, true])
        #expect(messages.map(\.startHead) == [.none, .none, .none, .none, .arrow, .arrow, .none, .none, .none, .none])
        #expect(messages.map(\.endHead) == [.none, .none, .arrow, .arrow, .arrow, .arrow, .cross, .cross, .open, .open])
    }

    @Test func halfArrowsAndCenterConnections() throws {
        let diagram = try sequence(#"""
            sequenceDiagram
            Alice-|\John: Top
            Alice--|/John: Bottom
            Alice/|-John: Reverse top
            Alice\|--John: Reverse bottom
            Alice-\\John: Top stick
            Alice--//John: Bottom stick
            Alice//-John: Reverse top stick
            Alice\\--John: Reverse bottom stick
            Alice->>()John: Hello
            Alice()->>John: How are you?
            John()->>()Alice: Great!
            """#)
        let messages = diagram.events.compactMap(\.message)
        #expect(messages.map(\.dotted) == [false, true, false, true, false, true, false, true, false, false, false])
        #expect(messages.map(\.startHead) == [
            .none, .none, .halfTop, .halfBottom, .none, .none, .stickTop, .stickBottom, .none, .none, .none
        ])
        #expect(messages.map(\.endHead) == [
            .halfTop, .halfBottom, .none, .none, .stickTop, .stickBottom, .none, .none, .arrow, .arrow, .arrow
        ])
        #expect(messages.suffix(3).map(\.startsAtCenter) == [false, true, true])
        #expect(messages.suffix(3).map(\.endsAtCenter) == [true, false, true])
    }

    @Test func explicitAndStackedActivations() throws {
        let diagram = try sequence("""
            sequenceDiagram
            activate John
            Alice->>+John: Hello
            John-->>-Alice: Hi
            deactivate John
            """)
        #expect(diagram.events.count == 6)
        #expect(diagram.events.prefix(2).first == .activation(participant: "John", active: true))
        #expect(diagram.events.dropFirst(1).first?.message?.text == "Hello")
        #expect(diagram.events.dropFirst(2).first == .activation(participant: "John", active: true))
        #expect(diagram.events.dropFirst(3).first?.message?.text == "Hi")
        #expect(Array(diagram.events.suffix(2)) == Array(repeating: .activation(participant: "John", active: false),
                                                       count: 2))
    }

    @Test func notesCommentsAndText() throws {
        let diagram = try sequence("""
            sequenceDiagram
            participant John
            Note right of John: Text in note
            %% Alice->>Ghost: this is a comment
            Alice->John: Hello John,<br/>how are you? #9829; #59; "Hello
            note left of Alice: Another note
            Note over John: One lifeline
            Note over Alice,John: A typical interaction<br/>on two lines
            """)
        #expect(diagram.participants.map(\.id) == ["John", "Alice"])
        #expect(diagram.events.first == .note(position: .rightOf, participants: ["John"], text: "Text in note"))
        #expect(diagram.events.compactMap(\.message).map(\.text) == ["Hello John,\nhow are you? ♥ ; \"Hello"])
        #expect(Array(diagram.events.suffix(3)) == [
            .note(position: .leftOf, participants: ["Alice"], text: "Another note"),
            .note(position: .over, participants: ["John"], text: "One lifeline"),
            .note(position: .over, participants: ["Alice", "John"], text: "A typical interaction\non two lines")
        ])
    }

    @Test func loopsAlternativesAndOptions() throws {
        let diagram = try sequence("""
            sequenceDiagram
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
            """)
        let loop = try branches(diagram.events.first, .loop)
        #expect(loop.map(\.label) == ["Every minute"])
        let children = try #require(loop.first?.events)
        let alternative = try branches(children.first, .alt)
        #expect(alternative.map(\.label) == ["is sick", "is well"])
        #expect(alternative.compactMap { $0.events.first?.message?.text } == ["Not so good :(", "Feeling fresh"])
        let optional = try branches(children.last, .opt)
        #expect(optional.map(\.label) == ["Extra response"])
        #expect(optional.first?.events.first?.message?.text == "Thanks for asking")
    }

    @Test func nestedParallelBranches() throws {
        let diagram = try sequence("""
            sequenceDiagram
            par Alice to Bob
                Alice->>Bob: Go help John
            and Alice to John
                Alice->>John: Today
                par John to Charlie
                    John->>Charlie: Can we do this?
                and John to Diana
                    John->>Diana: Can you help?
                end
            end
            """)
        let parallel = try branches(diagram.events.first, .par)
        #expect(parallel.map(\.label) == ["Alice to Bob", "Alice to John"])
        #expect(parallel.compactMap { $0.events.first?.message?.destinationID } == ["Bob", "John"])
        let inner = try branches(parallel.last?.events.last, .par)
        #expect(inner.map(\.label) == ["John to Charlie", "John to Diana"])
        #expect(inner.compactMap { $0.events.first?.message?.destinationID } == ["Charlie", "Diana"])
    }

    @Test func criticalOptionsAndBreak() throws {
        let diagram = try sequence("""
            sequenceDiagram
            critical Connect to the DB
                Service-->DB: connect
            option Network timeout
                break when booking fails
                    Service-->Consumer: show failure
                end
            option Credentials rejected
                Service-->Service: Log error
            end
            """)
        let critical = try branches(diagram.events.first, .critical)
        #expect(critical.map(\.label) == ["Connect to the DB", "Network timeout", "Credentials rejected"])
        #expect(critical.first?.events.first?.message?.destinationID == "DB")
        let stop = try branches(critical.dropFirst().first?.events.first, .break)
        #expect(stop.map(\.label) == ["when booking fails"])
        #expect(stop.first?.events.first?.message?.destinationID == "Consumer")
        #expect(critical.last?.events.first?.message?.text == "Log error")
    }

    @Test func nestedBackgroundsAndAutonumber() throws {
        let diagram = try sequence("""
            sequenceDiagram
            autonumber
            rect rgb(191, 223, 255)
                Alice->>John: Hello
                rect rgba(0, 0, 255, .1)
                    John-->>Alice: Great!
                end
            end
            autonumber 10.15 2.5
            Alice->>Bob: How about you?
            """)
        #expect(diagram.events.first == .autonumber(start: 1, increment: 1))
        guard case let .block(.rect(outerColor), outer) = diagram.events.dropFirst().first,
              case let .block(.rect(innerColor), inner) = outer.first?.events.last else {
            Issue.record("Expected nested rect blocks")
            return
        }
        #expect([outerColor.red, outerColor.green, outerColor.blue] == [191, 223, 255])
        #expect(outerColor.alpha == 1)
        #expect([innerColor.red, innerColor.green, innerColor.blue] == [0, 0, 255])
        #expect(innerColor.alpha == 0.1)
        #expect(inner.first?.events.first?.message?.text == "Great!")
        #expect(diagram.events.dropFirst(2).first == .autonumber(start: 10.15, increment: 2.5))
    }
}

private extension SequenceDiagram.Event {
    var message: SequenceDiagram.Message? {
        if case let .message(value) = self { return value }
        return nil
    }
}

private func sequence(
    _ source: String, at location: SourceLocation = #_sourceLocation
) throws -> SequenceDiagram {
    let result = MermaidParser.parse(source)
    guard case let .parsed(.sequence(diagram)) = result else {
        Issue.record("Expected a sequence diagram, got \(result)", sourceLocation: location)
        throw MermaidParseFailure.malformed
    }
    return diagram
}

private func branches(
    _ event: SequenceDiagram.Event?, _ expected: SequenceDiagram.BlockKind,
    at location: SourceLocation = #_sourceLocation
) throws -> [SequenceDiagram.Branch] {
    guard case let .block(kind, branches) = event, kind == expected else {
        Issue.record("Expected a \(expected) block, got \(String(describing: event))", sourceLocation: location)
        throw MermaidParseFailure.malformed
    }
    return branches
}
