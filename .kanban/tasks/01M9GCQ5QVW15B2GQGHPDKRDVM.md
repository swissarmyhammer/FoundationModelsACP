---
assignees:
- claude-code
comments:
- actor: claude-code
  id: 01m9gcw153mg7ceyj1ra3955p8
  text: |-
    Picked up on branch pending-request-ends (from origin/main 463a98c). Research:
    - Connection level, all 4 already covered in DisconnectTests.swift: EOF = eofRejectsEveryPendingRequest; input stream failure = streamErrorRejectsPendingRequests; close() = closeRejectsPendingAndRefusesNewRequests; caller cancel while peer never answers = cancellingCallerTaskUnblocksPendingRequest.
    - ClientSideConnection.newSession: cancel = OutgoingRequestEventTests.cancelledCallStartsThenFinishes(newSession); close() = OutgoingRequestEventTests.callInFlightAtCloseFinishesAndTheStreamEnds(newSession); newSession(_:onResponse:) close = NewSessionResponseHookTests aCloseBeforeTheResponseDoesNotRunTheHook. MISSING: EOF and input stream failure through ClientSideConnection.newSession -> adding.
    - grep of Sources: the withUnsafe* hits in HashStamp/SessionByteSource/DescriptorIO/TerminalOutputBytes are byte-buffer access, not continuations. The continuations are exactly the 9 sites the card lists.
  timestamp: 2026-12-10T16:34:04.067214+00:00
- actor: claude-code
  id: 01m9ggrwzx068f97jcacbmq7sx
  text: |-
    AUDIT of each bare continuation (line numbers are at origin/main 463a98c):
    - Connection.swift:741 (Connection.request). Success: the response (resolve in the read loop). Close/transport end: shutDown resumes every pending with ConnectionError.closed; the read loop end (EOF or stream failure) calls shutDown, and so does close(). Cancel: withTaskCancellationHandler, then cancelOutbound fails it with CancellationError. A cancel before registration is caught by the Task.isCancelled check in the body, and a close during the suspension by the isClosed check. SAFE.
    - InboundGate.swift:45. Success: open() from setRole. Close: close() cancels the read task, and onCancel opens the gate. Cancel: onCancel opens it. SAFE.
    - PendingPromptEchoes.swift:53. Success: observe() gets the echo. Close: finishAll() gives ConnectionError.closed, and a later resolve sees isClosed. Cancel: onCancel remove(ticket) gives CancellationError; a cancel before the body runs makes resolve find no ticket, which gives CancellationError. SAFE.
    - PendingPermissionRequests.swift:181 (PermissionAnswer.resolution). Success: the handler's answer, or session/cancel (sessionCancelled). Close: shutDown cancels the inbound dispatch task, then onCancel cancels the handler task, which resolves with the handler's result. Cancel ($/cancel_request): the same path. The stored result means no lost wakeup. SAFE within the package. It does wait for the client's requestPermission handler to honor cancellation, which is the same contract as every inbound handler (Connection.closed waits for handlers).
    - ConnectionCloseSignal.swift:31 (Connection/AgentSideConnection/ClientSideConnection.closed). Success = close: fire() after shutDown and after every inbound task ended. Cancel: it does NOT resume. That is the documented contract ("does not stop when the waiting task is cancelled", like Task.value). SAFE BY CONTRACT, not changed. NOTE FOR LEAD: making it cancellable is a public API change: `closed` becomes `get async throws` with CancellationError (no new error type needed). It still hangs if an inbound handler ignores cancel, by design.
    - SubprocessTransport.swift:133 (waitForExit, internal, used only by tests). Success: terminationHandler recordExit. Close: close() reaps (SIGTERM), then the exit resumes it. Cancel: there was NO handler, so a cancelled waiter stayed until the child exited. HOLE, now FIXED (a26624c): throws CancellationError. Red test: SubprocessReapTests cancellingAWaitForExitEndsItWithCancellationError (red: returned status 15). Internal, so no public API change.
    - HTTPServerTransport.swift:194 (OneShot.wait in start()). Success: listener .ready. Close: stop() cancels the listener, and .cancelled gives StoppedError. I checked with a probe that a stop() before start() also fires .cancelled. Cancel: there was NO handler, so a cancelled start waited for the port and then listened. HOLE, now FIXED (b0f1bda): onCancel resumes CancellationError and calls stop(). OneShot now keeps a result that comes before the wait. Red test: IntegrationTests HTTPServerTransportLiveTests aStartInACancelledTaskEndsWithCancellationError (red: returned port 63058). Public behavior change: start() can now throw CancellationError (no new error type).
    - HTTPServerTransport.swift:339 read() / :357 write() (NWConnection receive/send). Success: the NW callback. Close: socket.cancel() completes the pending receive/send with an error. stop() cancels the socket tasks, the serve onCancel cancels the socket, and the connection's end in stream() cancels the socket too. Cancel: serve's withTaskCancellationHandler, then socket.cancel(). SAFE.
    - No other continuations: the withUnsafeBytes/withUnsafeMutableBytes hits are byte-buffer access.
    Part 1: the only missing case was through ClientSideConnection.newSession with EOF and input stream failure. Added PendingNewSessionEndTests.newSessionEndsWithClosedWhenTheInputEnds (finished, failed); it passed at once, which proves the existing behavior.
  timestamp: 2026-12-10T17:42:15.805422+00:00
- actor: claude-code
  id: 01m9ggrzze49eq2n3z8nzga84j
  text: |-
    ### implement — changed
    - evidence: branch pending-request-ends pushed, head b0f1bda (c054869 test, a26624c fix waitForExit, b0f1bda fix HTTP start). `/tmp/sah-build-remote swift build`: exit 0, 0 warnings. `/tmp/sah-build-remote swift test`: exit 0, 0 warnings; main line "Test run with 781 tests in 83 suites passed", and the other targets 21/66/148/51 all passed. IntegrationTests HTTPServerTransport tests: 3 passed. They were run through a symlink named FoundationModelsACP, because the integration package resolves `..` by folder name and the worktree folder name breaks it.
    - files: Tests/FoundationModelsACPTests/PendingNewSessionEndTests.swift (new), Tests/FoundationModelsACPTests/SubprocessReapTests.swift, Sources/FoundationModelsACP/Transport/SubprocessTransport.swift, Sources/FoundationModelsACP/Transport/HTTPServerTransport.swift, IntegrationTests/Tests/FoundationModelsACPIntegrationTests/HTTPServerTransportLiveTests.swift
    - next: review
  timestamp: 2026-12-10T17:42:18.862652+00:00
position_column: done
position_ordinal: d780
title: 'Every pending request ends: reply, close/transport end, or caller cancel (proof + bare continuation audit)'
---
Asked by the coordinator and testudoapp-a4 (2026-12-10). The TestudoApp dump /tmp/sah-shared/testudoapp-dump-83034.txt shows `Connection.request` ← `ClientSideConnection.newSession` waiting forever.

FINDING (lead, from the dump): Connection.request already has a cancellation handler (Connection.swift:740, onCancel → cancelOutbound → fail with CancellationError) and a close path (shutDown rejects every pending request with ConnectionError.closed, Connection.swift ~1405; read loop end → shutDown, ~830). In the dump the client task is NOT cancelled (a Testing withTimeLimit sibling still sleeps). The AGENT side never answers: 14 agent tasks wait in ACPAgent `BlockingFileReads.read` (Sources/FoundationModelsACPAgent/Agent/BlockingFileReads.swift: a withCheckedContinuation on a concurrent DispatchQueue, with no cancellation handler) ← SessionAgentResolution.workingDirectoryAgent ← RoutedACPAgent.newSession. 10 of them are flagged cancelled but cannot end. So the cause is ACPAgent's, not this package's.

THIS CARD: (1) prove (b) and (c) here with tests that do not use a wall-clock wait: a pending request ends with ConnectionError.closed when the transport's input ends (EOF), when the input stream fails, and on close(); and it ends with CancellationError when the caller's task is cancelled while the peer never answers. Check DisconnectTests.swift:77, RequestCancelOrderTests and CancelRequestMetaTests first; add only the missing cases. (2) Audit every bare continuation in Sources (withChecked*/withUnsafe* with no cancellation handler and no close path): SubprocessTransport.swift:133, HTTPServerTransport.swift:194, :339, :357, ConnectionCloseSignal.swift:31, PendingPermissionRequests.swift:181 (and the ones inside a handler: Connection.swift:741, InboundGate.swift:45, PendingPromptEchoes.swift:53). For each, record on this card: what resumes it on success, on close, and on cancel. Fix a real hole with a red test first. #bug