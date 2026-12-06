import Foundation

/// One search item of a session transcript: one message, which is one entry
/// of the merge engine. (D207 (a) of Testudo, changed by the user on
/// 2026-12-06: an item is one message, whatever its length.)
///
/// ``SessionSearchChunker`` makes the chunks from the entries of a
/// ``SessionMergeEngine``. The server and the app use the same chunker, so
/// the same entries always give the same chunks.
public struct SessionSearchChunk: Sendable, Hashable {
    /// The kind of a chunk. The raw value is the word of the `from:` filter
    /// of the search.
    public enum Kind: String, Sendable, Hashable, CaseIterable {
        /// A prompt of the user.
        case user
        /// A response of the agent.
        case agent
        /// A message from another session, or to another session.
        case message
        /// A tool call, with its content, its terminal output and its diffs,
        /// or a terminal that no tool call names.
        case tool
        /// A plan: the text of its items.
        case plan
        /// A thought of the agent.
        case thought
    }

    /// An entry that gives text to a chunk, with the part of
    /// ``SessionSearchChunk/text`` that comes from it. Only a tool call has
    /// more than one: its own entry and the terminals that it names.
    public struct EntryRange: Sendable, Hashable {
        /// The identifier of the entry. ``SessionEntry/ID/searchHitID`` is
        /// its text form.
        public var id: SessionEntry.ID

        /// The range of the entry in ``SessionSearchChunk/text``, in
        /// characters (`Character` values) from the start of the text.
        public var range: Range<Int>

        /// Makes an entry range.
        ///
        /// - Parameters:
        ///   - id: The identifier of the entry.
        ///   - range: The range of the entry in the text, in characters.
        public init(id: SessionEntry.ID, range: Range<Int>) {
            self.id = id
            self.range = range
        }
    }

    /// The identifier of the entry of the chunk. It is unique in the session,
    /// and it does not change when the transcript grows.
    /// ``SessionEntry/ID/searchHitID`` is its text form.
    public var id: SessionEntry.ID

    /// The number of the message in its session, from 1, as
    /// ``SessionEntry/messageNumbers(of:)`` gives it. It does not change when
    /// the transcript grows. An entry with no chunk also has a number, so the
    /// numbers of the chunks can have gaps.
    public var number: Int

    /// The turn of the chunk. It is 0 for the entries before the first
    /// prompt. A user message, and a message that this session received from
    /// another session, start a new turn.
    public var turn: Int

    /// The kind of the chunk.
    public var kind: Kind

    /// The sender of a message from another session: the title of the
    /// sender session, or its identifier when it has no title. `nil` for the
    /// other kinds.
    public var author: String?

    /// The date of the message, or `nil`. For a tool call with no date, it is
    /// the date of the first terminal in ``entries`` that has one.
    public var date: Date?

    /// The title of a tool call. Empty for the other kinds, and for a
    /// terminal that no tool call names.
    public var title: String

    /// All of the text of the message. It is not cut. The search cuts a long
    /// text for its embedder.
    public var text: String

    /// The entries that give the text, in the order of the text, with their
    /// ranges.
    public var entries: [EntryRange]

    /// Makes a chunk.
    public init(
        id: SessionEntry.ID,
        number: Int,
        turn: Int,
        kind: Kind,
        author: String?,
        date: Date?,
        title: String,
        text: String,
        entries: [EntryRange]
    ) {
        self.id = id
        self.number = number
        self.turn = turn
        self.kind = kind
        self.author = author
        self.date = date
        self.title = title
        self.text = text
        self.entries = entries
    }
}

/// Makes the search chunks of a session transcript: at most one for each entry
/// of the merge engine. (D207 (a) of Testudo.)
///
/// The merge engine joins the stream parts of one message, so one response of
/// the agent is one chunk. The chunker joins no messages and cuts no text.
/// The rules:
///
/// - Each user message is one chunk of the kind `user`. A user message with
///   `_meta.sah.message` (``SAH/SessionMessage``) came from another session:
///   it is a chunk of the kind `message`, with its sender as the author.
/// - Each agent message is one chunk of the kind `agent`, and each thought is
///   one chunk of the kind `thought`.
/// - Each `session_message` entry is one chunk of the kind `message`, with
///   its sender as the author.
/// - Each tool call is one chunk of the kind `tool`: the title, the
///   text content, the output of its terminals and the patch text of its
///   diffs (the changed paths when a diff has no patch). A terminal that a
///   tool call names is in the chunk of that tool call. A terminal that no
///   tool call names is a `tool` chunk of its own.
/// - Each plan is one chunk of the kind `plan`: the text of its items, one
///   for each line.
/// - A compaction, an unknown entry, and an entry with no text make no chunk.
public enum SessionSearchChunker {
    /// Makes the chunks of the entries of a transcript.
    ///
    /// The function is pure: the same entries and dates always give the
    /// same chunks.
    ///
    /// - Parameters:
    ///   - entries: The entries, in the order of the transcript
    ///     (``SessionMergeEngine/entries``).
    ///   - dates: The date of each entry that the caller knows. The wire
    ///     gives no date, so the server gives the dates that it recorded.
    /// - Returns: The chunks, in the order of the transcript.
    public static func chunks(
        of entries: [SessionEntry],
        dates: [SessionEntry.ID: Date] = [:]
    ) -> [SessionSearchChunk] {
        var builder = Builder(entries: entries, dates: dates)
        return zip(entries, SessionEntry.messageNumbers(of: entries)).compactMap { entry, number in
            number.flatMap { builder.chunk(of: entry, number: $0) }
        }
    }
}

// MARK: - The builder

extension SessionSearchChunker {
    /// A part of the text of a chunk, before the text is joined.
    fileprivate struct Segment {
        /// The identifier of the entry.
        var id: SessionEntry.ID
        /// The text of the entry.
        var text: String
    }

    /// Goes through the entries one time and makes the chunks.
    fileprivate struct Builder {
        /// The terminal entries, by identifier.
        let terminals: [TerminalId: AccumulatedTerminal]
        /// The terminals that a tool call names. They are in the chunk of
        /// the tool call, not at their own position.
        let namedTerminals: Set<TerminalId>
        /// The dates that the caller gave.
        let dates: [SessionEntry.ID: Date]

        var turn = 0
        var usedTerminals: Set<TerminalId> = []

        init(entries: [SessionEntry], dates: [SessionEntry.ID: Date]) {
            var terminals: [TerminalId: AccumulatedTerminal] = [:]
            var named: Set<TerminalId> = []
            for entry in entries {
                switch entry.kind {
                case .terminal(let id, let terminal):
                    terminals[id] = terminal
                case .toolCall(let toolCall):
                    for case .terminal(let reference) in toolCall.content.resolved(onto: []) {
                        named.insert(reference.terminalId)
                    }
                default:
                    break
                }
            }
            self.terminals = terminals
            self.namedTerminals = named
            self.dates = dates
        }

        /// Makes the chunk of the next entry.
        ///
        /// - Parameters:
        ///   - entry: The entry.
        ///   - number: The number of its message.
        /// - Returns: The chunk, or `nil` when the entry makes none.
        mutating func chunk(of entry: SessionEntry, number: Int) -> SessionSearchChunk? {
            var kind: SessionSearchChunk.Kind
            var author: String?
            var title = ""
            let segments: [Segment]
            switch entry.kind {
            case .userMessage(let message):
                turn += 1
                kind = .user
                if let sender = SAH.SessionMessage.extract(from: message.meta.value)?.sender {
                    kind = .message
                    author = Self.author(of: sender, sessionId: nil)
                }
                segments = [Segment(id: entry.id, text: Self.text(of: message.content))]
            case .agentMessage(let message):
                kind = .agent
                segments = [Segment(id: entry.id, text: Self.text(of: message.content))]
            case .agentThought(let message):
                kind = .thought
                segments = [Segment(id: entry.id, text: Self.text(of: message.content))]
            case .sessionMessage(let message):
                let sent = message.recipientMessageId.value != nil && message.senderMessageId.value == nil
                if !sent {
                    turn += 1
                }
                kind = .message
                let sender = SAH.SessionMessage.extract(from: message.meta.value)?.sender
                author = sender.map { Self.author(of: $0, sessionId: message.senderSessionId.value) }
                    ?? message.senderSessionId.value?.rawValue
                segments = [Segment(id: entry.id, text: Self.text(of: message.content))]
            case .toolCall(let toolCall):
                kind = .tool
                title = Self.singleLine(toolCall.title.value ?? "")
                segments = toolSegments(entry.id, toolCall, title: title)
            case .terminal(let id, let terminal):
                guard !namedTerminals.contains(id) else {
                    return nil
                }
                kind = .tool
                segments = [Segment(id: entry.id, text: Self.text(of: terminal))]
            case .plan(let plan):
                guard case .items(let items) = plan.plan else {
                    return nil
                }
                kind = .plan
                let text = items.entries.map { Self.singleLine($0.content) }.joined(separator: "\n")
                segments = [Segment(id: entry.id, text: text)]
            case .compaction, .unknown:
                return nil
            }
            let (text, ranges) = Self.join(segments)
            guard !text.isEmpty else {
                return nil
            }
            return SessionSearchChunk(
                id: entry.id,
                number: number,
                turn: turn,
                kind: kind,
                author: author,
                date: dates[entry.id] ?? ranges.lazy.compactMap { [dates] in dates[$0.id] }.first,
                title: title,
                text: text,
                entries: ranges
            )
        }

        /// The text of one tool call: its title, its content in order, and
        /// the terminals that it names.
        private mutating func toolSegments(
            _ id: SessionEntry.ID,
            _ toolCall: ToolCallUpdate,
            title: String
        ) -> [Segment] {
            var segments: [Segment] = [Segment(id: id, text: title)]
            for item in toolCall.content.resolved(onto: []) {
                switch item {
                case .content(let content):
                    segments.append(Segment(id: id, text: Self.text(of: [content.content])))
                case .diff(let diff):
                    segments.append(Segment(id: id, text: Self.text(of: diff)))
                case .terminal(let reference):
                    guard let terminal = terminals[reference.terminalId],
                        usedTerminals.insert(reference.terminalId).inserted
                    else {
                        continue
                    }
                    segments.append(Segment(id: .terminal(reference.terminalId), text: Self.text(of: terminal)))
                case .unknown:
                    continue
                }
            }
            return segments
        }
    }
}

// MARK: - Text of the entries

extension SessionSearchChunker.Builder {
    /// The searchable text of a list of content blocks. Text blocks next to
    /// each other join with no separator, because chunks split a text at any
    /// position.
    fileprivate static func text(of content: [ContentBlock]) -> String {
        var parts: [String] = []
        var text = ""
        func flushText() {
            if !text.isEmpty {
                parts.append(text)
                text = ""
            }
        }
        for block in content {
            switch block {
            case .text(let textContent):
                text += textContent.text
            case .resourceLink(let link):
                flushText()
                parts.append([link.title ?? link.name, link.uri].joined(separator: " "))
            case .resource(let embedded):
                flushText()
                if case .object(let members) = embedded.resource, case .string(let resourceText)? = members["text"] {
                    parts.append(resourceText)
                }
            case .image, .audio, .unknown:
                flushText()
            }
        }
        flushText()
        return trimmed(parts.joined(separator: "\n"))
    }

    /// The text of a terminal: `$ <command>`, then the output.
    fileprivate static func text(of terminal: AccumulatedTerminal) -> String {
        var lines: [String] = []
        if let command = terminal.command.value {
            lines.append("$ " + command)
        }
        lines.append(String(decoding: terminal.output, as: UTF8.self))
        return trimmed(lines.joined(separator: "\n"))
    }

    /// The text of a diff: the patch text, or the changed paths when the
    /// diff has no patch.
    fileprivate static func text(of diff: Diff) -> String {
        if let patch = diff.patch {
            return trimmed(patch.text)
        }
        let paths = diff.changes.compactMap { change -> String? in
            switch change.operation {
            case .add(let path), .delete(let path), .modify(let path): path.path.rawValue
            case .move(let pair), .copy(let pair): pair.oldPath.rawValue + " " + pair.path.rawValue
            case .unknown: nil
            }
        }
        return paths.joined(separator: "\n")
    }

    /// The author of a message from another session.
    fileprivate static func author(of sender: SAH.SessionMessage.Sender, sessionId: SessionId?) -> String? {
        sender.title ?? (sender.sessionId ?? sessionId)?.rawValue
    }

    /// Changes the line ends of a text to spaces.
    fileprivate static func singleLine(_ text: String) -> String {
        trimmed(text.split(whereSeparator: \.isNewline).joined(separator: " "))
    }

    /// Removes the white space at the two ends of a text, and changes
    /// `\r\n` and `\r` to `\n`.
    fileprivate static func trimmed(_ text: String) -> String {
        text.replacing("\r\n", with: "\n").replacing("\r", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Join

extension SessionSearchChunker.Builder {
    /// The text between two segments.
    private static let separator = "\n"

    /// Joins the segments of a chunk, and gives the range of each entry.
    /// Empty segments are dropped. Two segments of the same entry next to
    /// each other make one range.
    fileprivate static func join(
        _ segments: [SessionSearchChunker.Segment]
    ) -> (text: String, ranges: [SessionSearchChunk.EntryRange]) {
        var text = ""
        var length = 0
        var ranges: [SessionSearchChunk.EntryRange] = []
        for segment in segments where !segment.text.isEmpty {
            if !text.isEmpty {
                text += separator
                length += separator.count
            }
            let start = length
            text += segment.text
            length += segment.text.count
            if let last = ranges.last, last.id == segment.id {
                ranges[ranges.count - 1].range = last.range.lowerBound..<length
            } else {
                ranges.append(SessionSearchChunk.EntryRange(id: segment.id, range: start..<length))
            }
        }
        return (text, ranges)
    }
}

extension PatchField {
    /// The value, or `nil` when the field is omitted or cleared.
    fileprivate var value: Wrapped? {
        if case .value(let wrapped) = self {
            return wrapped
        }
        return nil
    }
}
