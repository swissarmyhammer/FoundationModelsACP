---
assignees:
- claude-code
position_column: done
position_ordinal: d280
title: An entry with no wire id has no text id
---
A plan with unknown content and no `planId`, and an unknown session update, get the text id `position:<n>`. When an agent replays the transcript in another order, that id can name another entry, and a read gives the wrong message with no warning.

Decision of the coordinator (2026-12-06): no text id for such an entry.

- [x] `SessionEntry.ID.searchHitID` is `String?`, and it is nil for `.unidentified`.
- [x] `init?(searchHitID:)` gives nil for `position:<n>`.
- [x] `SessionEntry.ID` does not conform to `LosslessStringConvertible`.
- [x] `.unidentified(position:)` stays as the id in memory. Its documents say: do not store it, do not send it, do not use it with another engine.
- [x] The documents of `searchHitID` say that a search hit and `SessionTranscriptMessage.entryID` of Multitool must both carry this value.
- [x] The documents of `messageNumbers(of:)` tell about a reorder on a resume.