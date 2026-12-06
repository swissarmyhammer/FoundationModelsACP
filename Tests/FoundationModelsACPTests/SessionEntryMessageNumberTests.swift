import Foundation
import Testing

@testable import FoundationModelsACP

@Suite struct SessionEntryMessageNumberTests {
    private static func entries(_ updates: [String]) throws -> [SessionEntry] {
        let updates = try updates.map { try JSONDecoder().decode(SessionUpdate.self, from: Data($0.utf8)) }
        return SessionMergeEngine(replaying: updates).entries
    }

    private static func agent(_ id: String, _ text: String) -> String {
        #"{"sessionUpdate":"agent_message_chunk","messageId":"\#(id)","content":{"type":"text","text":"\#(text)"}}"#
    }

    private static let unknown = #"{"sessionUpdate":"future_update","value":1}"#
    private static let compaction = #"{"sessionUpdate":"compaction_update","compactionId":"k1","status":"completed"}"#

    @Test func aTranscriptWithNoEntryHasNoNumber() {
        #expect(SessionEntry.messageNumbers(of: []) == [])
    }

    @Test func anUnknownEntryHasNoNumberAndEachOtherEntryHasOne() throws {
        let entries = try Self.entries([Self.agent("a1", "One."), Self.unknown, Self.compaction, Self.agent("a2", "Two.")])
        #expect(SessionEntry.messageNumbers(of: entries) == [1, nil, 2, 3])
    }

    @Test func theStreamPartsOfOneMessageHaveOneNumber() throws {
        let entries = try Self.entries([Self.agent("a1", "One "), Self.agent("a1", "message.")])
        #expect(SessionEntry.messageNumbers(of: entries) == [1])
    }

    @Test func theNumbersStayWhenTheTranscriptGrows() throws {
        let start = [Self.agent("a1", "One."), Self.unknown, Self.agent("a2", "Two.")]
        let before = try Self.entries(start)
        let after = try Self.entries(start + [Self.agent("a1", " More."), Self.agent("a3", "Three.")])
        #expect(after.prefix(before.count).map(\.id) == before.map(\.id))
        #expect(SessionEntry.messageNumbers(of: before) == [1, nil, 2])
        #expect(SessionEntry.messageNumbers(of: after) == [1, nil, 2, 3])
    }
}
