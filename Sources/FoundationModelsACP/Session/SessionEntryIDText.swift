import Foundation

extension SessionEntry.ID {
    /// The one text form of an entry identifier: `<kind>:<wire id>`, or `nil`
    /// for an entry that has no wire identifier.
    ///
    /// A search hit and a read of a transcript must both carry this value (the
    /// `entryId` of a hit, and `SessionTranscriptMessage.entryID` of
    /// FoundationModelsMultitool). Then a read can find the message of a hit.
    /// A client reads the text with ``init(searchHitID:)``. The kinds are:
    ///
    /// | Case | Text |
    /// |---|---|
    /// | ``userMessage(_:)`` | `user:<messageId>` |
    /// | ``agentMessage(_:)`` | `agent:<messageId>` |
    /// | ``agentThought(_:)`` | `thought:<messageId>` |
    /// | ``toolCall(_:)`` | `tool:<toolCallId>` |
    /// | ``terminal(_:)`` | `terminal:<terminalId>` |
    /// | ``plan(_:)`` | `plan:<planId>` |
    /// | ``compaction(_:)`` | `compaction:<compactionId>` |
    /// | ``sessionMessage(_:)`` | `message:<messageId>` |
    /// | ``unidentified(position:)`` | `nil` |
    ///
    /// The wire id follows the first `:` without change, so a wire id that
    /// has a `:` in it reads back the same.
    ///
    /// An ``unidentified(position:)`` entry has no text form, because its
    /// position can name another entry when an agent replays the transcript
    /// in another order. Only its message number
    /// (``SessionEntry/messageNumbers(of:)``) can name it, when it has one,
    /// and that number can also move on such a replay.
    public var searchHitID: String? {
        switch self {
        case .userMessage(let id): "\(Self.userTag):\(id.rawValue)"
        case .agentMessage(let id): "\(Self.agentTag):\(id.rawValue)"
        case .agentThought(let id): "\(Self.thoughtTag):\(id.rawValue)"
        case .toolCall(let id): "\(Self.toolTag):\(id.rawValue)"
        case .terminal(let id): "\(Self.terminalTag):\(id.rawValue)"
        case .plan(let id): "\(Self.planTag):\(id.rawValue)"
        case .compaction(let id): "\(Self.compactionTag):\(id.rawValue)"
        case .sessionMessage(let id): "\(Self.messageTag):\(id.rawValue)"
        case .unidentified: nil
        }
    }

    /// Reads the text form that ``searchHitID`` writes.
    ///
    /// - Parameter text: The text form, `<kind>:<wire id>`.
    /// - Returns: `nil` when the kind is not known. The text `position:<n>`, which
    ///   an earlier version wrote, also gives `nil`.
    public init?(searchHitID text: String) {
        guard let colon = text.firstIndex(of: ":") else {
            return nil
        }
        let tag = String(text[..<colon])
        let value = String(text[text.index(after: colon)...])
        switch tag {
        case Self.userTag: self = .userMessage(MessageId(rawValue: value))
        case Self.agentTag: self = .agentMessage(MessageId(rawValue: value))
        case Self.thoughtTag: self = .agentThought(MessageId(rawValue: value))
        case Self.toolTag: self = .toolCall(ToolCallId(rawValue: value))
        case Self.terminalTag: self = .terminal(TerminalId(rawValue: value))
        case Self.planTag: self = .plan(PlanId(rawValue: value))
        case Self.compactionTag: self = .compaction(CompactionId(rawValue: value))
        case Self.messageTag: self = .sessionMessage(MessageId(rawValue: value))
        default: return nil
        }
    }

    private static let userTag = "user"
    private static let agentTag = "agent"
    private static let thoughtTag = "thought"
    private static let toolTag = "tool"
    private static let terminalTag = "terminal"
    private static let planTag = "plan"
    private static let compactionTag = "compaction"
    private static let messageTag = "message"
}
