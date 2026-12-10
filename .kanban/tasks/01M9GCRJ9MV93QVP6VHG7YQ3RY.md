---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9gcvbkzed9c2rn14bnxm47e
  text: 'Picked up. Branch step5-request-time-limit from origin/step5-one-endpoint 7decf28 (upstream unset so a push cannot land on step5-one-endpoint). Research: the limit is chosen in Connection.request (`timeout ?? requestTimeout`) and given to makeTimeoutTask, which starts a timer through the RequestTimeoutScheduler seam. Tests drive that seam with Tests/FoundationModelsACPTests/ManualRequestTimeouts.swift (no clock); existing timeout tests live in DisconnectTests.swift (// MARK: - Timeout). Plan: new public enum RequestTimeLimit { none, after(Duration) } in Connection/RequestTimeLimit.swift; label renamed requestTimeout -> requestTimeLimit everywhere (inits, stored property, test helpers); no default on any init or helper. Call sites outside tests: acp-test-agent/main.swift, ACPConformance/AgentProcess.swift, README, the doc example in HTTPServerTransport.swift; all take `.none` (the behavior they had).'
  timestamp: 2026-12-10T16:33:42.015061+00:00
- actor: claude-code
  id: 01m9gfv2k50qszk3xb1ea681cb
  text: |-
    ### implement — changed
    - head: 3f6506d5626849cde85fa27a6948ca9352db96c3 on origin/step5-request-time-limit (parent 7decf28, origin/step5-one-endpoint not touched)
    - test: `/tmp/sah-build-remote swift test` exit 0, 0 warnings; Swift Testing runs: 790 tests in 82 suites, 21 in 3, 40 in 5, 148 in 19, 51 in 6 — all passed (1050). `swift build` exit 0, 0 warnings.
    - RED seen: tests did not compile ("cannot find type 'RequestTimeLimit'"); GREEN: connectionTimeLimitFailsSilentRequest, connectionWithNoTimeLimitStartsNoTimeout, perCallTimeoutWinsOverConnectionTimeLimit, perRequestTimeoutFiresWhenPeerNeverAnswers pass (ManualRequestTimeouts seam, no clock).
    - API: new `public enum RequestTimeLimit: Hashable, Sendable { case none; case after(_ limit: Duration) }`; label `requestTimeout: Duration? = nil` -> `requestTimeLimit: RequestTimeLimit` (no default) on ClientSideConnection/AgentSideConnection/Connection public inits, the internal inits, RoleConnectionCore, the stored property, and the test helpers (ManualRequestTimeouts, RawAgentPeer).
    - 164 call sites take `.none` (their old behavior); acp-test-agent, ACPConformance AgentProcess, README, HTTPServerTransport and StdioTransport doc examples included; RequestTimeLimit added to the DocC topics.
    - next: review
  timestamp: 2026-12-10T17:25:58.501067+00:00
- actor: claude-code
  id: 01m9ggdnh7w4bg79s65nf27t8b
  text: Read by the lead. The case is renamed .none → .noLimit (it clashed with Optional.none). step5-one-endpoint is fast-forwarded to f35ee6a (1050 tests, exit 0, 0 warnings). It merges with the step 5 release.
  timestamp: 2026-12-10T17:36:07.719827+00:00
- actor: claude-code
  id: 01m9gt1fkv46p6hws63caqp17a
  text: |-
    ### test — green
    - evidence: root build and test exit 0, 1054 passed, 0 warnings; IntegrationTests first failed to compile (HTTPServerTransportLiveTests.swift:92 missed the required requestTimeLimit:), after the fix 9 passed, 0 warnings
    - next: commit the fix, then review
  timestamp: 2026-12-10T20:24:14.203880+00:00
- actor: claude-code
  id: 01m9gtbkp4507561mkzpyxwsth
  text: |-
    ### review — findings
    - evidence: `review sha 7decf28..f35ee6a`: 2 findings, 2 confirmed, 0 refuted, 0 failed (Sources/FoundationModelsACP/Connection/Connection.swift:1281, Tests/FoundationModelsACPTests/DisconnectTests.swift:182); README.md and Documentation.docc/FoundationModelsACP.md not reviewed (no validator matches). `review sha d15e137~1..d15e137`: 0 findings, 0 failed.
    - next: implement the 2 open findings, then review again; the card stays in review
  timestamp: 2026-12-10T20:29:46.052322+00:00
- actor: claude-code
  id: 01m9gtbwmwjfp653z36d7q4esv
  text: |-
    ### finish iteration 1 — findings
    - implement: not re-run — the work was already committed (3f6506d, f35ee6a)
    - test: green after one fix — 1054 passed, IntegrationTests 9 passed
    - commit: d15e137
    - review: findings — Sources/FoundationModelsACP/Connection/Connection.swift:1281, Tests/FoundationModelsACPTests/DisconnectTests.swift:182
  timestamp: 2026-12-10T20:29:55.228794+00:00
- actor: claude-code
  id: 01m9gtyw2c16ej4w9x292r5qm4
  text: |-
    ### implement — changed
    - evidence: Sources/FoundationModelsACP/Connection/Connection.swift (the `- Returns:` line of `makeTimeoutTask` now names `.noLimit`; no other doc or code site in Sources/FoundationModelsACP names `.none`), Tests/FoundationModelsACPTests/DisconnectTests.swift (both literals are named: `testRequestTimeoutSeconds`, `testCallTimeoutSeconds`). swiftlint `no_magic_numbers` on the two files: 2 violations before, 0 after. `/tmp/sah-build-remote swift build` exit 0, 0 warnings; `swift test` exit 0, 1054 passed (794 + 21 + 40 + 148 + 51), 0 warnings.
    - note: IntegrationTests not run again; the change is one doc line and two test constants.
    - note: `.seconds(7)` is also in Tests/FoundationModelsACPTests/SessionUpdateStreamTests.swift and OutgoingRequestEventTests.swift; no finding names those files, so they are not changed.
    - next: commit, then review. The card stays in doing.
  timestamp: 2026-12-10T20:40:17.228632+00:00
- actor: claude-code
  id: 01m9gveg2m319mx4hmz41d2w1a
  text: |-
    ### review — clean
    - evidence: `review sha HEAD~1..HEAD` (commit 1e3a84b): 0 findings, 0 confirmed, 0 refuted, 0 failed (7 attempted); 2 files reviewed, 4 .kanban/ files excluded by .reviewignore. Both prior findings are checked. The test step reported IntegrationTests green after the fix.
    - next: none; the card moved to done
  timestamp: 2026-12-10T20:48:49.236011+00:00
- actor: claude-code
  id: 01m9gvetjjfmbncp5z1epbe8cy
  text: |-
    ### finish iteration 2 — clean
    - implement: changed — Connection.swift, DisconnectTests.swift
    - test: green — 1054 passed, IntegrationTests 9 passed, 0 warnings
    - commit: 1e3a84b
    - review: clean — HEAD~1..HEAD, 0 findings
    - note: done = reviewed. The code is on step5-one-endpoint and merges to main at the step 5 release.
  timestamp: 2026-12-10T20:48:59.986085+00:00
position_column: done
position_ordinal: d980
title: 'Request time limit is a required choice: no default (step 5 break)'
---
Asked by the coordinator, 2026-12-10, under the user's rule "no default that hides a missing safety value". Today `requestTimeout: Duration? = nil` is the default (no limit) at ClientSideConnection.swift:52, AgentSideConnection.swift:48 and Connection.swift:559. The change: a public type that states the choice in words, for example `RequestTimeLimit` with `.none` ("no limit") and `.after(Duration)`. The parameter becomes REQUIRED, with NO default, on each public init: ClientSideConnection, AgentSideConnection and Connection, and the internal inits follow (ClientSideConnection.swift:83, Connection.swift:608, RoleConnectionCore.swift:66). The package states no number. The per-call `timeout:` override stays as it is (nil = use the connection's choice). It goes on the step 5 branch: built on step5-one-endpoint, released with it. The users' lines go to foundationmodelsacpclient-a6 and foundationmodelsacpagent-76. #feature

## Review Findings (2026-12-10 14:26)

> Scope: `review sha 7decf28..f35ee6a` — reviewed the diffs only — lines this change added or modified. 44 file(s) reviewed, 2 not reviewed.

> 2 file(s) not reviewed — no validator matched:
> - `README.md` — no validator matches this file
> - `Sources/FoundationModelsACP/Documentation.docc/FoundationModelsACP.md` — no validator matches this file

- [x] `Sources/FoundationModelsACP/Connection/Connection.swift:1281` `completeness/invariant-propagation` — The doc comment on `makeTimeoutTask` still says it returns `nil` for `.none`. This change renamed that case to `.noLimit` (RequestTimeLimit.swift:17), so the rename reached the code but not this doc site. The stale name points readers at a case that no longer exists, and it contradicts the `.noLimit` line in the same doc block at line 1280. Change the doc line to read ``nil` for `.noLimit`` so it names the case that exists.
- [x] `Tests/FoundationModelsACPTests/DisconnectTests.swift:182` `code-hygiene/magic-numbers-swift` — Magic numbers should be replaced by named constants.

## Review Findings (2026-12-10 14:29)

> Scope: `review sha d15e137~1..d15e137` — reviewed the diffs only — lines this change added or modified. 1 file(s) reviewed, 14 not reviewed.

> 14 file(s) not reviewed — excluded by an ignore rule:
> - `.kanban/ (from .reviewignore)` — 14 file(s)
