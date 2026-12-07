import Foundation
import Synchronization

/// The output bytes of one terminal, with the limits of the chunks that
/// arrived.
///
/// The bytes are in a file when the host gives the files
/// (``SessionMergeEngine/init(terminalOutputFile:)``), and in memory when it
/// does not. In the two cases this is a value type: a copy never changes when
/// another copy gets more bytes. The copies share one append-only file. Only
/// the copy that holds all bytes of the file appends to it, and an older copy
/// makes a new file first. The last copy that uses a file deletes it.
///
/// The type keeps no file open, because a session can have more terminals
/// than a process can have open files. Thus a read can fail: the file can be
/// missing when its folder is removed too early. Each read tells this with an
/// error.
///
/// Two values are equal when their bytes are equal. The limits of the chunks
/// and the place of the bytes have no effect.
public struct TerminalOutputBytes: Sendable {
    /// Makes a new empty file for the bytes, or `nil` to keep them in memory.
    private let makeFile: (@Sendable () throws -> URL)?

    /// The shared bytes, or `nil` before the first byte.
    private var storage: Storage?

    /// The number of chunks of ``storage`` that this value holds.
    private var chunkCount = 0

    /// The number of bytes.
    public private(set) var count = 0

    /// `true` when there are no bytes.
    public var isEmpty: Bool {
        count == 0
    }

    /// The file of the bytes, or `nil` when there are no bytes or when they
    /// are in memory. The file can hold more bytes than this value: only the
    /// first ``count`` bytes are part of it. Do not change the file, and do
    /// not use it after the last copy of this value is gone.
    public var fileURL: URL? {
        storage?.url
    }

    /// Makes an output with no bytes.
    ///
    /// - Parameter makeFile: Makes a new empty file, or `nil` to keep the
    ///   bytes in memory.
    internal init(makeFile: (@Sendable () throws -> URL)? = nil) {
        self.makeFile = makeFile
    }

    // MARK: - Reading

    /// Reads a range of the bytes.
    ///
    /// - Parameter range: The range, in `0..<count`.
    /// - Returns: The bytes of the range.
    /// - Throws: `POSIXError` when the file does not give the bytes. The code
    ///   is `ENOENT` when the file is missing.
    public func data(in range: Range<Int>) throws -> Data {
        precondition(range.lowerBound >= 0 && range.upperBound <= count, "The range is not in the output.")
        guard let storage, !range.isEmpty else {
            return Data()
        }
        return try storage.data(in: range)
    }

    /// Reads all bytes into memory. Use ``data(in:)`` when a part is
    /// sufficient.
    ///
    /// - Returns: All bytes.
    /// - Throws: `POSIXError`, as ``data(in:)``.
    public func data() throws -> Data {
        try data(in: 0..<count)
    }

    /// The range of each chunk that arrived, in order. The ranges have no
    /// gaps, and no range is empty. After a snapshot, the first chunk is the
    /// snapshot.
    public var chunkRanges: [Range<Int>] {
        guard let storage else {
            return []
        }
        let ends = storage.ends(first: chunkCount)
        return zip([0] + ends, ends).map { $0..<$1 }
    }

    // MARK: - Writing

    /// Appends one chunk. When the append fails, the value does not change.
    ///
    /// - Parameter chunk: The bytes. An empty chunk changes nothing.
    /// - Throws: The error of the new file or of the write.
    internal mutating func append(_ chunk: Data) throws {
        guard !chunk.isEmpty else {
            return
        }
        if try storage?.append(chunk, after: chunkCount) != true {
            let copy = Storage(url: try makeFile?())
            for (index, range) in chunkRanges.enumerated() {
                _ = try copy.append(try data(in: range), after: index)
            }
            _ = try copy.append(chunk, after: chunkCount)
            storage = copy
        }
        chunkCount += 1
        count += chunk.count
    }

    /// Replaces all bytes with a snapshot. When the write fails, the value
    /// does not change.
    ///
    /// - Parameter snapshot: The new bytes.
    /// - Throws: The error of the new file or of the write.
    internal mutating func replace(with snapshot: Data) throws {
        var replacement = TerminalOutputBytes(makeFile: makeFile)
        try replacement.append(snapshot)
        self = replacement
    }

    /// Removes all bytes.
    internal mutating func removeAll() {
        self = TerminalOutputBytes(makeFile: makeFile)
    }
}

extension TerminalOutputBytes: Hashable {
    /// `true` when the bytes are equal. Two copies of one file compare with
    /// no read. Bytes that cannot be read are not equal to the bytes of
    /// another file.
    public static func == (left: TerminalOutputBytes, right: TerminalOutputBytes) -> Bool {
        guard left.count == right.count else {
            return false
        }
        guard left.storage !== right.storage else {
            return true
        }
        return left.chunkRanges.allSatisfy { range in
            guard let leftBytes = try? left.data(in: range), let rightBytes = try? right.data(in: range) else {
                return false
            }
            return leftBytes == rightBytes
        }
    }

    /// Hashes only the number of bytes, so that a hash reads no file.
    public func hash(into hasher: inout Hasher) {
        hasher.combine(count)
    }
}

// MARK: - Storage

extension TerminalOutputBytes {
    /// The append-only bytes that the copies of one output share.
    private final class Storage: Sendable {
        private struct State {
            /// The end of each chunk, in order.
            var ends: [Int] = []
            /// The bytes, when there is no file.
            var memory = Data()
        }

        /// The file, or `nil` when the bytes are in memory.
        let url: URL?

        private let state = Mutex(State())

        init(url: URL?) {
            self.url = url
        }

        deinit {
            // A file that is missing already is not an error here.
            if let url {
                unlink(url.path)
            }
        }

        /// The ends of the first chunks.
        func ends(first count: Int) -> [Int] {
            state.withLock { Array($0.ends.prefix(count)) }
        }

        /// Appends a chunk when the caller holds all chunks.
        ///
        /// The write is at the end of the last good chunk. Thus the next
        /// write replaces the part that a failed write left in the file.
        ///
        /// - Parameters:
        ///   - chunk: The bytes.
        ///   - count: The number of chunks that the caller holds.
        /// - Returns: `false` when another copy appended before. Then nothing
        ///   changes.
        func append(_ chunk: Data, after count: Int) throws -> Bool {
            try state.withLock { state in
                guard state.ends.count == count else {
                    return false
                }
                let end = state.ends.last ?? 0
                if let url {
                    try PositionedFile.write(chunk, to: url, at: end)
                } else {
                    state.memory.append(chunk)
                }
                state.ends.append(end + chunk.count)
                return true
            }
        }

        /// Reads a range that no write changes, because a copy of the output
        /// holds it.
        func data(in range: Range<Int>) throws -> Data {
            if let url {
                return try PositionedFile.read(range, from: url)
            }
            return state.withLock { Data($0.memory[range]) }
        }
    }
}

/// Reads and writes a range of a file. Each call opens and closes the file.
private enum PositionedFile {
    static func write(_ data: Data, to url: URL, at offset: Int) throws {
        try withDescriptor(url, O_WRONLY) { descriptor in
            try data.withUnsafeBytes { buffer in
                try transfer(buffer.count, url) { done in
                    pwrite(descriptor, buffer.baseAddress! + done, buffer.count - done, off_t(offset + done))
                }
            }
        }
    }

    static func read(_ range: Range<Int>, from url: URL) throws -> Data {
        try withDescriptor(url, O_RDONLY) { descriptor in
            var data = Data(count: range.count)
            try data.withUnsafeMutableBytes { buffer in
                try transfer(buffer.count, url) { done in
                    pread(descriptor, buffer.baseAddress! + done, buffer.count - done, off_t(range.lowerBound + done))
                }
            }
            return data
        }
    }

    /// Calls `step` until all bytes are done. A step that moves no bytes is
    /// an error: the file is shorter than the output.
    private static func transfer(_ count: Int, _ url: URL, step: (Int) -> Int) throws {
        var done = 0
        while done < count {
            let moved = step(done)
            if moved > 0 {
                done += moved
            } else if moved == 0 {
                throw error(EIO, url)
            } else if errno != EINTR {
                throw error(errno, url)
            }
        }
    }

    private static func withDescriptor<Result>(_ url: URL, _ flags: Int32, _ body: (Int32) throws -> Result) throws -> Result {
        let descriptor = open(url.path, flags | O_CLOEXEC)
        guard descriptor >= 0 else {
            throw error(errno, url)
        }
        defer { close(descriptor) }
        return try body(descriptor)
    }

    private static func error(_ code: Int32, _ url: URL) -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO, userInfo: [NSFilePathErrorKey: url.path])
    }
}
