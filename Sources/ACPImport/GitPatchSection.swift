import Foundation
import FoundationModelsACP

/// One file of a `DiffPatchFormat.gitPatch` text, and the `DiffChange` of
/// that file. Each reader that gives a diff writes it with this type, so
/// every diff of an import has one form.
///
/// The section follows the contract of `DiffPatchFormat.gitPatch`:
///
/// - A `diff --git <old> <new>` line. An added or a deleted file names its
///   one path twice, as Git does.
/// - A move has a `rename from <old>` and a `rename to <new>` line.
/// - A `--- <old>` and a `+++ <new>` line. `/dev/null` names the missing
///   side of an added or a deleted file. The section writes no mode line
///   (`new file mode`, `deleted file mode`), because a reader knows no mode.
/// - The hunk lines, as the reader gives them.
///
/// Each path is absolute and has no `a/` or `b/` prefix. A path with a
/// `"`, a `\`, a control character or a byte that is not ASCII is quoted
/// as Git quotes it, and a `---` or `+++` path with a space ends with a
/// tab, as Git writes it. The paths are the paths of ``change``.
struct GitPatchSection {
    /// What the patch does to the file, with its absolute paths.
    enum Operation {
        /// A file was added at the path.
        case add(String)
        /// The file at the path was deleted.
        case delete(String)
        /// The file at the path was changed in place.
        case modify(String)
        /// The file was moved from the first path to the second path.
        case move(from: String, to: String)
    }

    /// What the patch does to the file.
    var operation: Operation

    /// The hunk lines: the `@@` headers and the lines that start with a
    /// space, a `-` or a `+`.
    var hunkLines: [String] = []

    /// The name of the missing side of an added or a deleted file.
    static let missingFile = "/dev/null"

    /// The bytes that Git writes with a letter in a quoted path.
    static let letterEscapes: [UInt8: String] = [
        0x07: "\\a", 0x08: "\\b", 0x09: "\\t", 0x0A: "\\n", 0x0B: "\\v", 0x0C: "\\f", 0x0D: "\\r",
        UInt8(ascii: "\""): "\\\"", UInt8(ascii: "\\"): "\\\\",
    ]

    /// The first byte that Git writes as it is in a path: the space.
    static let firstPlainByte = UInt8(ascii: " ")

    /// The first byte that Git writes with an octal escape after the
    /// plain bytes: the delete character. Each byte from it on (each byte
    /// that is not ASCII too) is escaped.
    static let firstHighByte: UInt8 = 0x7F

    /// The diff of some sections: their changes, and their patch text.
    ///
    /// - Parameter sections: The sections, one for each file.
    /// - Returns: The diff content of a tool call.
    static func diff(of sections: [GitPatchSection]) -> ToolCallContent {
        let text = sections.flatMap(\.lines).joined(separator: "\n") + "\n"
        return .diff(Diff(changes: sections.map(\.change), patch: DiffPatch(format: .gitPatch, text: text)))
    }

    /// The path before the change, or `nil` for an added file, and the path
    /// after the change, or `nil` for a deleted file.
    var sides: (old: String?, new: String?) {
        switch operation {
        case .add(let path): (nil, path)
        case .delete(let path): (path, nil)
        case .modify(let path): (path, path)
        case .move(let from, let to): (from, to)
        }
    }

    /// The change of the file, with the paths of the patch.
    var change: DiffChange {
        switch operation {
        case .add(let path): DiffChange(operation: .add(DiffPathChange(path: AbsolutePath(rawValue: path))))
        case .delete(let path): DiffChange(operation: .delete(DiffPathChange(path: AbsolutePath(rawValue: path))))
        case .modify(let path): DiffChange(operation: .modify(DiffPathChange(path: AbsolutePath(rawValue: path))))
        case .move(let from, let to):
            DiffChange(operation: .move(DiffPathPairChange(oldPath: AbsolutePath(rawValue: from), path: AbsolutePath(rawValue: to))))
        }
    }

    /// The lines of the section, with no line break.
    var lines: [String] {
        let (old, new) = sides
        let headerOld = Self.quoted(old ?? new ?? Self.missingFile)
        let headerNew = Self.quoted(new ?? old ?? Self.missingFile)
        let renameLines: [String] =
            if case .move(let from, let to) = operation {
                ["rename from \(Self.quoted(from))", "rename to \(Self.quoted(to))"]
            } else {
                []
            }
        return ["diff --git \(headerOld) \(headerNew)"] + renameLines
            + ["--- " + Self.fileLabel(old), "+++ " + Self.fileLabel(new)] + hunkLines
    }

    /// The name of one side in a `---` or `+++` line: `/dev/null` for a
    /// missing side, else the quoted path, with a tab after it when the
    /// path has a space.
    static func fileLabel(_ path: String?) -> String {
        guard let path else { return missingFile }
        return quoted(path) + (path.contains(" ") ? "\t" : "")
    }

    /// A path as Git writes it in a patch: as it is, or in quotes with C
    /// escapes when it has a byte that Git escapes.
    static func quoted(_ path: String) -> String {
        let bytes = Array(path.utf8)
        guard bytes.contains(where: isEscaped) else { return path }
        return "\"" + bytes.map(escape).joined() + "\""
    }

    /// `true` when Git escapes the byte in a path.
    static func isEscaped(_ byte: UInt8) -> Bool {
        byte < firstPlainByte || byte >= firstHighByte || letterEscapes[byte] != nil
    }

    /// A byte of a quoted path as Git writes it.
    static func escape(_ byte: UInt8) -> String {
        if let letter = letterEscapes[byte] { return letter }
        guard isEscaped(byte) else { return String(UnicodeScalar(byte)) }
        return String(format: "\\%03o", byte)
    }
}
