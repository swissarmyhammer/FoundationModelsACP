import Foundation

extension SAH {
    /// The wire types of the session Trash.
    ///
    /// The Trash keeps the sessions that the user removed, so that the user
    /// can put a session back. Only `_sah/session/emptyTrash` deletes a
    /// session for ever:
    ///
    /// | Method | Direction | Params | Result |
    /// |---|---|---|---|
    /// | `_sah/session/trash` | client to agent, request | ``TrashRequest`` | ``TrashResponse`` |
    /// | `_sah/session/putBack` | client to agent, request | ``PutBackRequest`` | ``PutBackResponse`` |
    /// | `_sah/session/emptyTrash` | client to agent, request | ``EmptyTrashRequest`` | ``EmptyTrashResponse`` |
    ///
    /// Rules:
    ///
    /// - **Capability.** The agent advertises the Trash with
    ///   `_meta.sah.trash = true` in the `initialize` response
    ///   (``SAH/InitializeMeta/trash``). A client sends a Trash method only
    ///   when the agent advertises it.
    /// - **`session/delete`.** The wire of the ACP `session/delete` does not
    ///   change. An agent with the Trash serves it as a move to the Trash:
    ///   the same as `_sah/session/trash`. It does not delete the session for
    ///   ever.
    /// - **List.** `session/list` gives no trashed session unless its request
    ///   asks for them with `_meta.sah.trash` (``SAH/TrashFilter``). Each
    ///   trashed `SessionInfo` has the time of its move to the Trash in
    ///   `_meta.sah.trashed` (``SAH/Trashed``).
    /// - **Errors.** `_sah/session/emptyTrash` refuses the whole call with
    ///   ``EmptyTrashError`` when an id is not in the Trash or names a tree
    ///   that still has a live session. It then deletes no session. An id
    ///   that the agent does not have gives the ACP resource-not-found error
    ///   (`-32002`) for each of the three methods, with a
    ///   ``SessionNotFoundErrorData`` that names the id in `data`.
    ///
    /// ``SAH/version`` does not change: an old peer ignores the new members.
    public enum Trash {
        /// The method names of the Trash.
        public enum Method {
            /// `_sah/session/trash`: a request that moves a session to the
            /// Trash.
            public static let trash = "_sah/session/trash"

            /// `_sah/session/putBack`: a request that moves a session from
            /// the Trash back to the live sessions.
            public static let putBack = "_sah/session/putBack"

            /// `_sah/session/emptyTrash`: a request that deletes trashed
            /// sessions for ever.
            public static let emptyTrash = "_sah/session/emptyTrash"
        }
    }
}

// MARK: - Requests and responses

extension SAH.Trash {
    /// The params of `_sah/session/trash`: the session to move to the Trash.
    ///
    /// The agent moves the session and each of its child sessions. A
    /// session that is already in the Trash stays there, and the call
    /// succeeds. An id that the agent does not have gives the ACP
    /// resource-not-found error (`-32002`) with a
    /// ``SessionNotFoundErrorData`` in `data`.
    public struct TrashRequest: Codable, Hashable, Sendable {
        /// The session to move to the Trash.
        public var sessionId: SessionId

        /// The ACP `_meta` value, or `nil`.
        public var meta: JSONValue?

        /// Makes the params.
        ///
        /// - Parameters:
        ///   - sessionId: The session to move to the Trash.
        ///   - meta: The ACP `_meta` value, or `nil`.
        public init(sessionId: SessionId, meta: JSONValue? = nil) {
            self.sessionId = sessionId
            self.meta = meta
        }

        private enum CodingKeys: String, CodingKey {
            case sessionId
            case meta = "_meta"
        }
    }

    /// The result of `_sah/session/trash`. It has no member other than
    /// `_meta`.
    public struct TrashResponse: Codable, Hashable, Sendable {
        /// The ACP `_meta` value, or `nil`.
        public var meta: JSONValue?

        /// Makes the result.
        ///
        /// - Parameter meta: The ACP `_meta` value, or `nil`.
        public init(meta: JSONValue? = nil) {
            self.meta = meta
        }

        private enum CodingKeys: String, CodingKey {
            case meta = "_meta"
        }
    }

    /// The params of `_sah/session/putBack`: the session to move from the
    /// Trash back to the live sessions.
    ///
    /// The agent moves the session and each of its child sessions. After
    /// the call, `session/list` gives the session again with no filter, and
    /// the session has no `_meta.sah.trashed`. A session that is already
    /// live stays live, and the call succeeds. An id that the agent does not
    /// have gives the ACP resource-not-found error (`-32002`) with a
    /// ``SessionNotFoundErrorData`` in `data`.
    public struct PutBackRequest: Codable, Hashable, Sendable {
        /// The session to put back.
        public var sessionId: SessionId

        /// The ACP `_meta` value, or `nil`.
        public var meta: JSONValue?

        /// Makes the params.
        ///
        /// - Parameters:
        ///   - sessionId: The session to put back.
        ///   - meta: The ACP `_meta` value, or `nil`.
        public init(sessionId: SessionId, meta: JSONValue? = nil) {
            self.sessionId = sessionId
            self.meta = meta
        }

        private enum CodingKeys: String, CodingKey {
            case sessionId
            case meta = "_meta"
        }
    }

    /// The result of `_sah/session/putBack`. It has no member other than
    /// `_meta`.
    public struct PutBackResponse: Codable, Hashable, Sendable {
        /// The ACP `_meta` value, or `nil`.
        public var meta: JSONValue?

        /// Makes the result.
        ///
        /// - Parameter meta: The ACP `_meta` value, or `nil`.
        public init(meta: JSONValue? = nil) {
            self.meta = meta
        }

        private enum CodingKeys: String, CodingKey {
            case meta = "_meta"
        }
    }

    /// The params of `_sah/session/emptyTrash`: the trashed sessions to
    /// delete for ever.
    ///
    /// - With no `sessionIds` member, the agent empties the whole Trash.
    /// - With `sessionIds`, the agent deletes only these sessions ("Delete
    ///   Immediately"). Each one must be in the Trash.
    /// - With an empty `sessionIds` list, the agent deletes no session, and
    ///   the call succeeds. An empty list does not empty the whole Trash.
    ///
    /// When the agent refuses one id, it refuses the whole call with
    /// ``EmptyTrashError`` and deletes no session.
    public struct EmptyTrashRequest: Codable, Hashable, Sendable {
        /// The sessions to delete, or `nil` to empty the whole Trash. An
        /// empty list deletes no session.
        public var sessionIds: [SessionId]?

        /// The ACP `_meta` value, or `nil`.
        public var meta: JSONValue?

        /// Makes the params.
        ///
        /// - Parameters:
        ///   - sessionIds: The sessions to delete, or `nil` to empty the
        ///     whole Trash.
        ///   - meta: The ACP `_meta` value, or `nil`.
        public init(sessionIds: [SessionId]? = nil, meta: JSONValue? = nil) {
            self.sessionIds = sessionIds
            self.meta = meta
        }

        private enum CodingKeys: String, CodingKey {
            case sessionIds
            case meta = "_meta"
        }
    }

    /// The result of `_sah/session/emptyTrash`. It has no member other than
    /// `_meta`.
    public struct EmptyTrashResponse: Codable, Hashable, Sendable {
        /// The ACP `_meta` value, or `nil`.
        public var meta: JSONValue?

        /// Makes the result.
        ///
        /// - Parameter meta: The ACP `_meta` value, or `nil`.
        public init(meta: JSONValue? = nil) {
            self.meta = meta
        }

        private enum CodingKeys: String, CodingKey {
            case meta = "_meta"
        }
    }
}

// MARK: - Errors

extension SAH.Trash {
    /// An error with which the agent refuses `_sah/session/emptyTrash`.
    ///
    /// The agent sends it as a JSON-RPC error: the code is the numeric code
    /// of the case, and `data` names the case and the refused sessions:
    ///
    /// ```json
    /// {"code": -32090, "message": "Not in the Trash",
    ///  "data": {"code": "NOT_TRASHED", "sessionIds": ["s-1"]}}
    /// ```
    ///
    /// The codes are in the block of SAH error codes (see ``SAH``). A
    /// reader takes a case only when the numeric code and `data.code` agree.
    ///
    /// An agent throws the error from its handler. The connection sends its
    /// ``requestError`` (``RequestErrorConvertible``). A client reads the
    /// error back with ``init(_:)``.
    public enum EmptyTrashError: RequestErrorConvertible, Hashable, Sendable {
        /// `NOT_TRASHED` (`-32090`): an id is not in the Trash. For example,
        /// a Put Back made the session live again.
        ///
        /// - Parameter sessionIds: The ids that are not in the Trash.
        case notTrashed(sessionIds: [SessionId])

        /// `LIVE_SESSION` (`-32091`): the tree of an id still has a live
        /// session. For example, a sub-agent child of the session still
        /// runs.
        ///
        /// - Parameter sessionIds: The ids whose tree has a live session.
        case liveSession(sessionIds: [SessionId])

        /// The JSON-RPC code of ``notTrashed(sessionIds:)``.
        public static let notTrashedCode = ErrorCode(wireValue: -32090)

        /// The JSON-RPC code of ``liveSession(sessionIds:)``.
        public static let liveSessionCode = ErrorCode(wireValue: -32091)

        /// The name of ``notTrashed(sessionIds:)`` in `data.code`.
        static let notTrashedName = "NOT_TRASHED"

        /// The name of ``liveSession(sessionIds:)`` in `data.code`.
        static let liveSessionName = "LIVE_SESSION"

        /// The `data` member that names the case.
        static let codeMember = "code"

        /// The `data` member that holds the refused session ids.
        static let sessionIdsMember = "sessionIds"

        /// Reads the error from a JSON-RPC error of the agent.
        ///
        /// The numeric code selects the case, and `data.code` must name the
        /// same case. The ids come from `data.sessionIds`. When `data` has no
        /// valid list, the case has no id.
        ///
        /// - Parameter error: The error of the agent.
        /// - Returns: `nil` when the code is not a code of this type, or when
        ///   `data.code` does not name the case of the code. Another
        ///   implementation can use the same number for a different error.
        public init?(_ error: RequestError) {
            let name = ExtensionMeta.payload(String.self, in: error.data, member: Self.codeMember)
            switch error.code {
            case .unknown(Self.notTrashedCode.wireValue) where name == Self.notTrashedName:
                self = .notTrashed(sessionIds: Self.sessionIds(in: error.data))
            case .unknown(Self.liveSessionCode.wireValue) where name == Self.liveSessionName:
                self = .liveSession(sessionIds: Self.sessionIds(in: error.data))
            case .parseError, .invalidRequest, .methodNotFound, .invalidParams, .internalError, .requestCancelled,
                .authenticationRequired, .resourceNotFound, .unsupportedProtocolVersion, .unknown:
                return nil
            }
        }

        /// Reads the refused session ids from the `data` of an error.
        ///
        /// - Parameter data: The `data` of the error, or `nil`.
        /// - Returns: The ids, or an empty list when `data` has no valid
        ///   list.
        private static func sessionIds(in data: JSONValue?) -> [SessionId] {
            ExtensionMeta.payload([SessionId].self, in: data, member: sessionIdsMember) ?? []
        }

        /// The JSON-RPC error that the agent sends for this error.
        public var requestError: RequestError {
            RequestError(
                code: code,
                message: message,
                data: .object([
                    Self.codeMember: .string(name),
                    Self.sessionIdsMember: .array(sessionIds.map { .string($0.rawValue) }),
                ])
            )
        }

        /// The refused session ids.
        public var sessionIds: [SessionId] {
            switch self {
            case .notTrashed(let sessionIds), .liveSession(let sessionIds):
                sessionIds
            }
        }

        /// The JSON-RPC code of the case.
        private var code: ErrorCode {
            switch self {
            case .notTrashed: Self.notTrashedCode
            case .liveSession: Self.liveSessionCode
            }
        }

        /// The name of the case in `data.code`.
        private var name: String {
            switch self {
            case .notTrashed: Self.notTrashedName
            case .liveSession: Self.liveSessionName
            }
        }

        /// The short text of the JSON-RPC error.
        private var message: String {
            switch self {
            case .notTrashed: "Not in the Trash"
            case .liveSession: "A session is live"
            }
        }
    }
}

// MARK: - Trashed

extension SAH {
    /// The time of the move of a session to the Trash, in
    /// `_meta.sah.trashed` of a `SessionInfo` of `session/list`.
    ///
    /// The agent sends it on each trashed session, and on no live session:
    ///
    /// ```json
    /// {"sessionId": "s-1", "cwd": "/work",
    ///  "_meta": {"sah": {"trashed": {"at": "2026-12-07T10:15:30.250Z"}}}}
    /// ```
    ///
    /// The time is ISO 8601 text in UTC. A writer sends milliseconds. A
    /// reader also takes a time with no fractional seconds.
    public struct Trashed: Codable, Hashable, Sendable {
        /// The `_meta.sah` member name of the object.
        public static let metaKey = "trashed"

        /// The time of the move to the Trash.
        public var at: Date

        /// Makes the object.
        ///
        /// - Parameter at: The time of the move to the Trash.
        public init(at: Date) {
            self.at = at
        }

        /// The format that a writer uses: ISO 8601 with milliseconds.
        private static let fractionalFormat = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

        /// The format of a time with no fractional seconds.
        private static let wholeSecondsFormat = Date.ISO8601FormatStyle()

        private enum CodingKeys: String, CodingKey {
            case at
        }

        /// Decodes the object, and reads its time as ISO 8601 text.
        ///
        /// - Parameter decoder: The decoder positioned at the object.
        /// - Throws: `DecodingError` when `at` is absent or is not ISO 8601
        ///   text.
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let text = try container.decode(String.self, forKey: .at)
            guard let date = Self.date(from: text) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .at, in: container, debugDescription: "The trash time is not ISO 8601 text: \(text)")
            }
            at = date
        }

        /// Encodes the object, with its time as ISO 8601 text with
        /// milliseconds.
        ///
        /// - Parameter encoder: The encoder to write the object into.
        /// - Throws: Rethrows any error from the encoder.
        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(at.formatted(Self.fractionalFormat), forKey: .at)
        }

        /// Reads ISO 8601 text, with fractional seconds or without them.
        ///
        /// - Parameter text: The text.
        /// - Returns: The time, or `nil` when the text is not ISO 8601.
        private static func date(from text: String) -> Date? {
            (try? fractionalFormat.parse(text)) ?? (try? wholeSecondsFormat.parse(text))
        }

        /// Reads the object from `_meta.sah.trashed` of a `SessionInfo`.
        ///
        /// - Parameter meta: The `_meta` value, or `nil`.
        /// - Returns: The object, or `nil` when it is absent or is not valid.
        ///   A live session has no object.
        public static func extract(from meta: JSONValue?) -> Trashed? {
            SAH.payload(Trashed.self, inSAHObjectOf: meta, member: metaKey)
        }

        /// Writes this object into `_meta.sah.trashed` of a `_meta` value.
        ///
        /// The function keeps every other member of `_meta` and of
        /// `_meta.sah`. When `meta` or `_meta.sah` is a value that is not an
        /// object, the function returns `meta` unchanged.
        ///
        /// - Parameter meta: The `_meta` value to write into, or `nil`.
        /// - Returns: The `_meta` value to send.
        /// - Throws: `EncodingError` when the object cannot be encoded.
        public func inject(into meta: JSONValue?) throws -> JSONValue {
            try SAH.inject(self, intoSAHObjectOf: meta, member: Self.metaKey)
        }
    }
}

// MARK: - List filter

extension SAH {
    /// The filter that tells `session/list` which sessions to give: live,
    /// trashed, or both. It is in `_meta.sah.trash` of a
    /// `ListSessionsRequest`.
    ///
    /// ```json
    /// {"cwd": "/work", "_meta": {"sah": {"trash": "only"}}}
    /// ```
    ///
    /// A request with no filter gives no trashed session: the default is
    /// ``exclude``. An agent refuses a filter that it does not know with
    /// `-32602` invalid-params (``extract(from:)``).
    public enum TrashFilter: String, Codable, Hashable, Sendable, CaseIterable {
        /// Only the live sessions. This is the default.
        case exclude

        /// Only the trashed sessions, for a Trash view.
        case only

        /// The live sessions and the trashed sessions.
        case include

        /// The `_meta.sah` member name of the filter.
        public static let metaKey = "trash"

        /// Reads the filter from `_meta.sah.trash` of a `ListSessionsRequest`.
        ///
        /// - Parameter meta: The `_meta` value of the request, or `nil`.
        /// - Returns: The filter, or ``exclude`` when the member is absent or
        ///   JSON `null`.
        /// - Throws: An invalid-params ``RequestError`` with the value in
        ///   `data.trash` when the member is a value that is not a filter. An
        ///   agent lets the error go out of its handler, so the client gets
        ///   `-32602`.
        public static func extract(from meta: JSONValue?) throws(RequestError) -> TrashFilter {
            guard let value = SAH.payload(JSONValue.self, inSAHObjectOf: meta, member: metaKey), value != .null else {
                return .exclude
            }
            guard case .string(let text) = value, let filter = TrashFilter(rawValue: text) else {
                throw RequestError(
                    code: .invalidParams,
                    message: RequestError.invalidParams.message,
                    data: .object([metaKey: value])
                )
            }
            return filter
        }

        /// Writes this filter into `_meta.sah.trash` of a `_meta` value.
        ///
        /// The function keeps every other member of `_meta` and of
        /// `_meta.sah`. When `meta` or `_meta.sah` is a value that is not an
        /// object, the function returns `meta` unchanged.
        ///
        /// - Parameter meta: The `_meta` value to write into, or `nil`.
        /// - Returns: The `_meta` value to send.
        /// - Throws: `EncodingError` when the filter cannot be encoded.
        public func inject(into meta: JSONValue?) throws -> JSONValue {
            try SAH.inject(self, intoSAHObjectOf: meta, member: Self.metaKey)
        }
    }
}

// MARK: - Serving the Trash (agent side)

extension ExtensionHandlers {
    /// Registers the handlers of the three methods of the SAH session Trash
    /// (``SAH/Trash``): `_sah/session/trash`, `_sah/session/putBack` and
    /// `_sah/session/emptyTrash`.
    ///
    /// An agent that registers them also advertises the Trash with
    /// `_meta.sah.trash = true` in its `initialize` response
    /// (``SAH/InitializeMeta/trash``). A handler throws a ``RequestError``
    /// or a ``RequestErrorConvertible``, for example
    /// ``SAH/Trash/EmptyTrashError``, to answer with that error.
    ///
    /// - Parameters:
    ///   - trash: Moves a session to the Trash.
    ///   - putBack: Moves a session from the Trash back to the live sessions.
    ///   - emptyTrash: Deletes trashed sessions for ever.
    public mutating func registerTrash(
        trash: @escaping @Sendable (SAH.Trash.TrashRequest) async throws -> SAH.Trash.TrashResponse,
        putBack: @escaping @Sendable (SAH.Trash.PutBackRequest) async throws -> SAH.Trash.PutBackResponse,
        emptyTrash: @escaping @Sendable (SAH.Trash.EmptyTrashRequest) async throws -> SAH.Trash.EmptyTrashResponse
    ) {
        registerMethod(SAH.Trash.Method.trash, params: SAH.Trash.TrashRequest.self, handler: trash)
        registerMethod(SAH.Trash.Method.putBack, params: SAH.Trash.PutBackRequest.self, handler: putBack)
        registerMethod(SAH.Trash.Method.emptyTrash, params: SAH.Trash.EmptyTrashRequest.self, handler: emptyTrash)
    }
}

// MARK: - Calling the Trash (client side)

extension ClientSideConnection {
    /// Moves a session to the Trash of the agent: `_sah/session/trash`.
    ///
    /// Send it only when the agent advertises the Trash
    /// (``SAH/InitializeMeta/trash``). An agent with no Trash answers
    /// method-not-found.
    ///
    /// - Parameter params: The trash request.
    /// - Returns: The trash response.
    /// - Throws: `RequestError` on a peer error, `ConnectionError` on
    ///   disconnect, or a decode failure on a malformed result.
    public func trashSession(_ params: SAH.Trash.TrashRequest) async throws -> SAH.Trash.TrashResponse {
        try await callExtensionMethod(SAH.Trash.Method.trash, params, returning: SAH.Trash.TrashResponse.self)
    }

    /// Moves a session from the Trash of the agent back to the live
    /// sessions: `_sah/session/putBack`.
    ///
    /// Send it only when the agent advertises the Trash
    /// (``SAH/InitializeMeta/trash``).
    ///
    /// - Parameter params: The put back request.
    /// - Returns: The put back response.
    /// - Throws: `RequestError` on a peer error, `ConnectionError` on
    ///   disconnect, or a decode failure on a malformed result.
    public func putBackSession(_ params: SAH.Trash.PutBackRequest) async throws -> SAH.Trash.PutBackResponse {
        try await callExtensionMethod(SAH.Trash.Method.putBack, params, returning: SAH.Trash.PutBackResponse.self)
    }

    /// Deletes trashed sessions of the agent for ever:
    /// `_sah/session/emptyTrash`.
    ///
    /// Send it only when the agent advertises the Trash
    /// (``SAH/InitializeMeta/trash``). The agent refuses the whole call with
    /// a `RequestError` that ``SAH/Trash/EmptyTrashError/init(_:)`` reads.
    ///
    /// - Parameter params: The empty trash request.
    /// - Returns: The empty trash response.
    /// - Throws: `RequestError` on a peer error, `ConnectionError` on
    ///   disconnect, or a decode failure on a malformed result.
    public func emptyTrash(_ params: SAH.Trash.EmptyTrashRequest) async throws -> SAH.Trash.EmptyTrashResponse {
        try await callExtensionMethod(SAH.Trash.Method.emptyTrash, params, returning: SAH.Trash.EmptyTrashResponse.self)
    }
}
