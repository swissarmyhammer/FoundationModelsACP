import Foundation
import Testing

@testable import FoundationModelsACP

/// The output of a terminal in a file that the host gives.
@Suite final class TerminalOutputFileTests {
    private static let terminalId = TerminalId(rawValue: "term-1")

    /// The folder of the host. Each test has its own.
    private let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "acp-terminal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Makes an engine that keeps the output in files of ``folder``.
    private func fileEngine(_ updates: [SessionUpdate] = []) -> SessionMergeEngine {
        SessionMergeEngine(replaying: updates) { [folder] _ in
            let url = folder.appending(path: UUID().uuidString)
            try Data().write(to: url, options: .withoutOverwriting)
            return url
        }
    }

    private func files() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    }

    private static func chunk(_ text: String) -> SessionUpdate {
        .terminalOutputChunk(TerminalOutputChunk(data: Data(text.utf8).base64EncodedString(), terminalId: terminalId))
    }

    private static func update(
        command: PatchField<String> = .unchanged,
        exitStatus: PatchField<TerminalExitStatus> = .unchanged,
        output: String? = nil
    ) -> SessionUpdate {
        .terminalUpdate(
            TerminalUpdate(
                terminalId: terminalId,
                command: command,
                exitStatus: exitStatus,
                output: output.map { .value(TerminalOutput(data: Data($0.utf8).base64EncodedString())) } ?? .unchanged
            )
        )
    }

    private static func terminal(in engine: SessionMergeEngine) throws -> AccumulatedTerminal {
        try #require(engine.entry(withID: .terminal(terminalId))?.kind.terminal)
    }

    private static func text(in engine: SessionMergeEngine) throws -> String {
        String(decoding: try terminal(in: engine).output.data(), as: UTF8.self)
    }

    // MARK: - The file

    @Test func theChunksGoToOneFileAndARangeReadsBack() throws {
        let engine = fileEngine([Self.chunk("one "), Self.chunk(""), Self.chunk("two")])
        let output = try Self.terminal(in: engine).output
        #expect(try files().count == 1)
        #expect(try Data(contentsOf: #require(output.fileURL)) == Data("one two".utf8))
        #expect(try output.data(in: 2..<5) == Data("e t".utf8))
        #expect(output.chunkRanges == [0..<4, 4..<7])
    }

    @Test func aTerminalWithNoOutputHasNoFile() throws {
        let engine = fileEngine([Self.update(command: .value("ls"))])
        #expect(try Self.terminal(in: engine).output.fileURL == nil)
        #expect(try files().isEmpty)
    }

    @Test(arguments: [true, false])
    func aCopyAndItsSourceKeepSeparateOutput(inFiles: Bool) throws {
        var source = inFiles ? fileEngine([Self.chunk("a")]) : SessionMergeEngine(replaying: [Self.chunk("a")])
        var copy = source
        let old = source
        source.apply(Self.chunk("source"))
        copy.apply(Self.chunk("copy"))
        source.apply(Self.chunk("!"))
        #expect(try Self.text(in: source) == "asource!")
        #expect(try Self.text(in: copy) == "acopy")
        #expect(try Self.text(in: old) == "a")
        #expect(try files().count == (inFiles ? 2 : 0))
    }

    @Test func aSnapshotAClearAndAResetRemoveTheOldFile() throws {
        var engine = fileEngine([Self.chunk("old")])
        engine.apply(Self.update(output: "new"))
        #expect(try Self.text(in: engine) == "new")
        #expect(try files().count == 1)
        engine.apply(.terminalUpdate(TerminalUpdate(terminalId: Self.terminalId, output: .cleared)))
        #expect(try Self.terminal(in: engine).output.isEmpty)
        #expect(try files().isEmpty)
        engine.reset()
        engine.apply(Self.chunk("again"))
        #expect(try files().count == 1)
    }

    @Test func theFileIsGoneAfterTheLastReference() throws {
        var engine: SessionMergeEngine? = fileEngine([Self.chunk("a")])
        var entry = engine?.entries.first
        engine = nil
        #expect(entry != nil)
        #expect(try files().count == 1)
        entry = nil
        #expect(try files().isEmpty)
    }

    @Test func anEngineWithFilesIsEqualToAnEngineInMemory() {
        let files = fileEngine([Self.chunk("a"), Self.chunk("b")])
        let memory = SessionMergeEngine(replaying: [Self.chunk("ab")])
        #expect(files == memory)
        #expect(files.hashValue == memory.hashValue)
        #expect(files != SessionMergeEngine(replaying: [Self.chunk("ax")]))
    }

    // MARK: - The replay

    @Test func aReplayGivesTheChunksThatArrivedAndThenTheExit() throws {
        let exit = PatchField.value(TerminalExitStatus(exitCode: 0))
        let engine = fileEngine([
            Self.chunk("one"), Self.update(command: .value("ls"), exitStatus: exit), Self.chunk("two"), Self.chunk("three"),
        ])
        let replay = engine.transcriptUpdates
        #expect(replay == [
            Self.update(command: .value("ls"), output: "one"), Self.chunk("two"), Self.chunk("three"),
            Self.update(exitStatus: exit),
        ])
        #expect(try engine.storableTranscriptUpdates() == replay)
        #expect(SessionMergeEngine(replaying: replay) == engine)
        // A second replay of the same terminal does not add the output again.
        #expect(SessionMergeEngine(replaying: replay + replay) == engine)
    }

    @Test func anOutputOfOneChunkGivesOneUpdate() {
        let exit = PatchField.value(TerminalExitStatus(exitCode: 1))
        let engine = fileEngine([Self.chunk("one"), Self.update(exitStatus: exit)])
        #expect(engine.transcriptUpdates == [Self.update(exitStatus: exit, output: "one")])
    }

    // MARK: - Failures

    @Test func aFileThatCannotBeMadeIsVisible() throws {
        let engine = SessionMergeEngine(replaying: [Self.chunk("lost"), Self.chunk("!")]) { _ in throw POSIXError(.ENOSPC) }
        let terminal = try Self.terminal(in: engine)
        #expect(terminal.output.isEmpty)
        #expect(terminal.outputFailure == TerminalOutputFailure(lostByteCount: 5, reason: "No space left on device"))
        #expect(terminal.outputText == "[The output of this terminal is not complete: 5 bytes are lost: No space left on device.]\n")
    }

    @Test func aFailedWriteKeepsTheEarlierOutputAndAGoodSnapshotEndsTheFailure() throws {
        var engine = fileEngine([Self.chunk("kept")])
        let url = try #require(try Self.terminal(in: engine).output.fileURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: url.path)
        engine.apply(Self.chunk("lost"))
        let terminal = try Self.terminal(in: engine)
        #expect(terminal.outputFailure?.lostByteCount == 4)
        #expect(try Self.text(in: engine) == "kept")
        #expect(terminal.outputText.hasPrefix("kept\n[The output of this terminal is not complete: 4 bytes"))
        engine.apply(Self.update(output: "all"))
        #expect(try Self.terminal(in: engine).outputFailure == nil)
        #expect(try Self.text(in: engine) == "all")
    }

    @Test func aMissingFileIsToldAndNotSilent() throws {
        let engine = fileEngine([Self.chunk("one"), Self.chunk("two")])
        let terminal = try Self.terminal(in: engine)
        try FileManager.default.removeItem(at: folder)
        let line = "[The output of this terminal is not available: the output file is missing.]\n"
        let error = #expect(throws: POSIXError.self) { try terminal.output.data() }
        #expect(error?.code == .ENOENT)
        #expect(terminal.outputText == line)
        #expect(engine.transcriptUpdates == [Self.update(output: line)])
        #expect(throws: POSIXError.self) { try engine.storableTranscriptUpdates() }
        #expect(SessionSearchChunker.chunks(of: engine.entries).first?.text == line.trimmingCharacters(in: .newlines))
    }
}
