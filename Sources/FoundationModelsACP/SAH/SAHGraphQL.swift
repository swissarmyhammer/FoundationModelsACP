extension SAH {
    /// The wire types of the SAH GraphQL tunnel.
    ///
    /// The tunnel carries GraphQL over ACP to named endpoints of the server. The
    /// client sends a GraphQL document as text, with its variables as JSON, and
    /// gets the result as JSON. The server runs the GraphQL engine. These types do
    /// not parse GraphQL.
    ///
    /// The host can have one endpoint, ``oneEndpointName`` (`sah`), with one composed schema. Each
    /// root field of that schema is a ``Group`` with its own scope. An
    /// ``ExecuteRequest`` or a ``SubscribeRequest`` with no `endpoint` runs on
    /// that one endpoint. An old host has many endpoints, each with one scope.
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
        /// ``Endpoint/groups`` give the scope of each root field.
        ///
        /// An agent must not list the endpoint `sah` before each client of the
        /// agent uses a version of this package that decodes `groups`. An old
        /// client requires `scope` in each entry, and an entry with no scope
        /// makes it lose all the endpoints of the list.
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
    /// The scope of an endpoint: what selects the data of a call.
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

        /// The endpoint has one instance for the server. The `sessionId` of a
        /// call does not select its data.
        public static let server = Scope(rawValue: "server")

        /// The endpoint has one instance for each session folder. The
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
        /// The name must not contain `,` or `:`. See
        /// ``isValidVersionPart(_:)``.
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
        /// that text ambiguous. See ``isValidVersionPart(_:)``.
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

        /// Tells if a text can be a part of the version text of an endpoint
        /// with groups.
        ///
        /// A ``name`` and a ``version`` of a group must obey this rule. The
        /// decode does not check it. An empty text is a valid version part. A
        /// GraphQL name can never contain `,` or `:`, so a valid root field
        /// name always obeys the rule.
        ///
        /// - Parameter text: A group name or a group version.
        /// - Returns: `true` when the text contains no `,` and no `:`.
        public static func isValidVersionPart(_ text: String) -> Bool {
            !text.contains(",") && !text.contains(":")
        }
    }

    /// One named GraphQL endpoint of the server.
    ///
    /// An endpoint has one of two forms:
    /// - An endpoint with one scope: ``scope`` is set, and ``groups`` is
    ///   `nil`. An old host sends only this form.
    /// - An endpoint with groups: ``groups`` is set, and ``scope`` is `nil`.
    ///   The one endpoint of the host, `sah`, has this form.
    ///
    /// An entry must have exactly one of the two forms. The decode does not
    /// check this rule, because a decode error drops the full list of
    /// endpoints. A client reads ``form`` to find the form of an entry.
    ///
    /// A `nil` value is not on the wire: the key is absent.
    public struct Endpoint: Codable, Hashable, Sendable {
        /// The form of an endpoint entry.
        public enum Form: Hashable, Sendable {
            /// An endpoint with one scope: the entry has a scope and no
            /// groups.
            case scoped(Scope)

            /// An endpoint with groups: the entry has one or more groups and
            /// no scope.
            case grouped([Group])

            /// The entry has a scope and groups, it has neither, or it has an
            /// empty list of groups.
            ///
            /// An empty list of groups gives an endpoint with no root fields.
            /// An old client reads an entry with a scope and groups as an
            /// endpoint with one scope. A host must not send it. A client
            /// leaves out an entry with this form, and logs it.
            case invalid
        }

        /// The name of the endpoint, for example `kanban`, or `sah` for the
        /// one endpoint. A call names the endpoint with it.
        public var name: String

        /// The version of the schema of the endpoint, for example `1`. The
        /// value is opaque text.
        ///
        /// For an endpoint with ``groups``, the version is made from the
        /// version of each group. The parts are sorted by group name, each
        /// part is `<name>:<version>`, and `,` joins the parts. For example:
        /// `agents:3,kanban:2,profiles:1`. A group name or a group version
        /// must not contain `,` or `:`. A client that compares the full text
        /// sees each change of a group. A client that needs the version of
        /// one group reads ``Group/version``.
        /// ``composedVersion(of:)`` makes this text.
        public var version: String

        /// The scope of the endpoint, or `nil` for an endpoint with
        /// ``groups``.
        public var scope: Scope?

        /// The SDL text of the schema. For the one endpoint, this is the SDL
        /// of the one composed schema.
        public var schema: String

        /// The groups of the composed schema, or `nil` for an endpoint with
        /// one ``scope``.
        ///
        /// The host gives the groups in ascending order of ``Group/name``.
        /// This type does not sort them.
        ///
        /// An agent must not list the endpoint `sah` before each client of the
        /// agent uses a version of this package that decodes `groups`. An old
        /// client requires `scope` in each entry, and an entry with no scope
        /// makes it lose all the endpoints of the list.
        public var groups: [Group]?

        /// The form of the entry, from ``scope`` and ``groups``.
        ///
        /// An entry with an empty list of groups and no scope has the form
        /// ``Form/invalid``. A client leaves out an entry with the form ``Form/invalid``, and
        /// logs it.
        public var form: Form {
            switch (scope, groups) {
            case (let scope?, nil):
                .scoped(scope)
            case (nil, let groups?) where !groups.isEmpty:
                .grouped(groups)
            default:
                .invalid
            }
        }

        /// Makes an endpoint entry with one scope.
        ///
        /// - Parameters:
        ///   - name: The name of the endpoint.
        ///   - version: The version of its schema.
        ///   - scope: The scope of the endpoint.
        ///   - schema: The SDL text of the schema.
        public init(name: String, version: String, scope: Scope, schema: String) {
            self.name = name
            self.version = version
            self.scope = scope
            self.schema = schema
            self.groups = nil
        }

        /// Makes an endpoint entry with groups and no scope.
        ///
        /// - Parameters:
        ///   - name: The name of the endpoint, for example `sah`.
        ///   - version: The version of its schema.
        ///   - schema: The SDL text of the composed schema.
        ///   - groups: The groups of the schema, in ascending order of
        ///     ``Group/name``.
        public init(name: String, version: String, schema: String, groups: [Group]) {
            self.name = name
            self.version = version
            self.scope = nil
            self.schema = schema
            self.groups = groups
        }

        /// Makes the version text of an endpoint with groups.
        ///
        /// The function sorts the groups by ``Group/name``, then by
        /// ``Group/version`` for groups with the same name. It writes each
        /// group as `<name>:<version>`, and joins them with `,`. For no
        /// groups, the text is empty.
        ///
        /// Each name and each version must obey
        /// ``Group/isValidVersionPart(_:)``. A debug build stops on an
        /// assertion when a group does not obey the rule. A release build
        /// does not check the rule, and the text can then be ambiguous.
        /// Check each name and version of groups from the wire with
        /// ``Group/isValidVersionPart(_:)`` before you call this function.
        ///
        /// - Parameter groups: The groups of the endpoint, in any order.
        /// - Returns: The version text, for example `agents:3,kanban:2,profiles:1`.
        public static func composedVersion(of groups: [Group]) -> String {
            assert(
                groups.allSatisfy { Group.isValidVersionPart($0.name) && Group.isValidVersionPart($0.version) },
                "A group name or a group version contains ',' or ':'."
            )
            return groups
                .sorted { ($0.name, $0.version) < ($1.name, $1.version) }
                .map { "\($0.name):\($0.version)" }
                .joined(separator: ",")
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
        /// The endpoints of the server, each with its schema.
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
    public struct ExecuteRequest: Codable, Hashable, Sendable {
        /// The name of the endpoint that runs the operation, or `nil`.
        ///
        /// A `nil` value runs the document on the one endpoint of the host. A
        /// `nil` value is not on the wire: the key is absent. A JSON `null`
        /// decodes to `nil`, and it encodes again with no key.
        public var endpoint: String?

        /// The session of the call, or `nil`.
        ///
        /// For an endpoint or a ``Group`` with the scope
        /// ``Scope/sessionFolder``, the session selects the folder, and the
        /// server refuses a call with no session. An endpoint or a group with
        /// the scope ``Scope/server`` accepts a call with no session.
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
        ///   - endpoint: The name of the endpoint, or `nil` for the one
        ///     endpoint of the host.
        ///   - sessionId: The session of the call, or `nil`.
        ///   - query: The GraphQL document.
        ///   - variables: The values of the variables, or `nil`.
        ///   - operationName: The name of the operation, or `nil`.
        ///   - extensions: The GraphQL `extensions`, or `nil`.
        ///   - meta: The ACP `_meta` value, or `nil`.
        public init(
            endpoint: String? = nil,
            sessionId: SessionId? = nil,
            query: String,
            variables: JSONValue? = nil,
            operationName: String? = nil,
            extensions: JSONValue? = nil,
            meta: JSONValue? = nil
        ) {
            self.endpoint = endpoint
            self.sessionId = sessionId
            self.query = query
            self.variables = variables
            self.operationName = operationName
            self.extensions = extensions
            self.meta = meta
        }

        private enum CodingKeys: String, CodingKey {
            case endpoint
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
    public struct SubscribeRequest: Codable, Hashable, Sendable {
        /// The id of the new subscription.
        public var subscriptionId: SubscriptionId

        /// The name of the endpoint that runs the subscription, or `nil`.
        ///
        /// A `nil` value runs the document on the one endpoint of the host. A
        /// `nil` value is not on the wire: the key is absent. A JSON `null`
        /// decodes to `nil`, and it encodes again with no key.
        public var endpoint: String?

        /// The session of the call, or `nil`.
        ///
        /// For an endpoint or a ``Group`` with the scope
        /// ``Scope/sessionFolder``, the session selects the folder, and the
        /// server refuses a call with no session. An endpoint or a group with
        /// the scope ``Scope/server`` accepts a call with no session.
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
        ///   - endpoint: The name of the endpoint, or `nil` for the one
        ///     endpoint of the host.
        ///   - sessionId: The session of the call, or `nil`.
        ///   - query: The GraphQL document.
        ///   - variables: The values of the variables, or `nil`.
        ///   - operationName: The name of the operation, or `nil`.
        ///   - extensions: The GraphQL `extensions`, or `nil`.
        ///   - meta: The ACP `_meta` value, or `nil`.
        public init(
            subscriptionId: SubscriptionId,
            endpoint: String? = nil,
            sessionId: SessionId? = nil,
            query: String,
            variables: JSONValue? = nil,
            operationName: String? = nil,
            extensions: JSONValue? = nil,
            meta: JSONValue? = nil
        ) {
            self.subscriptionId = subscriptionId
            self.endpoint = endpoint
            self.sessionId = sessionId
            self.query = query
            self.variables = variables
            self.operationName = operationName
            self.extensions = extensions
            self.meta = meta
        }

        private enum CodingKeys: String, CodingKey {
            case subscriptionId
            case endpoint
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
