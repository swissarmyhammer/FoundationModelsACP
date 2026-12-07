import Foundation

/// One agent-owned terminal's accumulated state, folded from `terminal_update`
/// and `terminal_output_chunk` notifications.
///
/// `output` is tracked separately from the other fields: `terminal_update`'s
/// own `output` field carries a `TerminalOutput` snapshot that *replaces* the
/// accumulated bytes outright (an authoritative resync), while
/// `terminal_output_chunk` appends to them — two different operations on the
/// same buffer, not a patch-semantics field to fold like the rest.
public struct AccumulatedTerminal: Hashable, Sendable {
    /// The command being run.
    public var command: PatchField<String> = .unchanged

    /// The absolute working directory of the command.
    public var cwd: PatchField<AbsolutePath> = .unchanged

    /// Exit information. A concrete value marks the terminal as exited.
    public var exitStatus: PatchField<TerminalExitStatus> = .unchanged

    /// The size in character cells that the command runs with. An update
    /// without a size leaves it as it is.
    public var size: TerminalSize?

    /// The client-initiated controls that the terminal supports, such as
    /// cancellation. Omitted leaves them, `null` clears them, and an object
    /// replaces them.
    public var capabilities: PatchField<TerminalCapabilities> = .unchanged

    /// The `_meta` extension field.
    public var meta: PatchField<JSONValue> = .unchanged

    /// The terminal's accumulated output bytes, decoded from base64 as they
    /// arrive. They are in a file when the host of the engine gives one.
    public internal(set) var output: TerminalOutputBytes

    /// Tells that output bytes are lost because a write failed, for example
    /// on a full disk. It is `nil` when no write failed.
    ///
    /// When it is not `nil`, ``output`` is not complete. A later snapshot
    /// that is written, or a cleared output, sets it to `nil`. A replay gives
    /// it as a line of text after the output.
    public internal(set) var outputFailure: TerminalOutputFailure?

    /// The number of output updates (chunks and snapshots) since the last
    /// good snapshot whose data was not valid base64. Their bytes are not in
    /// ``output``.
    ///
    /// When the number is not 0, ``output`` is not complete. A snapshot that
    /// decodes, or a cleared output, sets it to 0, because the output is then
    /// what the agent says. The wire has no field for this number, so
    /// ``SessionMergeEngine/transcriptUpdates`` does not give it to another
    /// engine.
    public internal(set) var undecodableOutputCount = 0

    /// Creates a terminal with every field unknown — the state a
    /// never-before-seen `terminalId` starts in.
    public init() {
        self.init(makeOutputFile: nil)
    }

    /// Creates a terminal with every field unknown.
    ///
    /// - Parameter makeOutputFile: Makes a new empty file for the output, or
    ///   `nil` to keep the output in memory.
    internal init(makeOutputFile: (@Sendable () throws -> URL)?) {
        output = TerminalOutputBytes(makeFile: makeOutputFile)
    }
}

/// Output bytes of a terminal that are lost because a write failed.
public struct TerminalOutputFailure: Hashable, Sendable {
    /// The number of bytes that are lost.
    public let lostByteCount: Int

    /// The reason of the last failed write, for a person. It has no path.
    public let reason: String

    /// Makes a failure.
    ///
    /// - Parameters:
    ///   - lostByteCount: The number of bytes that are lost.
    ///   - reason: The reason of the last failed write.
    public init(lostByteCount: Int, reason: String) {
        self.lostByteCount = lostByteCount
        self.reason = reason
    }
}

extension AccumulatedTerminal {
    /// Folds a `terminal_update` onto this terminal.
    ///
    /// Each patch-semantics field folds with `PatchField.folded(onto:)`. A
    /// concrete `output` snapshot replaces the output bytes, because the
    /// wire states that a `TerminalOutput` is "an authoritative replacement
    /// snapshot", not a patch.
    ///
    /// - Parameter update: The received terminal update.
    internal mutating func apply(_ update: TerminalUpdate) {
        command = update.command.folded(onto: command)
        cwd = update.cwd.folded(onto: cwd)
        exitStatus = update.exitStatus.folded(onto: exitStatus)
        size = update.size ?? size
        capabilities = update.capabilities.folded(onto: capabilities)
        meta = update.meta.foldedAsMeta(onto: meta)
        switch update.output {
        case .unchanged:
            break
        case .cleared:
            output.removeAll()
            markOutputComplete()
        case .value(let snapshot):
            // A snapshot that does not decode as base64 does not replace
            // good bytes with bad ones. The count tells the client that the
            // output is not complete.
            guard let bytes = Data(base64Encoded: snapshot.data) else {
                undecodableOutputCount += 1
                return
            }
            if write(bytes, { try $0.replace(with: bytes) }) {
                markOutputComplete()
            }
        }
    }

    /// Appends the decoded bytes of one output chunk. A chunk that does not
    /// decode as base64 puts no bytes into the output, and adds 1 to
    /// ``undecodableOutputCount``.
    ///
    /// - Parameter base64: The base64 text of the chunk.
    internal mutating func appendOutput(base64: String) {
        guard let bytes = Data(base64Encoded: base64) else {
            undecodableOutputCount += 1
            return
        }
        write(bytes) { try $0.append(bytes) }
    }

    /// Changes the output, and records a failure in ``outputFailure``.
    ///
    /// - Parameters:
    ///   - bytes: The bytes to write.
    ///   - change: Writes them.
    /// - Returns: `true` when the write did not fail.
    @discardableResult
    private mutating func write(_ bytes: Data, _ change: (inout TerminalOutputBytes) throws -> Void) -> Bool {
        do {
            try change(&output)
            return true
        } catch {
            outputFailure = TerminalOutputFailure(
                lostByteCount: (outputFailure?.lostByteCount ?? 0) + bytes.count,
                reason: Self.reason(of: error)
            )
            return false
        }
    }

    private mutating func markOutputComplete() {
        undecodableOutputCount = 0
        outputFailure = nil
    }
}

// MARK: - Reading and replaying the output

extension AccumulatedTerminal {
    /// All of the output as text, for a reader that needs all of it.
    ///
    /// Bytes that are not valid UTF-8 become U+FFFD. When bytes are lost
    /// (``outputFailure``), or when the output cannot be read, for example
    /// because its file is missing, a line in brackets tells it.
    public var outputText: String {
        String(decoding: outputPieces.reduce(into: Data()) { $0.append($1) }, as: UTF8.self)
    }

    /// The updates that give this terminal state to a terminal, in order. They
    /// also replace an output that the terminal has already.
    ///
    /// 1. One `terminal_update` with the fields. Its output snapshot is the
    ///    first chunk that arrived.
    /// 2. One `terminal_output_chunk` for each later chunk, as it arrived.
    /// 3. One `terminal_update` with only the exit status, so that no output
    ///    comes after the exit.
    ///
    /// An output of at most one chunk gives only the first update, and that
    /// update then has the exit status.
    ///
    /// - Parameters:
    ///   - terminalId: The identifier of the terminal.
    ///   - pieces: The output: ``outputPieces`` or ``readOutputPieces()``.
    /// - Returns: The updates.
    internal func replayUpdates(terminalId: TerminalId, pieces: [Data]) -> [SessionUpdate] {
        let chunks = pieces.dropFirst().map { piece in
            SessionUpdate.terminalOutputChunk(TerminalOutputChunk(data: piece.base64EncodedString(), terminalId: terminalId))
        }
        let first = TerminalUpdate(
            terminalId: terminalId,
            capabilities: capabilities,
            command: command,
            cwd: cwd,
            exitStatus: chunks.isEmpty ? exitStatus : .unchanged,
            output: pieces.first.map { .value(TerminalOutput(data: $0.base64EncodedString())) } ?? .unchanged,
            size: size,
            meta: meta
        )
        let exit = chunks.isEmpty || exitStatus == .unchanged
            ? [] : [SessionUpdate.terminalUpdate(TerminalUpdate(terminalId: terminalId, exitStatus: exitStatus))]
        return [.terminalUpdate(first)] + chunks + exit
    }

    /// The chunks of the output, and the line that tells about lost bytes.
    /// When the output cannot be read, it is one line that tells so.
    internal var outputPieces: [Data] {
        do {
            return try readOutputPieces()
        } catch {
            return [Data("[The output of this terminal is not available: \(Self.reason(of: error)).]\n".utf8)]
        }
    }

    /// The chunks of the output, and the line that tells about lost bytes.
    ///
    /// - Throws: `POSIXError` when the output cannot be read.
    internal func readOutputPieces() throws -> [Data] {
        let chunks = try output.chunkRanges.map { try output.data(in: $0) }
        guard let outputFailure else {
            return chunks
        }
        let line = "[The output of this terminal is not complete: "
            + "\(outputFailure.lostByteCount) bytes are lost: \(outputFailure.reason).]\n"
        return chunks + [Data(((output.isEmpty ? "" : "\n") + line).utf8)]
    }

    /// The reason of an error, for a person. It has no path, because a
    /// replay sends it to another machine.
    private static func reason(of error: any Error) -> String {
        switch error {
        case let error as POSIXError where error.code == .ENOENT: "the output file is missing"
        case let error as POSIXError: String(cString: strerror(error.code.rawValue))
        default: "the output file cannot be made"
        }
    }
}
