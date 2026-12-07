import Foundation
import Testing

@testable import FoundationModelsACP

/// `SessionSearchChunker`: the search chunks of a transcript (D207 (a)).
@Suite struct SessionSearchChunkerTests {
    // MARK: - Helpers

    /// Folds wire updates into entries.
    private static func entries(_ updates: [String]) throws -> [SessionEntry] {
        let decoded = try updates.map { try JSONDecoder().decode(SessionUpdate.self, from: Data($0.utf8)) }
        for update in decoded {
            if case .unknown(let type, _) = update, type != "future_update" {
                Issue.record("a test update decoded as unknown \(type)")
            }
        }
        return SessionMergeEngine(replaying: decoded).entries
    }

    private static func chunks(_ updates: [String]) throws -> [SessionSearchChunk] {
        SessionSearchChunker.chunks(of: try entries(updates))
    }

    private static func user(_ id: String, _ text: String) -> String {
        #"{"sessionUpdate":"user_message_chunk","messageId":"\#(id)","content":{"type":"text","text":\#(json(text))}}"#
    }

    private static func agent(_ id: String, _ text: String) -> String {
        #"{"sessionUpdate":"agent_message_chunk","messageId":"\#(id)","content":{"type":"text","text":\#(json(text))}}"#
    }

    private static func thought(_ id: String, _ text: String) -> String {
        #"{"sessionUpdate":"agent_thought_chunk","messageId":"\#(id)","content":{"type":"text","text":\#(json(text))}}"#
    }

    private static func tool(_ id: String, _ title: String, content: String = "[]") -> String {
        #"{"sessionUpdate":"tool_call_update","toolCallId":"\#(id)","title":\#(json(title)),"status":"completed","content":\#(content)}"#
    }

    private static func terminal(_ id: String, command: String, output: String) -> [String] {
        [
            #"{"sessionUpdate":"terminal_update","terminalId":"\#(id)","command":\#(json(command))}"#,
            #"{"sessionUpdate":"terminal_output_chunk","terminalId":"\#(id)","data":"\#(Data(output.utf8).base64EncodedString())"}"#,
        ]
    }

    private static func json(_ text: String) -> String {
        String(decoding: try! JSONEncoder().encode(text), as: UTF8.self)
    }

    /// The text of the part of a chunk that comes from an entry.
    private static func part(of id: SessionEntry.ID, in chunk: SessionSearchChunk) -> [String] {
        let characters = Array(chunk.text)
        return chunk.entries.filter { $0.id == id }.map { String(characters[$0.range]) }
    }

    // MARK: - Kinds

    @Test func eachKindGivesItsChunk() throws {
        let chunks = try Self.chunks(
            [
                Self.user("u1", "Find the bug."),
                Self.thought("t1", "Look at the parser."),
                Self.agent("a1", "I look."),
                Self.tool("c1", "Read parser.swift", content: #"[{"type":"content","content":{"type":"text","text":"func parse()"}}]"#),
                #"{"sessionUpdate":"plan_update","plan":{"type":"items","planId":"p1","entries":[{"content":"Read","priority":"high","status":"completed"},{"content":"Fix","priority":"high","status":"pending"}]}}"#,
                #"{"sessionUpdate":"session_message","messageId":"m1","senderSessionId":"01ABC","senderMessageId":"x","content":[{"type":"text","text":"Done."}],"_meta":{"sah":{"message":{"sender":{"kind":"session","sessionId":"01ABC","title":"Build"}}}}}"#,
            ]
        )
        #expect(chunks.map(\.kind) == [.user, .thought, .agent, .tool, .plan, .message])
        #expect(chunks.map(\.text) == ["Find the bug.", "Look at the parser.", "I look.", "Read parser.swift\nfunc parse()", "Read\nFix", "Done."])
        #expect(chunks.map(\.title) == ["", "", "", "Read parser.swift", "", ""])
        #expect(chunks.map(\.author) == [nil, nil, nil, nil, nil, "Build"])
        #expect(chunks.map(\.number) == Array(1...6))
        #expect(chunks.map(\.id.searchHitID) == ["user:u1", "thought:t1", "agent:a1", "tool:c1", "plan:p1", "message:m1"])
        #expect(chunks[3].entries == [SessionSearchChunk.EntryRange(id: .toolCall(ToolCallId(rawValue: "c1")), range: 0..<30)])
    }

    @Test func aUserMessageFromAnotherSessionIsAMessageWithItsSender() throws {
        let chunks = try Self.chunks(
            [
                #"{"sessionUpdate":"user_message","messageId":"u1","content":[{"type":"text","text":"Hi."}],"_meta":{"sah":{"message":{"sender":{"kind":"user","sessionId":"01XYZ"}}}}}"#
            ]
        )
        #expect(chunks.map(\.kind) == [.message])
        #expect(chunks.first?.author == "01XYZ")
        #expect(chunks.first?.turn == 1)
    }

    @Test func aSessionMessageWithNoMetaHasItsSenderIdAsAuthor() throws {
        let chunks = try Self.chunks(
            [#"{"sessionUpdate":"session_message","messageId":"m1","senderSessionId":"01ABC","senderMessageId":"x","content":[{"type":"text","text":"Hi."}]}"#]
        )
        #expect(chunks.first?.author == "01ABC")
    }

    @Test func aCompactionAndAnUnknownEntryMakeNoChunk() throws {
        let chunks = try Self.chunks(
            [
                #"{"sessionUpdate":"compaction_update","compactionId":"k1","status":"completed","summary":[{"type":"text","text":"Summary"}]}"#,
                #"{"sessionUpdate":"future_update","value":1}"#,
                #"{"sessionUpdate":"state_update","state":"running"}"#,
            ]
        )
        #expect(chunks.isEmpty)
    }

    // MARK: - One chunk for each message

    @Test func theStreamPartsOfOneResponseAreOneChunk() throws {
        let chunks = try Self.chunks([Self.agent("a1", "One "), Self.agent("a1", "response."), Self.thought("t1", "A "), Self.thought("t1", "thought.")])
        #expect(chunks.map(\.text) == ["One response.", "A thought."])
    }

    @Test func messagesThatFollowOneAnotherDoNotJoin() throws {
        let chunks = try Self.chunks(
            [Self.agent("a1", "One."), Self.agent("a2", "Two."), Self.thought("t1", "Think one."), Self.thought("t2", "Think two.")]
        )
        #expect(chunks.map(\.text) == ["One.", "Two.", "Think one.", "Think two."])
        #expect(chunks.map(\.id.searchHitID) == ["agent:a1", "agent:a2", "thought:t1", "thought:t2"])
    }

    @Test func twoResponsesWithAToolCallBetweenThemAreTwoChunks() throws {
        let chunks = try Self.chunks([Self.agent("a1", "Before."), Self.tool("c1", "Run"), Self.agent("a2", "After.")])
        #expect(chunks.map(\.kind) == [.agent, .tool, .agent])
        #expect(chunks.map(\.text) == ["Before.", "Run", "After."])
    }

    @Test func aLongMessageIsOneChunkWithAllOfItsText() throws {
        let text = String(repeating: "word ", count: 2_000) + "end"  // More than 2,000 characters, the limit of before.
        let chunks = try Self.chunks([Self.agent("a1", text)])
        #expect(chunks.map(\.text) == [text])
        #expect(chunks.first?.entries == [SessionSearchChunk.EntryRange(id: .agentMessage(MessageId(rawValue: "a1")), range: 0..<text.count)])
    }

    // MARK: - Message numbers

    @Test func anUnknownEntryHasNoNumberAndEachOtherEntryHasOne() throws {
        let entries = try Self.entries(
            [
                Self.user("u1", "Go."),
                #"{"sessionUpdate":"future_update","value":1}"#,
                #"{"sessionUpdate":"compaction_update","compactionId":"k1","status":"completed"}"#,
                Self.agent("a1", "Done."),
            ]
        )
        #expect(SessionEntry.messageNumbers(of: entries) == [1, nil, 2, 3])
        // The compaction has a number and makes no chunk.
        #expect(SessionSearchChunker.chunks(of: entries).map(\.number) == [1, 3])
    }

    @Test func theIdsAndTheNumbersStayWhenTheTranscriptGrows() throws {
        // The first agent message has no text yet, so it makes no chunk yet.
        let start = [Self.user("u1", "Go."), Self.agent("a1", ""), Self.tool("c1", "Run")]
        let before = try Self.chunks(start)
        let after = try Self.chunks(start + [Self.agent("a1", "Late text."), Self.agent("a2", "More.")])
        #expect(before.map(\.number) == [1, 3])
        #expect(after.map(\.number) == [1, 2, 3, 4])
        for chunk in before {
            #expect(after.first { $0.id == chunk.id }?.number == chunk.number)
        }
    }

    // MARK: - Turns

    @Test func theTurnStartsAtEachPromptAndEachReceivedMessage() throws {
        let chunks = try Self.chunks(
            [
                Self.agent("a0", "Hello."),
                Self.user("u1", "One."),
                Self.agent("a1", "Answer one."),
                #"{"sessionUpdate":"session_message","messageId":"m1","senderSessionId":"01ABC","senderMessageId":"x","content":[{"type":"text","text":"From afar."}]}"#,
                Self.agent("a2", "Answer two."),
                #"{"sessionUpdate":"session_message","messageId":"m2","senderSessionId":"self","recipientSessionId":"01ABC","recipientMessageId":"y","content":[{"type":"text","text":"Sent."}]}"#,
                Self.user("u2", "Three."),
            ]
        )
        #expect(chunks.map(\.turn) == [0, 1, 1, 2, 2, 2, 3])
    }

    // MARK: - Tool calls and terminals

    @Test func aNamedTerminalJoinsItsToolCallAndAnotherTerminalIsItsOwnChunk() throws {
        let chunks = try Self.chunks(
            [Self.tool("c1", "Run ls", content: #"[{"type":"terminal","terminalId":"term-1"}]"#)]
                + Self.terminal("term-1", command: "ls", output: "a.swift\n")
                + Self.terminal("term-2", command: "pwd", output: "/work\n")
        )
        #expect(chunks.map(\.kind) == [.tool, .tool])
        #expect(chunks[0].text == "Run ls\n$ ls\na.swift")
        #expect(chunks[0].title == "Run ls")
        #expect(Self.part(of: .terminal(TerminalId(rawValue: "term-1")), in: chunks[0]) == ["$ ls\na.swift"])
        #expect(chunks[1].text == "$ pwd\n/work")
        #expect(chunks[1].title == "")
    }

    @Test func aDiffGivesItsPatchOrItsPaths() throws {
        let chunks = try Self.chunks(
            [
                Self.tool("c1", "Edit", content: #"[{"type":"diff","changes":[{"operation":"modify","path":"/a.swift"}],"patch":{"format":"git_patch","text":"-old\n+new\n"}}]"#),
                Self.tool("c2", "Move", content: #"[{"type":"diff","changes":[{"operation":"move","oldPath":"/b","path":"/c"}]}]"#),
            ]
        )
        #expect(chunks.map(\.text) == ["Edit\n-old\n+new", "Move\n/b /c"])
    }

    @Test func aLargeToolOutputIsOneChunkWithAllOfItsText() throws {
        let lines = (0..<10_000).map { "line \($0)" }  // More than 64 KiB, the limit of before.
        let chunks = try Self.chunks(
            [Self.tool("c1", "Big", content: #"[{"type":"terminal","terminalId":"t"}]"#)]
                + Self.terminal("t", command: "cat big", output: lines.joined(separator: "\n"))
        )
        #expect(chunks.map(\.text) == [(["Big", "$ cat big"] + lines).joined(separator: "\n")])
    }

    // MARK: - Dates and stability

    @Test func aChunkHasTheDateOfItsEntryElseOfItsTerminal() throws {
        let entries = try Self.entries(
            [Self.agent("a1", "One."), Self.tool("c1", "Run", content: #"[{"type":"terminal","terminalId":"t"}]"#)]
                + Self.terminal("t", command: "ls", output: "a")
        )
        let terminal = SessionEntry.ID.terminal(TerminalId(rawValue: "t"))
        let call = SessionEntry.ID.toolCall(ToolCallId(rawValue: "c1"))
        let (early, late) = (Date(timeIntervalSince1970: 1_000), Date(timeIntervalSince1970: 2_000))
        #expect(SessionSearchChunker.chunks(of: entries, dates: [terminal: late]).map(\.date) == [nil, late])
        #expect(SessionSearchChunker.chunks(of: entries, dates: [terminal: late, call: early]).map(\.date) == [nil, early])
    }

    @Test func theSameEntriesGiveTheSameChunks() throws {
        let entries = try Self.entries(
            [Self.user("u1", "Go."), Self.agent("a1", String(repeating: "word ", count: 900)), Self.tool("c1", "Run")]
        )
        #expect(SessionSearchChunker.chunks(of: entries) == SessionSearchChunker.chunks(of: entries))
        let replayed = SessionMergeEngine(replaying: SessionMergeEngine(replaying: []).transcriptUpdates + entries.flatMap { $0.replayUpdates(outputPieces: \.outputPieces) }).entries
        #expect(SessionSearchChunker.chunks(of: replayed) == SessionSearchChunker.chunks(of: entries))
    }
}

/// The text form of `SessionEntry.ID`.
@Suite struct SessionEntryIDTextTests {
    static let ids: [SessionEntry.ID] = [
        .userMessage(MessageId(rawValue: "u-1")),
        .agentMessage(MessageId(rawValue: "a:1")),
        .agentThought(MessageId(rawValue: "t1")),
        .toolCall(ToolCallId(rawValue: "call-1")),
        .terminal(TerminalId(rawValue: "term-1")),
        .plan(PlanId(rawValue: "plan-1")),
        .compaction(CompactionId(rawValue: "k1")),
        .sessionMessage(MessageId(rawValue: "m1")),
    ]

    @Test(arguments: ids)
    func eachIdRoundTrips(_ id: SessionEntry.ID) throws {
        let text = try #require(id.searchHitID)
        #expect(SessionEntry.ID(searchHitID: text) == id)
    }

    @Test func theTextFormIsKindColonWireId() {
        #expect(Self.ids.map(\.searchHitID) == [
            "user:u-1", "agent:a:1", "thought:t1", "tool:call-1", "terminal:term-1",
            "plan:plan-1", "compaction:k1", "message:m1",
        ])
    }

    @Test(arguments: ["", "user", "nope:1", "position:7"])
    func aWrongTextIsNotAnId(_ text: String) {
        #expect(SessionEntry.ID(searchHitID: text) == nil)
    }

    /// A replay in another order gives the position of one plan to the other
    /// plan, so a text form with the position would name the wrong plan.
    @Test func anEntryWithNoWireIdHasNoTextForm() {
        let updates = ["first", "second"].map { name in
            SessionUpdate.planUpdate(PlanUpdate(plan: .unknown("_future", .object(["name": .string(name)]))))
        }
        let entries = SessionMergeEngine(replaying: updates).entries
        let reordered = SessionMergeEngine(replaying: updates.reversed()).entries
        #expect(entries.map(\.id) == reordered.map(\.id))
        #expect(entries.map(\.kind) != reordered.map(\.kind))
        #expect(entries.map(\.id.searchHitID) == [nil, nil])
    }
}
