---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9gh3px215ak6ep825ckg8v7
  text: 'Picked up on branch step5-closed-cancel from origin/step5-one-endpoint f35ee6a. Research: `closed` is used only in Sources/FoundationModelsACP (Connection, RoleConnectionCore, AgentSideConnection, ClientSideConnection + the AgentSideConnection doc example) and in Tests/FoundationModelsACPTests (14 call sites + the `finishStream` helper''s doc). No use in acp-test-agent, acp-conformance, ACPConformance, README, DocC catalogs or IntegrationTests, so the integration package needs no build for this change. a26624c (waitForExit key + cancellation handler) is on main only, not on this branch; its pattern is copied. Plan for the red tests (no clock): the waiter is cancelled before the close, so a wait that ignores the cancel ends with the reason and fails crisply instead of hanging (same shape as the a26624c test).'
  timestamp: 2026-12-10T17:48:10.018457+00:00
- actor: claude-code
  id: 01m9ghrt12rbtet6cerndhny19
  text: 'RED (one run, `swift test --filter ThrowsCancellationError`, exit 1): the 4 new tests fail with `an error was expected but none was thrown and "closedLocally" was returned` — Connection: cancelledWaiterThrowsCancellationErrorAndTheConnectionStaysOpen, waiterCancelledBeforeItStartsThrowsCancellationError; ClientSideConnection: cancelledClientSideWaiterThrowsCancellationErrorAndTheConnectionStaysOpen, clientSideWaiterCancelledBeforeItStartsThrowsCancellationError. Discovery: this toolchain warns `NoUseUnstructuredThrowingTask` on a discarded `Task { try ... }`, so the watcher tasks in tests cannot just become throwing; they go through a new test helper `onEnd(of:run:)` (WireTestSupport) that records an unexpected error as a test issue and still runs the follow-up action.'
  timestamp: 2026-12-10T17:59:41.346121+00:00
- actor: claude-code
  id: 01m9gm7hbf9vmfnp55vj1h3qyq
  text: |-
    ### implement — changed
    - head: d1dfbe870efe44c91a7a5b3f2981da738f7c72fc on branch step5-closed-cancel (pushed; parent f35ee6a; step5-one-endpoint untouched)
    - GREEN: the 4 new tests pass (`--filter ThrowsCancellationError`, exit 0)
    - full: `/tmp/sah-build-remote swift build` exit 0, 0 warnings; `/tmp/sah-build-remote swift test` exit 0, 0 warnings — `✔ Test run with 794 tests in 82 suites passed` (+ 21, 40, 148, 51 in the other test bundles; 1054 in all)
    - signatures: `closed: ConnectionCloseReason { get async }` → `{ get async throws }` on Connection (nonisolated), AgentSideConnection, ClientSideConnection, RoleConnectionCore (internal); ConnectionCloseSignal.wait() async → async throws
    - integration package: no use of `closed`, not built.
    - next: review
  timestamp: 2026-12-10T18:42:41.135306+00:00
- actor: claude-code
  id: 01m9gm85dh2kzkz3zv7cy8d56s
  text: 'Read by the lead: the per-waiter key and the cancel check under the lock are correct. step5-one-endpoint is fast-forwarded to d1dfbe8 (1054 tests, exit 0, 0 warnings). It merges with the step 5 release.'
  timestamp: 2026-12-10T18:43:01.681640+00:00
- actor: claude-code
  id: 01m9gt5sj3gtg13cytfnjj98b0
  text: |-
    ### review — clean
    - evidence: `review sha f35ee6a..d1dfbe8` — 0 findings, 0 confirmed, 3 refuted; 21 attempted, 0 failed, 0 skipped; 20 files reviewed, 0 not reviewed. No prior Review Findings sections on the card.
    - next: none; moved to done. The change stays on step5-one-endpoint until the step 5 release.
  timestamp: 2026-12-10T20:26:35.459954+00:00
- actor: claude-code
  id: 01m9gt623hh0szrqydaxkh8ny6
  text: |-
    ### finish iteration 1 — clean
    - implement: not re-run — the work was already committed (d1dfbe8)
    - test: green — step5-one-endpoint, 1054 passed, IntegrationTests 9 passed, 0 warnings
    - commit: d15e137 (a fix that belongs to g7yq3ry)
    - review: clean — f35ee6a..d1dfbe8, 0 findings
    - note: done = reviewed. The code is on step5-one-endpoint and merges to main at the step 5 release.
  timestamp: 2026-12-10T20:26:44.209258+00:00
position_column: done
position_ordinal: d880
title: 'closed ends on the waiter''s cancel: get async throws (step 5 break)'
---
Coordinator's decision, 2026-12-10 (the rule of the week: each wait ends on completion, when the other side is gone, and on cancel). `closed` on Connection (Connection.swift:808), ClientSideConnection (:799), AgentSideConnection (:376) and RoleConnectionCore (:306) becomes `{ get async throws }`. A cancelled waiter gets CancellationError. The connection stays open and usable, and the other waiters still get the reason. ConnectionCloseSignal.swift:31 gets a cancellation handler for each waiter. Red test first: a cancelled waiter of `closed` returns with CancellationError while the connection is open; a request on it then still works; a second waiter gets the reason at the close. No wall clock. The users (main): ACPClient f10a4d1 InProcessAgent.swift:78, Model/ConnectionModel.swift:509, :543; IntegrationTests GraphQLTunnelServer.swift:47, LiveAgentServer.swift:96; tests InProcessAgentTests, ConnectionModelTests. ACPAgent ff2295dd and TestudoApp 8014e3d9: none found. It goes on the step 5 branch (from step5-one-endpoint f35ee6a). #feature