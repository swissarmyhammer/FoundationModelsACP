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
position_column: review
position_ordinal: '80'
title: 'Request time limit is a required choice: no default (step 5 break)'
---
Asked by the coordinator, 2026-12-10, under the user's rule "no default that hides a missing safety value". Today `requestTimeout: Duration? = nil` is the default (no limit) at ClientSideConnection.swift:52, AgentSideConnection.swift:48 and Connection.swift:559. The change: a public type that states the choice in words, for example `RequestTimeLimit` with `.none` ("no limit") and `.after(Duration)`. The parameter becomes REQUIRED, with NO default, on each public init: ClientSideConnection, AgentSideConnection and Connection, and the internal inits follow (ClientSideConnection.swift:83, Connection.swift:608, RoleConnectionCore.swift:66). The package states no number. The per-call `timeout:` override stays as it is (nil = use the connection's choice). It goes on the step 5 branch: built on step5-one-endpoint, released with it. The users' lines go to foundationmodelsacpclient-a6 and foundationmodelsacpagent-76. #feature