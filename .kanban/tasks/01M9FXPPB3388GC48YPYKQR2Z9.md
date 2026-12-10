---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9fxr8tc0206ehaffntz4csb
  text: |-
    ### implement — stuck
    Research done on branch codex-apply-patch-git (local only, = origin/main 6c676b1, no changes, not pushed).

    Blocker: the brief and the vendored ACP contract disagree. The brief says to use the same form as the Claude Code reader. The `.gitPatch` contract says something else.

    - The contract (`DiffPatchFormat.gitPatch` doc, Sources/FoundationModelsACP/Generated/Unions.generated.swift, vendored from ACP schema-v2.0.0-alpha.13): "One or more `diff --git` sections in Git's `--patch` text format ... every path MUST be absolute, including in `rename from`, `rename to` ... and MUST NOT have a prefix such as Git's default `a/` and `b/` ... Each path, once unquoted, is the same native absolute path string as the matching `changes` entry."
    - What the Claude Code reader writes (`ImportSupport.diff(path:edits:)`, golden claude-code-basic.updates.json): `--- a/work/app/app.swift\n+++ b/work/app/app.swift\n@@\n...`. It has no `diff --git` line, and it puts an `a`/`b` prefix in front of the absolute path. Read as the contract says, that path is `a/work/app/app.swift`, which does not match `changes`. So the existing output does not follow the contract.
    - Moves: today `patchDiff` records `*** Update File: p` + `*** Move to: q` as `.modify(p)`. `DiffChange.Payload` has `.move(DiffPathPairChange)`. The contract wants the patch paths to match `changes` and to use `rename from/to` lines. So a move needs a `.move` change, but `Diff.changes` today does not hold the move target.

    Decision needed:
    (A) Follow the contract. Write `diff --git <abs> <abs>` + `--- <abs>`/`+++ <abs>` (or `/dev/null`) with no prefix, and `rename from`/`rename to` + `.move` change for a move. Also bring `ImportSupport.diff` (Claude Code reader) and its golden to the same form so consumers see one form. That widens the scope.
    (B) Copy the Claude Code form exactly (`--- a<abs>` / `+++ b<abs>`, no `diff --git`). That output does not follow the `.gitPatch` contract.
    Also: should a move emit `.move(from,to)` in `changes`?
    No code written; nothing pushed.
  timestamp: 2026-12-10T12:09:52.204538+00:00
- actor: claude-code
  id: 01m9fxt0d2d8t5g0jrfzg9a53p
  text: 'Decision from the coordinator: (A). Follow the `DiffPatchFormat.gitPatch` contract and widen the card to the Claude Code reader. Every file gets `diff --git <abs> <abs>`, then `--- <abs>`/`+++ <abs>` with no `a/`/`b/` prefix, and `/dev/null` for the missing side. A move gives `.move(from,to)` in changes plus `rename from`/`rename to`. Codex `@@` lines stay as given. A Delete File gets headers only, with no mode line. An Add File gets `@@ -0,0 +1,N @@`. A test checks that each path in the patch equals its changes entry, for both readers. NOTE: this changes the Claude Code reader''s output too: the a/ b/ prefixes are gone and a `diff --git` line is added. Work continues in a re-created worktree .claude/worktrees/codex-apply-patch-git, because the agent worktree was auto-removed.'
  timestamp: 2026-12-10T12:10:49.122249+00:00
- actor: claude-code
  id: 01m9g0e1p9mfhkyrt1fy7dbjq6
  text: |-
    ### implement — changed
    - evidence: branch codex-apply-patch-git pushed, head aef9ebe (aef9ebebadd0f157a292c924e75f0c14d90e0d02) on origin/main 6c676b1. Files: Sources/ACPImport/GitPatchSection.swift (new, shared section writer), Sources/ACPImport/CodexSessionReader.swift (CodexPatch parser + patchDiff + docs), Sources/ACPImport/ImportSupport.swift (diff(path:edits:) through GitPatchSection), Tests/ACPImportTests/GitPatchTests.swift (new, 19 tests), 4 goldens (claude-code-basic.{md,updates.json}, codex-basic.{md,updates.json}).
    - test: `/tmp/sah-build-remote swift build` exit 0, 0 warnings; `/tmp/sah-build-remote swift test` exit 0, 0 warnings: 779 + 21 + 59 + 148 + 51 = 1058 tests, all passed.
    - CLAUDE CODE READER OUTPUT CHANGED: Edit/MultiEdit patches no longer have `a`/`b` prefixes and now start with a `diff --git` line.
    - Found along the way: `URL(fileURLWithPath:).appendingPathComponent(...).path` gives the decomposed form of `é`, so the old cwd join changed non-ASCII paths. The new join puts the strings together as they are.
    - Behavior: if the text is not a Codex patch (no Begin/End envelope, a line in the wrong place, or a relative path with no cwd), the call gets no diff. The old code gave nil only when the text named no file.
    - next: review; when it merges, send the id to ACPAgent.
  timestamp: 2026-12-10T12:56:42.953192+00:00
- actor: claude-code
  id: 01m9g1cxw70mzdcprk77szevsw
  text: |-
    ### implement — changed (coordinator review of aef9ebe)
    - evidence: head 463a98c (463a98c64ed52932ee7208df1a775d036b666532) pushed to codex-apply-patch-git, on top of aef9ebe. `patchDiff` now `throws(CodexPatch.ReadError)` (typed throws; ACPConformance/SAH/Transport already use them) instead of using `try?`. A new `.noFile` case covers an envelope that names no file. At the call site, `ReadState.patchContent`: an unreadable patch puts its raw text in the tool call as `.content(Content(.text))`, and the reader records it with `skipped.skip(error.kind)`, where kind is `apply_patch:no-envelope|no-file|unexpected-line|relative-path`. The `skippedKinds`/`skippedRecordCount` docs (ImportTypes.swift) and the reader doc comment say so.
    - tests: 4 error tests (one per ReadError case) and 6 reader tests: no envelope, unexpected line, relative path with no cwd, each checked for keeping its text and for being recorded.
    - `/tmp/sah-build-remote swift build` exit 0, 0 warnings; `/tmp/sah-build-remote swift test` exit 0, 0 warnings: 779 + 21 + 66 + 148 + 51 = 1065 tests passed.
    - next: review / merge; then send the id to ACPAgent.
  timestamp: 2026-12-10T13:13:34.855613+00:00
position_column: done
position_ordinal: d680
title: 'Codex import: an apply_patch diff is a unified git patch with absolute paths'
---
Asked by ACPAgent (foundationmodelsacpagent-76), 2026-12-10. Today `CodexSessionReader.patchDiff` (Sources/ACPImport/CodexSessionReader.swift:216-235) gives `DiffPatch(format: .unknown("apply_patch"), text: <raw Codex patch>)`. The Claude Code reader gives `.gitPatch` for Edit/MultiEdit (ImportSupport.swift:177). Change: the Codex reader gives `.gitPatch` with a unified diff. For each file: `---`/`+++` lines with the absolute paths from `Diff.changes`; `/dev/null` for an add (old side) or a delete (new side); `*** Move to:` gives the new path; the `*** Begin Patch` / `*** End Patch` / `*** End of File` lines are dropped; the hunks are kept. No reader of the old `.unknown("apply_patch")` form stays (no backward compatibility). Tests: add, delete, update, move, several files, end-of-file marker. When it merges, send the id to ACPAgent, which then deletes its own converter. #feature