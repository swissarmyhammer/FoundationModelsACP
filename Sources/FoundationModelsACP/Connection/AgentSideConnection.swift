import Foundation

/// The agent side of an ACP connection (spec §4).
///
/// Delegates its transport wiring to a shared `RoleConnectionCore`: inbound
/// Client→Agent calls dispatch to the `Agent` the factory builds, and the
/// connection itself exposes the outbound Agent→Client calls
/// (`sessionUpdate`, `requestPermission`, `createElicitation`,
/// `elicitationComplete`) so the agent can drive the client mid-turn — most
/// importantly to request permission or user input without ever blocking the
/// read loop that keeps `session/cancel` and other traffic flowing.
public final class AgentSideConnection: Sendable {
    /// The prefix of each diagnostic that this type writes to the logger.
    private static let logPrefix = "AgentSideConnection: "

    /// The shared engine owning the connection and the served agent.
    private let core: RoleConnectionCore<any Agent>

    /// The diagnostic sink that the caller gave to `init`.
    private let logger: ACPLogger

    /// The id and the credential of the connection, from the transport, or
    /// `nil` when the transport has no connection header.
    ///
    /// Over ``HTTPServerTransport`` it holds the `Acp-Connection-Id` and the
    /// bearer token of the connection, so the agent can key its state by the
    /// id and take the trust of the connection from the token. The value is
    /// set before the factory runs, so the factory can read it. Nothing the
    /// client sends in a JSON-RPC message changes it.
    public let connectionInfo: ACPConnectionInfo?

    /// Creates the connection, wires the factory's agent, and starts serving.
    ///
    /// The factory receives this connection so the agent it builds can capture
    /// it and issue reverse Agent→Client calls. The agent is stored before the
    /// read loop can dispatch, so the first inbound call always finds it.
    ///
    /// - Parameters:
    ///   - stream: The bidirectional transport to run over.
    ///   - logger: Diagnostic sink; never stdout.
    ///   - requestTimeLimit: How long each outbound request that gives no
    ///     time limit of its own waits for its response.
    ///     `requestPermission` and `createElicitation` wait for a person, so
    ///     they need `.noLimit`, or a limit long enough for a person to answer.
    ///   - factory: Builds the agent from this connection.
    public init(
        stream: any ACPTransport,
        logger: ACPLogger = .disabled,
        requestTimeLimit: RequestTimeLimit,
        _ factory: @Sendable (AgentSideConnection) -> any Agent
    ) async {
        self.logger = logger
        connectionInfo = stream.connectionInfo
        core = await RoleConnectionCore(
            stream: stream,
            logger: logger,
            logPrefix: Self.logPrefix,
            requestTimeLimit: requestTimeLimit,
            servedSide: .agent,
            peerSide: .client,
            dispatchRequest: { handler, params, agent in
                try await Self.serve(handler, params: params, to: agent)
            },
            dispatchNotification: { handler, params, agent in
                await Self.serveNotification(handler, params: params, to: agent, logger: logger)
            }
        )
        let agent = factory(self)
        core.setRole(agent, extensionHandlers: agent.extensionHandlers)
    }

    // MARK: - Inbound dispatch (Client → Agent)

    /// Decodes and dispatches one request to the agent's typed handler.
    ///
    /// Each arm binds a wire method to a statically-typed agent call; the wire
    /// method's parameter type is only known at compile time, so this typed
    /// binding cannot be replaced by a runtime table over the routing metadata.
    ///
    /// - Parameters:
    ///   - handler: The routing table's handler name for the method.
    ///   - params: The raw request parameters.
    ///   - agent: The agent to serve.
    /// - Returns: The encoded response value.
    /// - Throws: `RequestError.methodNotFound` for an unknown handler, or any
    ///   error the agent throws.
    private static func serve(
        _ handler: String,
        params: JSONValue?,
        to agent: any Agent
    ) async throws -> JSONValue {
        switch handler {
        case "initialize":
            return try await RoleDispatch.serveResult(params, as: InitializeRequest.self, agent.initialize)
        case "newSession":
            return try await RoleDispatch.serveResult(params, as: NewSessionRequest.self, agent.newSession)
        case "listSessions":
            return try await RoleDispatch.serveResult(params, as: ListSessionsRequest.self, agent.listSessions)
        case "resumeSession":
            return try await RoleDispatch.serveResult(params, as: ResumeSessionRequest.self, agent.resumeSession)
        case "closeSession":
            return try await RoleDispatch.serveResult(params, as: CloseSessionRequest.self, agent.closeSession)
        case "prompt":
            return try await RoleDispatch.serveResult(params, as: PromptRequest.self, agent.prompt)
        case "loginAuth":
            return try await RoleDispatch.serveResult(params, as: LoginAuthRequest.self, agent.loginAuth)
        case "logoutAuth":
            return try await RoleDispatch.serveResult(params, as: LogoutAuthRequest.self, agent.logoutAuth)
        case "deleteSession":
            return try await RoleDispatch.serveResult(params, as: DeleteSessionRequest.self, agent.deleteSession)
        case "forkSession":
            return try await RoleDispatch.serveResult(params, as: ForkSessionRequest.self, agent.forkSession)
        case "cancelToolCall":
            return try await RoleDispatch.serveResult(params, as: CancelToolCallRequest.self, agent.cancelToolCall)
        case "cancelTerminal":
            return try await RoleDispatch.serveResult(params, as: CancelTerminalRequest.self, agent.cancelTerminal)
        case "setSessionConfigOption":
            return try await RoleDispatch.serveResult(
                params, as: SetSessionConfigOptionRequest.self, agent.setSessionConfigOption
            )
        default:
            throw RequestError.methodNotFound(handler)
        }
    }

    /// Decodes and dispatches one notification to the agent's typed handler.
    ///
    /// A notification that does not decode goes to `logger` as a warning
    /// (see `RoleDispatch.decodeNotification`).
    ///
    /// - Parameters:
    ///   - handler: The routing table's handler name for the notification.
    ///   - params: The raw notification parameters.
    ///   - agent: The agent to serve.
    ///   - logger: The connection logger.
    private static func serveNotification(
        _ handler: String,
        params: JSONValue?,
        to agent: any Agent,
        logger: ACPLogger
    ) async {
        switch handler {
        case "sessionCancel":
            guard
                let notification = RoleDispatch.decodeNotification(
                    params, as: CancelSessionNotification.self, handler: handler, on: .agent,
                    logPrefix: logPrefix, logger: logger
                )
            else {
                return
            }
            await agent.sessionCancel(notification)
        default:
            break
        }
    }

    // MARK: - Outbound (Agent → Client)

    /// Sends a streamed session update to the client.
    ///
    /// Before it sends the update, the method makes sure that the update
    /// obeys the schema rules that its Swift types do not state:
    ///
    /// - A stop reason is an ACP value, or a custom value that starts with
    ///   `_`. ACP keeps other values for future versions.
    /// - The `size` and `used` counts of a `usage_update` are 0 or more.
    /// - The currency of a `usage_update` cost is an ISO 4217 code of three
    ///   upper-case letters.
    ///
    /// An update that breaks a rule does not go to the client. A received
    /// update is not checked: the client decodes such values.
    ///
    /// - Parameter notification: The session-update notification.
    /// - Throws: `EncodingError.invalidValue` when the update breaks a rule
    ///   above, or `ConnectionError.closed` after disconnect.
    public func sessionUpdate(_ notification: UpdateSessionNotification) async throws {
        try notification.update.validateForSending()
        try await core.notify("sessionUpdate", notification)
    }

    /// Requests permission from the client mid-turn.
    ///
    /// A long-lived request on the stable surface: it genuinely waits on
    /// a human, and never blocks the read loop — each inbound request the
    /// underlying connection serves runs in its own `Task`, so this call
    /// suspends only the caller, not the connection.
    ///
    /// - Parameter params: The permission request.
    /// - Returns: The user's permission decision.
    /// - Throws: `RequestError` on a peer error, or `ConnectionError` on
    ///   disconnect.
    public func requestPermission(
        _ params: RequestPermissionRequest
    ) async throws -> RequestPermissionResponse {
        try await core.call("requestPermission", params, returning: RequestPermissionResponse.self)
    }

    /// Requests permission from the client mid-turn, and sends the `_meta`
    /// of `cancellation` in the `$/cancel_request` when the task of the
    /// caller is cancelled.
    ///
    /// Use it to tell the client why the agent withdrew the permission
    /// request, for example with the reason under
    /// ``CancelRequestNotification/reasonMetaKey``:
    ///
    /// ```swift
    /// let cancellation = OutboundCancellation()
    /// let call = Task { try await connection.requestPermission(request, cancellation: cancellation) }
    /// cancellation.setMeta(.object([CancelRequestNotification.reasonMetaKey: .string("run cancelled")]))
    /// call.cancel()
    /// ```
    ///
    /// Contract: call ``OutboundCancellation/setMeta(_:)`` before
    /// `Task.cancel()`. The connection reads the box one time, when it
    /// writes the `$/cancel_request`. When the response, a timeout or a close
    /// comes first, the connection sends no `$/cancel_request`, and the meta
    /// is not used. The client reads the meta with
    /// ``ClientSideConnection/cancelRequestMeta``, and
    /// ``ClientSideConnection/cancelledByPeer`` is `true`.
    ///
    /// - Parameters:
    ///   - params: The permission request.
    ///   - cancellation: Gives the `_meta` of the `$/cancel_request`.
    /// - Returns: The user's permission decision.
    /// - Throws: `RequestError` on a peer error, `ConnectionError` on
    ///   disconnect, or `CancellationError` when the task of the caller is
    ///   cancelled.
    public func requestPermission(
        _ params: RequestPermissionRequest,
        cancellation: OutboundCancellation
    ) async throws -> RequestPermissionResponse {
        try await core.call(
            "requestPermission", params, returning: RequestPermissionResponse.self, cancellation: cancellation)
    }

    /// Requests structured user input from the client.
    ///
    /// Long-lived like `requestPermission`: it genuinely waits on a human —
    /// filling a form or finishing a flow behind a URL — and never blocks the
    /// read loop, because each inbound request the underlying connection
    /// serves runs in its own `Task`, so this call suspends only the caller.
    ///
    /// - Parameter params: The elicitation request.
    /// - Returns: The user's response — accept with content, decline, or
    ///   cancel — as raw JSON (`CreateElicitationResponse`).
    /// - Throws: `RequestError` on a peer error, or `ConnectionError` on
    ///   disconnect.
    public func createElicitation(
        _ params: CreateElicitationRequest
    ) async throws -> CreateElicitationResponse {
        try await core.call("createElicitation", params, returning: CreateElicitationResponse.self)
    }

    /// Requests structured user input from the client, and sends the `_meta`
    /// of `cancellation` in the `$/cancel_request` when the task of the
    /// caller is cancelled.
    ///
    /// Use it to tell the client why the agent ended the question, for
    /// example with the reason under
    /// ``CancelRequestNotification/reasonMetaKey``:
    ///
    /// ```swift
    /// let cancellation = OutboundCancellation()
    /// let call = Task { try await connection.createElicitation(request, cancellation: cancellation) }
    /// cancellation.setMeta(.object([CancelRequestNotification.reasonMetaKey: .string("run cancelled")]))
    /// call.cancel()
    /// ```
    ///
    /// Contract: call ``OutboundCancellation/setMeta(_:)`` before
    /// `Task.cancel()`. The connection reads the box one time, when it
    /// writes the `$/cancel_request`. When the response, a timeout or a close
    /// comes first, the connection sends no `$/cancel_request`, and the meta
    /// is not used. The client reads the meta with
    /// ``ClientSideConnection/cancelRequestMeta``.
    ///
    /// - Parameters:
    ///   - params: The elicitation request.
    ///   - cancellation: Gives the `_meta` of the `$/cancel_request`.
    /// - Returns: The user's response — accept with content, decline, or
    ///   cancel — as raw JSON (`CreateElicitationResponse`).
    /// - Throws: `RequestError` on a peer error, `ConnectionError` on
    ///   disconnect, or `CancellationError` when the task of the caller is
    ///   cancelled.
    public func createElicitation(
        _ params: CreateElicitationRequest,
        cancellation: OutboundCancellation
    ) async throws -> CreateElicitationResponse {
        try await core.call(
            "createElicitation", params, returning: CreateElicitationResponse.self, cancellation: cancellation)
    }

    /// Notifies the client that a URL-based elicitation finished.
    ///
    /// - Parameter notification: The completion notification.
    /// - Throws: `ConnectionError.closed` after disconnect.
    public func elicitationComplete(_ notification: CompleteElicitationNotification) async throws {
        try await core.notify("elicitationComplete", notification)
    }

    // MARK: - Extensions (Agent → Client)

    /// Calls an extension method of the client: a method whose name starts
    /// with `_`.
    ///
    /// The client serves it with a handler of ``Client/extensionHandlers``.
    /// A client with no handler for `method` answers method-not-found.
    ///
    /// - Parameters:
    ///   - method: The wire method. It must start with `_`.
    ///   - params: The params of the call.
    ///   - resultType: The type that the result decodes to. Use ``JSONValue``
    ///     for the raw result.
    /// - Returns: The decoded result.
    /// - Throws: `RequestError` on a peer error, `ConnectionError` on
    ///   disconnect, or a decode failure on a malformed result.
    public func callExtensionMethod<Params: Encodable, Result: Decodable>(
        _ method: String,
        _ params: Params,
        returning resultType: Result.Type
    ) async throws -> Result {
        try await core.callExtension(method, params, returning: resultType)
    }

    /// Sends an extension notification to the client: a notification whose
    /// name starts with `_`.
    ///
    /// The client gives it to a handler of ``Client/extensionHandlers``, or
    /// ignores it when it has no handler for `method`.
    ///
    /// - Parameters:
    ///   - method: The wire method. It must start with `_`.
    ///   - params: The params of the notification.
    /// - Throws: `ConnectionError.closed` after disconnect, or an encoding
    ///   failure.
    public func sendExtensionNotification<Params: Encodable>(_ method: String, _ params: Params) async throws {
        try await core.notifyExtension(method, params)
    }

    /// Shuts the connection down, rejecting every pending request.
    ///
    /// When the connection is open, the close reason becomes
    /// ``ConnectionCloseReason/closedLocally``. When it already closed, the
    /// call has no effect, and ``closed`` keeps the first reason.
    public func close() async {
        await core.close()
    }

    /// Waits until the connection closed, and gives the reason.
    ///
    /// Use this value to release the state of the agent when the client goes
    /// away without `session/close`. For example, the client closes the
    /// standard input of a stdio agent, and the value is
    /// ``ConnectionCloseReason/endOfInput``:
    ///
    /// ```swift
    /// Task {
    ///     do {
    ///         let reason = try await connection.closed
    ///         // Log the reason. Finish the streams, stop the tools, and
    ///         // save the sessions.
    ///     } catch {
    ///         // The task was cancelled before the close. The connection
    ///         // is still open.
    ///     }
    /// }
    /// ```
    ///
    /// The value comes one time for each connection, and each waiter gets
    /// the same reason. A waiter that starts after the close gets the reason
    /// at once. The first event that closes the connection sets the reason:
    /// the end of input, a failure of the input stream, or ``close()``.
    ///
    /// The value comes only after each inbound handler of the agent ended,
    /// finished or cancelled. This includes the work that a handler deferred
    /// with ``afterRespondingToCurrentRequest(_:)``. Thus the agent can
    /// release its state with no race against a handler that still runs.
    ///
    /// Do not wait for this value in an agent method: the value waits for
    /// that method to end.
    ///
    /// A cancel of the waiting task ends only its own wait: the wait throws
    /// `CancellationError` at once, the connection stays open, and each other
    /// waiter still gets the reason. A task that is cancelled when it starts
    /// to wait gets `CancellationError`, also when the connection already
    /// closed.
    ///
    /// - Throws: `CancellationError` when the waiting task is cancelled
    ///   before the reason comes. No other error.
    public var closed: ConnectionCloseReason {
        get async throws { try await core.closed }
    }

    // MARK: - Deferred post-response work

    /// Defers `work` until after this connection has written the response to
    /// whichever inbound request is currently being handled on the calling
    /// task — most importantly `prompt(_:)`, whose response must reach the
    /// wire before the `running` `state_update` that reports the turn it just
    /// accepted (spec §*Prompt Lifecycle*, "acknowledges acceptance").
    ///
    /// A handler cannot simply spawn a `Task` for that first `session/update`
    /// and return: the new `Task` is an independent unit of concurrency that
    /// can reach the wire before this connection's own response-writing task
    /// does, depending on scheduling — a real race, not a hypothetical one.
    /// This defers `work` to run only once the response is *provably*
    /// written, by having the request-dispatch task itself run it right after
    /// `respond`, rather than leaving the ordering to whichever task happens
    /// to reach the transport first.
    ///
    /// Must be called synchronously from within the handler — i.e., before it
    /// returns, with no intervening `await` that could hop to a different
    /// task — and the handler itself must be running on the task dispatching
    /// the request it wants to follow (true for every `Agent` method, which
    /// `RoleConnectionCore` always calls directly, never via a spawned `Task`).
    /// Calling this outside of handling an inbound request is a no-op: there
    /// is no current request to follow, so `work` is silently dropped rather
    /// than run at an arbitrary, unspecified time.
    ///
    /// A task that the handler starts inherits the current request. A call
    /// from that task after the deferred work of the request started to run
    /// does not run `work`, and does not keep it: the connection drops `work`
    /// and logs a warning to its logger. The connection does not run `work`
    /// at once, because then `work` has no order with the deferred work that
    /// still runs. The same occurs when the connection closed before it wrote
    /// the response: the deferred work does not run, and the connection
    /// releases it. Thus, after the deferred work runs or is released, the
    /// connection keeps no reference to it or to the values it captures, also
    /// while a task that the handler started is alive.
    ///
    /// To learn when `work` will never run, use
    /// ``afterRespondingToCurrentRequest(_:onDiscard:)``.
    ///
    /// - Parameter work: The deferred work, run once the current request's
    ///   response has been handed to the transport.
    public func afterRespondingToCurrentRequest(_ work: @escaping @Sendable () async -> Void) {
        Connection.deferAfterCurrentResponse(work, onDiscard: nil)
    }

    /// Defers `work` until after this connection has written the response to
    /// the inbound request that the calling task handles, and calls
    /// `onDiscard` when `work` will never run.
    ///
    /// The rules for `work` are the same as for
    /// ``afterRespondingToCurrentRequest(_:)``. The connection calls
    /// `onDiscard` exactly one time when `work` will never run, and never when
    /// `work` runs. Thus a caller that waits for `work` (for example, with a
    /// continuation) can resume from `onDiscard`, and never stays suspended.
    /// `onDiscard` is synchronous. The cases:
    ///
    /// 1. The connection closed before it wrote the response. The connection
    ///    releases `work`, then calls `onDiscard`.
    /// 2. The call comes after the deferred work of the request ran or was
    ///    released. The connection logs a warning, drops `work`, and calls
    ///    `onDiscard`.
    /// 3. The call comes outside an inbound request. `work` does not run, and
    ///    `onDiscard` runs at once, before this method returns.
    ///
    /// After `work` runs or is released, the connection keeps no reference to
    /// `work` or to `onDiscard`.
    ///
    /// - Parameters:
    ///   - work: The deferred work, run once the current request's response
    ///     has been handed to the transport.
    ///   - onDiscard: Called exactly one time when `work` will never run.
    public func afterRespondingToCurrentRequest(
        _ work: @escaping @Sendable () async -> Void,
        onDiscard: @escaping @Sendable () -> Void
    ) {
        Connection.deferAfterCurrentResponse(work, onDiscard: onDiscard)
    }

    // MARK: - Inserting the user message of a prompt

    /// Inserts the prompt as a user message, echoes the message to the
    /// client, and returns the identifier of the message.
    ///
    /// The ACP prompt lifecycle has three steps for each accepted prompt:
    ///
    /// 1. The agent adds the user message to the conversation and gives it a
    ///    `messageId`.
    /// 2. The agent echoes the message as a `user_message` session update
    ///    with that identifier.
    /// 3. The `session/prompt` response names the same identifier.
    ///
    /// This method does steps 1 and 2. The handler does step 3 with the
    /// returned identifier:
    ///
    /// ```swift
    /// func prompt(_ params: PromptRequest) async throws -> PromptResponse {
    ///     let messageId = connection.insertUserMessage(params)
    ///     connection.afterRespondingToCurrentRequest { /* run the turn */ }
    ///     return PromptResponse(messageId: messageId)
    /// }
    /// ```
    ///
    /// The echo goes to the client after the response, with
    /// ``afterRespondingToCurrentRequest(_:)``. Thus, call this method
    /// synchronously in the handler of the request, before the handler
    /// returns. Outside a request handler, the method stops a debug build
    /// with an assertion, logs the error, and does not send the echo.
    ///
    /// Call it before you defer other work, because deferred work runs in the
    /// order of registration.
    ///
    /// After this call, the prompt is accepted. A `$/cancel_request` that
    /// cancels the handler after this call does not give a `-32800` error:
    /// the connection sends a success response that names the returned
    /// identifier, and then the echo. The deferred work of the request does
    /// not see that cancellation.
    ///
    /// If the handler throws an error that is not a cancellation after this
    /// call, the connection sends the error response and does not send the
    /// echo. Other work that the handler deferred still runs after the error
    /// response.
    ///
    /// If the connection closes before the echo goes out, the connection logs
    /// the failure. A call from a task that the handler started, after the
    /// deferred work of the request started to run, does not send the echo:
    /// the connection drops it and logs a warning, as
    /// ``afterRespondingToCurrentRequest(_:)`` tells.
    ///
    /// To also keep the message in a retained history, use
    /// ``insertUserMessage(_:messageId:into:)``.
    ///
    /// - Parameters:
    ///   - request: The prompt request. The echo carries its session and its
    ///     content.
    ///   - messageId: The identifier of the user message. When it is `nil`,
    ///     the method makes a new unique identifier.
    /// - Returns: The identifier of the user message. Return it in
    ///   ``PromptResponse/messageId``.
    @discardableResult
    public func insertUserMessage(_ request: PromptRequest, messageId: MessageId? = nil) -> MessageId {
        insert(request, messageId: messageId) { _ in }
    }

    /// Inserts the prompt as a user message, echoes the message to the
    /// client, gives the echo to a retained history, and returns the
    /// identifier of the message.
    ///
    /// This method does the same steps as ``insertUserMessage(_:messageId:)``.
    /// It also gives the `user_message` echo to `history`. Thus, the
    /// transcript of the history has the message with the same identifier,
    /// and a later `session/resume` replay keeps that identifier.
    ///
    /// The history and the client get the message on the same condition.
    /// After the connection writes the success response to the current
    /// request, it calls `history` with the echo, and then sends the echo.
    /// Thus `history` runs after this method returns:
    ///
    /// ```swift
    /// let messageId = connection.insertUserMessage(params) { update in
    ///     history.withLock { _ = $0.apply(update) }
    /// }
    /// ```
    ///
    /// When the connection writes an error response, or writes no response,
    /// it does not call `history` and does not send the echo. Thus a handler
    /// that throws an error that is not a cancellation after this call
    /// leaves the history without the message. Outside a request handler,
    /// the method also does not call `history`.
    ///
    /// - Parameters:
    ///   - request: The prompt request. The echo carries its session and its
    ///     content.
    ///   - messageId: The identifier of the user message. When it is `nil`,
    ///     the method makes a new unique identifier.
    ///   - history: Applies the echo to the retained history of the session.
    ///     The connection calls it one time, after the success response and
    ///     before the echo, or never.
    /// - Returns: The identifier of the user message. Return it in
    ///   ``PromptResponse/messageId``.
    @discardableResult
    public func insertUserMessage(
        _ request: PromptRequest,
        messageId: MessageId? = nil,
        into history: @escaping @Sendable (SessionUpdate) -> Void
    ) -> MessageId {
        insert(request, messageId: messageId, recording: history)
    }

    /// Makes the `user_message` echo of a prompt, accepts the current
    /// request, and after the success response to the current request gives
    /// the echo to `record` and sends it.
    ///
    /// - Parameters:
    ///   - request: The prompt request.
    ///   - messageId: The identifier of the user message, or `nil` for a new
    ///     unique identifier.
    ///   - record: Gets the echo update after the success response and
    ///     before the echo is sent.
    /// - Returns: The identifier of the user message.
    private func insert(
        _ request: PromptRequest,
        messageId: MessageId?,
        recording record: @escaping @Sendable (SessionUpdate) -> Void
    ) -> MessageId {
        let insertedId = messageId ?? MessageId(rawValue: UUID().uuidString)
        let echo = UpdateSessionNotification(
            sessionId: request.sessionId,
            update: .userMessage(UserMessage(messageId: insertedId, content: .value(request.prompt)))
        )
        acceptPrompt(naming: insertedId, echoing: echo, recording: record)
        return insertedId
    }

    /// Accepts the current request with a response that names the inserted
    /// message. After that response, gives the `user_message` echo to
    /// `record` and sends the echo.
    ///
    /// After this call, a cancellation of the handler does not give a
    /// `-32800` error: the connection sends the accepted response. After an
    /// error response, the connection does not call `record` and does not
    /// send the echo.
    ///
    /// With no current request, the echo cannot follow a response. This is
    /// an error of the caller: the method stops a debug build, logs the
    /// error, does not call `record`, and does not send the echo.
    ///
    /// - Parameters:
    ///   - messageId: The identifier of the inserted user message.
    ///   - echo: The echo notification.
    ///   - record: Gets the echo update before the echo is sent.
    private func acceptPrompt(
        naming messageId: MessageId,
        echoing echo: UpdateSessionNotification,
        recording record: @escaping @Sendable (SessionUpdate) -> Void
    ) {
        guard let hooks = Connection.currentResponseHooks else {
            assertionFailure("insertUserMessage must run in the handler of a request")
            logger.log(
                Self.logPrefix + "insertUserMessage ran outside a request handler; "
                    + "the user_message echo for session \(echo.sessionId.rawValue) was not sent"
            )
            return
        }
        accept(PromptResponse(messageId: messageId), in: hooks)
        hooks.appendSuccessOnly { [self] in
            record(echo.update)
            do {
                try await sessionUpdate(echo)
            } catch {
                logger.log(Self.logPrefix + "the user_message echo was not sent: \(error)")
            }
        }
    }

    /// Records `response` as the accepted result of the current request.
    ///
    /// A `PromptResponse` always encodes. If it does not, the method stops a
    /// debug build and logs the error. Then a cancellation of the handler
    /// gives the `-32800` error, as before this method.
    ///
    /// - Parameters:
    ///   - response: The response that names the inserted user message.
    ///   - hooks: The collector of the current request.
    private func accept(_ response: PromptResponse, in hooks: ResponseHooks) {
        do {
            hooks.accept(try JSONValue.encode(result: response))
        } catch {
            assertionFailure("a PromptResponse did not encode: \(error)")
            logger.log(
                Self.logPrefix + "the prompt response did not encode, "
                    + "so a cancellation of the handler gives -32800: \(error)"
            )
        }
    }
}
