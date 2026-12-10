extension SAH {
    /// The wire types of the SAH GraphQL tunnel.
    ///
    /// The tunnel carries GraphQL over ACP to the one endpoint of the server. The
    /// client sends a GraphQL document as text, with its variables as JSON, and
    /// gets the result as JSON. The server runs the GraphQL engine. These types do
    /// not parse GraphQL.
    ///
    /// The host has one endpoint, ``oneEndpointName`` (`sah`), with one
    /// composed schema. Each root field of that schema is a ``Group`` with its
    /// own scope. Each ``ExecuteRequest`` and each ``SubscribeRequest`` runs on
    /// that one endpoint.
    ///
    /// | Method | Direction | Params | Result |
    /// |---|---|---|---|
    /// | `_sah/graphql/execute` | client to server, request | ``ExecuteRequest`` | ``ExecutionResult`` |
    /// | `_sah/graphql/subscribe` | client to server, request | ``SubscribeRequest`` | ``SubscribeResponse`` |
    /// | `_sah/graphql/unsubscribe` | client to server, notification | ``UnsubscribeNotification`` | — |
    /// | `_sah/graphql/endpoints` | client to server, request | ``EndpointsRequest`` | ``EndpointsResponse`` |
    /// | `_sah/graphql/next` | server to client, notification | ``NextNotification`` | — |
    /// | `_sah/graphql/error` | server to client, notification | ``ErrorNotification`` | — |
    /// | `_sah/graphql/complete` | server to client, notification | ``CompleteNotification`` | — |
    ///
    /// A subscription follows the `graphql-transport-ws` protocol. `subscribe`
    /// starts it with an id that the client makes. Then the server sends zero or
    /// more `next` messages, and one `error` or one `complete` message ends it. The
    /// client sends `unsubscribe` to stop it before the end. A subscription id is
    /// unique for each connection.
    public enum GraphQL {
        /// `sah`: the name of the one endpoint of the host.
        ///
        /// The schema of this endpoint is the one composed schema, and its
        /// ``Endpoint/groups`` give the scope of each root field. The host
        /// lists this one entry in ``EndpointsResponse/endpoints`` and in
        /// ``SAH/InitializeMeta/graphql``.
        public static let oneEndpointName = "sah"

        /// The method names of the tunnel.
        public enum Method {
            /// `_sah/graphql/execute`: a request that runs a query or a
            /// mutation.
            public static let execute = "_sah/graphql/execute"

            /// `_sah/graphql/subscribe`: a request that starts a subscription.
            public static let subscribe = "_sah/graphql/subscribe"

            /// `_sah/graphql/unsubscribe`: a notification from the client that
            /// stops a subscription.
            public static let unsubscribe = "_sah/graphql/unsubscribe"

            /// `_sah/graphql/endpoints`: a request that lists the endpoints.
            public static let endpoints = "_sah/graphql/endpoints"

            /// `_sah/graphql/next`: a notification from the server with the
            /// next result of a subscription.
            public static let next = "_sah/graphql/next"

            /// `_sah/graphql/error`: a notification from the server that ends a
            /// subscription with errors.
            public static let error = "_sah/graphql/error"

            /// `_sah/graphql/complete`: a notification from the server that
            /// ends a subscription with no error.
            public static let complete = "_sah/graphql/complete"
        }
    }
}

// MARK: - Endpoints

extension SAH.GraphQL {
    /// The scope of a group: what selects the data of a call.
    ///
    /// The value is open. A peer can send a scope that this library does not
    /// know, and the value decodes with its raw text.
    public struct Scope: WireRawValueCodable, Hashable, Sendable {
        /// The scope name as it crosses the wire.
        public let rawValue: String

        /// Makes a scope from its wire name.
        ///
        /// - Parameter rawValue: The scope name.
        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        /// The group has one instance for the server. The `sessionId` of a
        /// call does not select its data.
        public static let server = Scope(rawValue: "server")

        /// The group has one instance for each session folder. The
        /// `sessionId` of a call selects the folder.
        public static let sessionFolder = Scope(rawValue: "sessionFolder")
    }

    /// One group of the composed schema of an endpoint: one root field and
    /// its scope.
    ///
    /// On the wire:
    /// `{"name": "skills", "scope": "sessionFolder", "owner": "FoundationModelsSkills", "version": "3"}`.
    public struct Group: Codable, Hashable, Sendable {
        /// The root field of the group, for example `skills`.
        ///
        /// The name must not contain `,` or `:`. These characters separate
        /// the parts of ``Endpoint/version``. A GraphQL name can never contain
        /// them, so a valid root field name obeys this rule.
        public var name: String

        /// The scope of the group. A call to a group with the scope
        /// ``Scope/sessionFolder`` must have a `sessionId`.
        public var scope: Scope

        /// The Swift package name of the owner of the group, for example
        /// `FoundationModelsSkills`.
        ///
        /// The value is for the doctor and the logs only. A client must not
        /// change its behavior because of this value.
        public var owner: String

        /// The version of the schema of the group, for example `3`. The value
        /// is opaque text.
        ///
        /// The version must not contain `,` or `:`. These characters separate
        /// the parts of ``Endpoint/version``, and a version with them makes
        /// that text ambiguous. The decode does not check this rule.
        public var version: String

        /// Makes a group entry.
        ///
        /// - Parameters:
        ///   - name: The root field of the group.
        ///   - scope: The scope of the group.
        ///   - owner: The Swift package name of the owner.
        ///   - version: The version of the schema of the group.
        public init(name: String, scope: Scope, owner: String, version: String) {
            self.name = name
            self.scope = scope
            self.owner = owner
            self.version = version
        }
    }

    /// The GraphQL endpoint of the server, with its composed schema and its
    /// groups.
    ///
    /// On the wire:
    /// `{"name": "sah", "version": "kanban:2", "schema": "type Query { kanban: Kanban }", "groups": [...]}`.
    public struct Endpoint: Codable, Hashable, Sendable {
        /// The name of the endpoint: ``GraphQL/oneEndpointName`` (`sah`).
        public var name: String

        /// The version of the composed schema of the endpoint. The value is
        /// opaque text.
        ///
        /// The version is made from the version of each group. The groups
        /// are sorted by ``Group/name``, then by ``Group/version`` for
        /// groups with the same name. Each
        /// part is `<name>:<version>`, and `,` joins the parts. For example:
        /// `agents:3,kanban:2,profiles:1`. A group name or a group version
        /// must not contain `,` or `:`.
        ///
        /// The host makes this text with
        /// `GraphQLCatalogGroup.composedVersion(of:)` of the package
        /// FoundationModelsExtras. This package does not make or parse the
        /// text: the value is plain text on the wire. A client that compares
        /// the full text sees each change of a group. A client that needs the
        /// version of one group reads ``Group/version``.
        public var version: String

        /// The SDL text of the one composed schema.
        public var schema: String

        /// The groups of the composed schema: one for each root field, each
        /// with its scope.
        ///
        /// The host gives one or more groups, in ascending order of
        /// ``Group/name``. This type does not sort them, and the decode does
        /// not check this rule.
        public var groups: [Group]

        /// Makes an endpoint entry.
        ///
        /// - Parameters:
        ///   - name: The name of the endpoint, ``GraphQL/oneEndpointName``.
        ///   - version: The version of its composed schema.
        ///   - schema: The SDL text of the composed schema.
        ///   - groups: The groups of the schema, in ascending order of
        ///     ``Group/name``.
        public init(name: String, version: String, schema: String, groups: [Group]) {
            self.name = name
            self.version = version
            self.schema = schema
            self.groups = groups
        }
    }

    /// The params of `_sah/graphql/endpoints`.
    public struct EndpointsRequest: Codable, Hashable, Sendable {
        /// The ACP `_meta` value, or `nil`.
        public var meta: JSONValue?

        /// Makes the params.
        ///
        /// - Parameter meta: The ACP `_meta` value, or `nil`.
        public init(meta: JSONValue? = nil) {
            self.meta = meta
        }

        private enum CodingKeys: String, CodingKey {
            case meta = "_meta"
        }
    }

    /// The result of `_sah/graphql/endpoints`.
    public struct EndpointsResponse: Codable, Hashable, Sendable {
        /// The endpoints of the server, each with its schema. The host lists
        /// its one endpoint, ``GraphQL/oneEndpointName``.
        public var endpoints: [Endpoint]

        /// The ACP `_meta` value, or `nil`.
        public var meta: JSONValue?

        /// Makes the result.
        ///
        /// - Parameters:
        ///   - endpoints: The endpoints of the server.
        ///   - meta: The ACP `_meta` value, or `nil`.
        public init(endpoints: [Endpoint], meta: JSONValue? = nil) {
            self.endpoints = endpoints
            self.meta = meta
        }

        private enum CodingKeys: String, CodingKey {
            case endpoints
            case meta = "_meta"
        }
    }
}

// MARK: - Operations

extension SAH.GraphQL {
    /// The id of one subscription. The client makes it, and it is unique for
    /// each connection.
    public struct SubscriptionId: WireRawValueCodable, Hashable, Sendable {
        /// The opaque id text as it crosses the wire.
        public let rawValue: String

        /// Makes a subscription id from its wire text.
        ///
        /// - Parameter rawValue: The opaque id text.
        public init(rawValue: String) {
            self.rawValue = rawValue
        }
    }

    /// The params of `_sah/graphql/execute`: one query or mutation.
    ///
    /// The operation runs on the one endpoint of the host,
    /// ``GraphQL/oneEndpointName``.
    public struct ExecuteRequest: Codable, Hashable, Sendable {
        /// The session of the call, or `nil`.
        ///
        /// For a ``Group`` with the scope ``Scope/sessionFolder``, the
        /// session selects the folder. A call with no session reaches only
        /// the server-scope groups. A field of a session-scope group in such
        /// a call is refused with the error code `SESSION_REQUIRED`; its
        /// correction names the session that the call needs.
        public var sessionId: SessionId?

        /// The GraphQL document, as text.
        public var query: String

        /// The values of the variables of the document, as a JSON object, or
        /// `nil`.
        public var variables: JSONValue?

        /// The name of the operation to run, when the document has more than
        /// one, or `nil`.
        public var operationName: String?

        /// The GraphQL `extensions` of the request, as JSON, or `nil`.
        public var extensions: JSONValue?

        /// The ACP `_meta` value, or `nil`.
        public var meta: JSONValue?

        /// Makes the params.
        ///
        /// - Parameters:
        ///   - sessionId: The session of the call, or `nil`.
        ///   - query: The GraphQL document.
        ///   - variables: The values of the variables, or `nil`.
        ///   - operationName: The name of the operation, or `nil`.
        ///   - extensions: The GraphQL `extensions`, or `nil`.
        ///   - meta: The ACP `_meta` value, or `nil`.
        public init(
            sessionId: SessionId? = nil,
            query: String,
            variables: JSONValue? = nil,
            operationName: String? = nil,
            extensions: JSONValue? = nil,
            meta: JSONValue? = nil
        ) {
            self.sessionId = sessionId
            self.query = query
            self.variables = variables
            self.operationName = operationName
            self.extensions = extensions
            self.meta = meta
        }

        private enum CodingKeys: String, CodingKey {
            case sessionId
            case query
            case variables
            case operationName
            case extensions
            case meta = "_meta"
        }
    }

    /// The result of one GraphQL operation: the result of
    /// `_sah/graphql/execute`, and the payload of `_sah/graphql/next`.
    ///
    /// This is the GraphQL `ExecutionResult` shape. The data, the errors and
    /// the extensions stay JSON.
    public struct ExecutionResult: Codable, Hashable, Sendable {
        /// The `data` of the result, or `nil` when the result has none.
        public var data: JSONValue?

        /// The GraphQL errors, each as a JSON object, or `nil` when there are
        /// none.
        public var errors: [JSONValue]?

        /// The GraphQL `extensions` of the result, or `nil`.
        public var extensions: JSONValue?

        /// Makes a result.
        ///
        /// - Parameters:
        ///   - data: The `data` of the result, or `nil`.
        ///   - errors: The GraphQL errors, or `nil`.
        ///   - extensions: The GraphQL `extensions`, or `nil`.
        public init(data: JSONValue? = nil, errors: [JSONValue]? = nil, extensions: JSONValue? = nil) {
            self.data = data
            self.errors = errors
            self.extensions = extensions
        }
    }

    /// The params of `_sah/graphql/subscribe`: the input of an execute, and a
    /// subscription id.
    ///
    /// The subscription runs on the one endpoint of the host,
    /// ``GraphQL/oneEndpointName``.
    public struct SubscribeRequest: Codable, Hashable, Sendable {
        /// The id of the new subscription.
        public var subscriptionId: SubscriptionId

        /// The session of the call, or `nil`.
        ///
        /// For a ``Group`` with the scope ``Scope/sessionFolder``, the
        /// session selects the folder. A call with no session reaches only
        /// the server-scope groups. A field of a session-scope group in such
        /// a call is refused with the error code `SESSION_REQUIRED`; its
        /// correction names the session that the call needs.
        public var sessionId: SessionId?

        /// The GraphQL document, as text.
        public var query: String

        /// The values of the variables of the document, as a JSON object, or
        /// `nil`.
        public var variables: JSONValue?

        /// The name of the operation to run, when the document has more than
        /// one, or `nil`.
        public var operationName: String?

        /// The GraphQL `extensions` of the request, as JSON, or `nil`.
        public var extensions: JSONValue?

        /// The ACP `_meta` value, or `nil`.
        public var meta: JSONValue?

        /// Makes the params.
        ///
        /// - Parameters:
        ///   - subscriptionId: The id of the new subscription.
        ///   - sessionId: The session of the call, or `nil`.
        ///   - query: The GraphQL document.
        ///   - variables: The values of the variables, or `nil`.
        ///   - operationName: The name of the operation, or `nil`.
        ///   - extensions: The GraphQL `extensions`, or `nil`.
        ///   - meta: The ACP `_meta` value, or `nil`.
        public init(
            subscriptionId: SubscriptionId,
            sessionId: SessionId? = nil,
            query: String,
            variables: JSONValue? = nil,
            operationName: String? = nil,
            extensions: JSONValue? = nil,
            meta: JSONValue? = nil
        ) {
            self.subscriptionId = subscriptionId
            self.sessionId = sessionId
            self.query = query
            self.variables = variables
            self.operationName = operationName
            self.extensions = extensions
            self.meta = meta
        }

        private enum CodingKeys: String, CodingKey {
            case subscriptionId
            case sessionId
            case query
            case variables
            case operationName
            case extensions
            case meta = "_meta"
        }
    }

    /// The result of `_sah/graphql/subscribe`.
    ///
    /// The result tells that the server started the subscription. The results
    /// of the subscription come in `_sah/graphql/next`.
    public struct SubscribeResponse: Codable, Hashable, Sendable {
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

    /// The params of `_sah/graphql/unsubscribe`: the client stops a
    /// subscription.
    public struct UnsubscribeNotification: Codable, Hashable, Sendable {
        /// The id of the subscription to stop.
        public var subscriptionId: SubscriptionId

        /// The ACP `_meta` value, or `nil`.
        public var meta: JSONValue?

        /// Makes the params.
        ///
        /// - Parameters:
        ///   - subscriptionId: The id of the subscription to stop.
        ///   - meta: The ACP `_meta` value, or `nil`.
        public init(subscriptionId: SubscriptionId, meta: JSONValue? = nil) {
            self.subscriptionId = subscriptionId
            self.meta = meta
        }

        private enum CodingKeys: String, CodingKey {
            case subscriptionId
            case meta = "_meta"
        }
    }

    /// The params of `_sah/graphql/next`: the next result of a subscription.
    public struct NextNotification: Codable, Hashable, Sendable {
        /// The id of the subscription.
        public var subscriptionId: SubscriptionId

        /// The next result.
        public var payload: ExecutionResult

        /// The ACP `_meta` value, or `nil`.
        public var meta: JSONValue?

        /// Makes the params.
        ///
        /// - Parameters:
        ///   - subscriptionId: The id of the subscription.
        ///   - payload: The next result.
        ///   - meta: The ACP `_meta` value, or `nil`.
        public init(subscriptionId: SubscriptionId, payload: ExecutionResult, meta: JSONValue? = nil) {
            self.subscriptionId = subscriptionId
            self.payload = payload
            self.meta = meta
        }

        private enum CodingKeys: String, CodingKey {
            case subscriptionId
            case payload
            case meta = "_meta"
        }
    }

    /// The params of `_sah/graphql/error`: the subscription ends with errors.
    ///
    /// The server sends no other message for the subscription after this one.
    public struct ErrorNotification: Codable, Hashable, Sendable {
        /// The id of the subscription.
        public var subscriptionId: SubscriptionId

        /// The GraphQL errors, each as a JSON object.
        public var payload: [JSONValue]

        /// The ACP `_meta` value, or `nil`.
        public var meta: JSONValue?

        /// Makes the params.
        ///
        /// - Parameters:
        ///   - subscriptionId: The id of the subscription.
        ///   - payload: The GraphQL errors.
        ///   - meta: The ACP `_meta` value, or `nil`.
        public init(subscriptionId: SubscriptionId, payload: [JSONValue], meta: JSONValue? = nil) {
            self.subscriptionId = subscriptionId
            self.payload = payload
            self.meta = meta
        }

        private enum CodingKeys: String, CodingKey {
            case subscriptionId
            case payload
            case meta = "_meta"
        }
    }

    /// The params of `_sah/graphql/complete`: the subscription ends with no
    /// error.
    ///
    /// The server sends no other message for the subscription after this one.
    public struct CompleteNotification: Codable, Hashable, Sendable {
        /// The id of the subscription.
        public var subscriptionId: SubscriptionId

        /// The ACP `_meta` value, or `nil`.
        public var meta: JSONValue?

        /// Makes the params.
        ///
        /// - Parameters:
        ///   - subscriptionId: The id of the subscription.
        ///   - meta: The ACP `_meta` value, or `nil`.
        public init(subscriptionId: SubscriptionId, meta: JSONValue? = nil) {
            self.subscriptionId = subscriptionId
            self.meta = meta
        }

        private enum CodingKeys: String, CodingKey {
            case subscriptionId
            case meta = "_meta"
        }
    }
}
