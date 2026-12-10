@testable import ACPImport
import Foundation
import FoundationModelsACP
import Testing

/// The patch of a diff and the paths that its lines name.
enum GitPatchProbe {
    /// The prefixes of the lines of a git patch that name one path.
    static let pathPrefixes = ["--- ", "+++ ", "rename from ", "rename to "]

    /// The diff of a tool call content, or a recorded issue when it is not one.
    static func diff(_ content: ToolCallContent?, sourceLocation: SourceLocation = #_sourceLocation) throws -> Diff {
        let content = try #require(content, sourceLocation: sourceLocation)
        guard case .diff(let diff) = content else {
            Issue.record("not a diff: \(content)", sourceLocation: sourceLocation)
            throw ProbeError.notADiff
        }
        return diff
    }

    /// The paths that the `---`, `+++`, `rename from` and `rename to` lines
    /// name, with no `/dev/null` and with no tab that ends a name.
    static func patchPaths(_ text: String) -> Set<String> {
        let paths = text.split(separator: "\n").compactMap { line -> String? in
            guard let prefix = pathPrefixes.first(where: { line.hasPrefix($0) }) else { return nil }
            return String(line.dropFirst(prefix.count)).trimmingCharacters(in: CharacterSet(charactersIn: "\t"))
        }
        return Set(paths).subtracting(["/dev/null"])
    }

    /// The paths of the changes of a diff.
    static func changePaths(_ diff: Diff) -> Set<String> {
        Set(diff.changes.flatMap { change -> [String] in
            switch change.operation {
            case .add(let one), .delete(let one), .modify(let one): [one.path.rawValue]
            case .move(let pair), .copy(let pair): [pair.oldPath.rawValue, pair.path.rawValue]
            case .unknown: []
            }
        })
    }

    enum ProbeError: Error {
        case notADiff
    }
}

/// `CodexSessionReader.patchDiff(_:cwd:)`: an `apply_patch` text as a git
/// patch.
@Suite struct CodexPatchDiffTests {
    static let cwd = "/work/cli"

    static func diff(_ body: String) throws -> Diff {
        try GitPatchProbe.diff(CodexSessionReader.patchDiff("*** Begin Patch\n" + body + "*** End Patch\n", cwd: cwd))
    }

    @Test func theFormatIsGitPatch() throws {
        #expect(try Self.diff("*** Add File: README.md\n+# CLI\n").patch?.format == .gitPatch)
    }

    @Test func anAddedFileHasAHunkOfItsLines() throws {
        let diff = try Self.diff("*** Add File: README.md\n+# CLI\n+\n+Run it.\n")
        #expect(diff.patch?.text == """
            diff --git /work/cli/README.md /work/cli/README.md
            --- /dev/null
            +++ /work/cli/README.md
            @@ -0,0 +1,3 @@
            +# CLI
            +
            +Run it.

            """)
    }

    @Test func anEmptyAddedFileHasTheHeadersOnly() throws {
        let diff = try Self.diff("*** Add File: empty.txt\n")
        #expect(diff.patch?.text == "diff --git /work/cli/empty.txt /work/cli/empty.txt\n--- /dev/null\n+++ /work/cli/empty.txt\n")
    }

    @Test func aDeletedFileHasTheHeadersOnly() throws {
        let diff = try Self.diff("*** Delete File: old.txt\n")
        #expect(diff.patch?.text == "diff --git /work/cli/old.txt /work/cli/old.txt\n--- /work/cli/old.txt\n+++ /dev/null\n")
    }

    @Test func anUpdatedFileKeepsItsHunksAsGiven() throws {
        let diff = try Self.diff("*** Update File: src/main.rs\n@@ fn main() {\n-    hi();\n+    hello();\n }\n@@\n-// old\n+// new\n")
        #expect(diff.patch?.text == """
            diff --git /work/cli/src/main.rs /work/cli/src/main.rs
            --- /work/cli/src/main.rs
            +++ /work/cli/src/main.rs
            @@ fn main() {
            -    hi();
            +    hello();
             }
            @@
            -// old
            +// new

            """)
    }

    @Test func aFirstChunkWithNoHeaderGetsABareHeader() throws {
        let diff = try Self.diff("*** Update File: a.txt\n-one\n+two\n")
        #expect(diff.patch?.text == "diff --git /work/cli/a.txt /work/cli/a.txt\n--- /work/cli/a.txt\n+++ /work/cli/a.txt\n@@\n-one\n+two\n")
    }

    @Test func aBlankLineOfAnUpdateIsAnEmptyContextLine() throws {
        let diff = try Self.diff("*** Update File: a.txt\n@@\n a\n\n-b\n+c\n")
        #expect(diff.patch?.text == "diff --git /work/cli/a.txt /work/cli/a.txt\n--- /work/cli/a.txt\n+++ /work/cli/a.txt\n@@\n a\n \n-b\n+c\n")
    }

    @Test func theEndOfFileMarkerIsDropped() throws {
        let diff = try Self.diff("*** Update File: a.txt\n@@\n last\n-end\n+END\n*** End of File\n")
        #expect(diff.patch?.text == "diff --git /work/cli/a.txt /work/cli/a.txt\n--- /work/cli/a.txt\n+++ /work/cli/a.txt\n@@\n last\n-end\n+END\n")
    }

    @Test func aMovedFileIsARename() throws {
        let diff = try Self.diff("*** Update File: a.txt\n*** Move to: b/c.txt\n@@\n-one\n+two\n")
        #expect(diff.patch?.text == """
            diff --git /work/cli/a.txt /work/cli/b/c.txt
            rename from /work/cli/a.txt
            rename to /work/cli/b/c.txt
            --- /work/cli/a.txt
            +++ /work/cli/b/c.txt
            @@
            -one
            +two

            """)
    }

    @Test func aMovedFileIsAMoveChange() throws {
        let diff = try Self.diff("*** Update File: a.txt\n*** Move to: /elsewhere/c.txt\n@@\n-one\n+two\n")
        let move = DiffPathPairChange(oldPath: AbsolutePath(rawValue: "/work/cli/a.txt"), path: AbsolutePath(rawValue: "/elsewhere/c.txt"))
        #expect(diff.changes == [DiffChange(operation: .move(move))])
    }

    static let severalFiles = "*** Add File: new.txt\n+fresh\n*** Delete File: gone.txt\n*** Update File: kept.txt\n@@ head\n-x\n+y\n*** Update File: from.txt\n*** Move to: to.txt\n@@\n-p\n+q\n"

    @Test func severalFilesAreSeveralSections() throws {
        let diff = try Self.diff(Self.severalFiles)
        #expect(diff.patch?.text == """
            diff --git /work/cli/new.txt /work/cli/new.txt
            --- /dev/null
            +++ /work/cli/new.txt
            @@ -0,0 +1,1 @@
            +fresh
            diff --git /work/cli/gone.txt /work/cli/gone.txt
            --- /work/cli/gone.txt
            +++ /dev/null
            diff --git /work/cli/kept.txt /work/cli/kept.txt
            --- /work/cli/kept.txt
            +++ /work/cli/kept.txt
            @@ head
            -x
            +y
            diff --git /work/cli/from.txt /work/cli/to.txt
            rename from /work/cli/from.txt
            rename to /work/cli/to.txt
            --- /work/cli/from.txt
            +++ /work/cli/to.txt
            @@
            -p
            +q

            """)
    }

    @Test func eachPathOfThePatchIsAPathOfTheChanges() throws {
        let diff = try Self.diff(Self.severalFiles)
        #expect(GitPatchProbe.patchPaths(try #require(diff.patch).text) == GitPatchProbe.changePaths(diff))
    }

    @Test func aPathWithAQuoteOrANonASCIICharacterIsQuotedAsGitQuotesIt() throws {
        let diff = try Self.diff("*** Delete File: caf\u{E9} \"x\".txt\n")
        #expect(diff.patch?.text == """
            diff --git "/work/cli/caf\\303\\251 \\"x\\".txt" "/work/cli/caf\\303\\251 \\"x\\".txt"
            --- "/work/cli/caf\\303\\251 \\"x\\".txt"\t
            +++ /dev/null

            """)
    }

    @Test func aPathWithASpaceEndsWithATabInTheFileLines() throws {
        let diff = try Self.diff("*** Delete File: my notes.txt\n")
        #expect(diff.patch?.text == "diff --git /work/cli/my notes.txt /work/cli/my notes.txt\n--- /work/cli/my notes.txt\t\n+++ /dev/null\n")
    }

    @Test func aPatchWithNoEnvelopeIsAnError() {
        #expect(throws: CodexPatch.ReadError.noEnvelope) {
            try CodexSessionReader.patchDiff("*** Begin Patch\n*** Add File: a.txt\n+one\n", cwd: Self.cwd)
        }
    }

    @Test func aLineThatIsNotAPatchLineIsAnError() {
        #expect(throws: CodexPatch.ReadError.unexpectedLine("no plus")) {
            try CodexSessionReader.patchDiff("*** Begin Patch\n*** Add File: a.txt\nno plus\n*** End Patch\n", cwd: Self.cwd)
        }
    }

    @Test func aRelativePathWithNoWorkingDirectoryIsAnError() {
        #expect(throws: CodexPatch.ReadError.relativePath("a.txt")) {
            try CodexSessionReader.patchDiff("*** Begin Patch\n*** Add File: a.txt\n+one\n*** End Patch\n", cwd: nil)
        }
    }

    @Test func aPatchWithNoFileIsAnError() {
        #expect(throws: CodexPatch.ReadError.noFile) {
            try CodexSessionReader.patchDiff("*** Begin Patch\n*** End Patch\n", cwd: Self.cwd)
        }
    }
}

/// An `apply_patch` call of a Codex session whose text is not a Codex
/// patch: the tool call keeps the text, and the reader records it.
@Suite struct CodexUnreadablePatchTests {
    /// The content of the one tool call of a session with one
    /// `apply_patch` call, and the skipped kinds of the read.
    static func read(_ patch: String, cwd: String?) throws -> (content: [ToolCallContent], skippedKinds: [String: Int]) {
        var metaPayload: [String: Any] = ["id": "s"]
        metaPayload["cwd"] = cwd
        let meta: [String: Any] = ["timestamp": "2026-11-02T09:00:00Z", "type": "session_meta", "payload": metaPayload]
        let call: [String: Any] = [
            "timestamp": "2026-11-02T09:00:01Z", "type": "response_item",
            "payload": ["type": "custom_tool_call", "name": "apply_patch", "input": patch, "call_id": "call_patch"],
        ]
        let lines = try [meta, call].map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }
        let session = try CodexSessionReader().readWhole(Data(lines.joined(separator: "\n").utf8))
        let toolCall = try #require(session.updates.compactMap { update -> ToolCallUpdate? in
            if case .toolCallUpdate(let call) = update { call } else { nil }
        }.first)
        let content: [ToolCallContent]? = if case .value(let value) = toolCall.content { value } else { nil }
        return (try #require(content), session.skippedKinds)
    }

    static func text(_ patch: String) -> [ToolCallContent] {
        [.content(Content(content: .text(TextContent(text: patch))))]
    }

    static let noEnvelope = "*** Add File: a.txt\n+one\n"
    static let unexpectedLine = "*** Begin Patch\n*** Add File: a.txt\nno plus\n*** End Patch\n"
    static let relativePath = "*** Begin Patch\n*** Add File: a.txt\n+one\n*** End Patch\n"

    @Test func aPatchWithNoEnvelopeKeepsItsText() throws {
        #expect(try Self.read(Self.noEnvelope, cwd: "/w").content == Self.text(Self.noEnvelope))
    }

    @Test func aPatchWithNoEnvelopeIsRecorded() throws {
        #expect(try Self.read(Self.noEnvelope, cwd: "/w").skippedKinds == ["apply_patch:no-envelope": 1])
    }

    @Test func aPatchWithAnUnexpectedLineKeepsItsText() throws {
        #expect(try Self.read(Self.unexpectedLine, cwd: "/w").content == Self.text(Self.unexpectedLine))
    }

    @Test func aPatchWithAnUnexpectedLineIsRecorded() throws {
        #expect(try Self.read(Self.unexpectedLine, cwd: "/w").skippedKinds == ["apply_patch:unexpected-line": 1])
    }

    @Test func aPatchWithARelativePathAndNoWorkingDirectoryKeepsItsText() throws {
        #expect(try Self.read(Self.relativePath, cwd: nil).content == Self.text(Self.relativePath))
    }

    @Test func aPatchWithARelativePathAndNoWorkingDirectoryIsRecorded() throws {
        #expect(try Self.read(Self.relativePath, cwd: nil).skippedKinds == ["apply_patch:relative-path": 1])
    }
}

/// `ImportSupport.diff(path:edits:)`: the diff of an `Edit` or a
/// `MultiEdit` of Claude Code.
@Suite struct ClaudeCodeEditDiffTests {
    @Test func anEditIsAGitPatchSectionWithNoPrefix() throws {
        let diff = try GitPatchProbe.diff(ImportSupport.diff(path: "/work/app/a.swift", edits: [(old: "x", new: "y")]))
        #expect(diff.patch?.text == "diff --git /work/app/a.swift /work/app/a.swift\n--- /work/app/a.swift\n+++ /work/app/a.swift\n@@\n-x\n+y\n")
    }
}

/// The paths of the git patches of the two readers.
@Suite struct GitPatchPathRuleTests {
    @Test(arguments: ImportReaderRuleTests.Format.allCases)
    func eachPathOfAPatchIsAPathOfItsChanges(_ format: ImportReaderRuleTests.Format) throws {
        let updates = try format.read(ImportFixtures.data(format.rawValue)).updates
        let diffs = updates.flatMap { update -> [Diff] in
            guard case .toolCallUpdate(let call) = update, case .value(let content) = call.content else { return [] }
            return content.compactMap { if case .diff(let diff) = $0 { diff } else { nil } }
        }
        #expect(!diffs.isEmpty)
        for diff in diffs {
            #expect(GitPatchProbe.patchPaths(try #require(diff.patch).text) == GitPatchProbe.changePaths(diff))
        }
    }
}
