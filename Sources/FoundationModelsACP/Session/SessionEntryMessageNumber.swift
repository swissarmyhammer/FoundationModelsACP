extension SessionEntry {
    /// The number of the message of each entry of a transcript.
    ///
    /// This function owns the rule: a message is an entry whose kind is not
    /// ``SessionEntry/Kind/unknown(type:payload:)``, and its number is its
    /// position among the messages, from 1. A read of a transcript counts with
    /// this number as a read of a file counts with lines, and a search hit
    /// can give it, so a read can start at the hit.
    ///
    /// The merge engine only adds entries at the end, and an entry never
    /// changes from or to the unknown kind. Thus a number does not change when
    /// the transcript grows. But a number can name another message after a
    /// resume, when the agent replays the transcript in another order. The
    /// identifier of the entry (``SessionEntry/ID/searchHitID``) does not
    /// change then, so when there is an identifier, use it before the number.
    ///
    /// - Parameter entries: All entries of the transcript, in order
    ///   (``SessionMergeEngine/entries``).
    /// - Returns: One element for each entry, in the same order: the number, or
    ///   `nil` for an unknown entry.
    public static func messageNumbers(of entries: some Sequence<SessionEntry>) -> [Int?] {
        var count = 0
        return entries.map { entry in
            if case .unknown = entry.kind {
                return nil
            }
            count += 1
            return count
        }
    }
}
