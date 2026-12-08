import Foundation
import Testing

@testable import FoundationModelsACP

/// The `_meta` member that the Trash handlers of this suite write into each
/// result: the method that served the call and the ids that it got.
private let servedKey = "served"

/// Gives the `_meta` of a result that tells what a handler got.
///
/// - Parameters:
///   - method: The method that served the call.
///   - sessionIds: The session ids that the call named.
/// - Returns: The `_meta` value.
private func servedMeta(_ method: String, _ sessionIds: [SessionId]) -> JSONValue {
    .object([servedKey: .object(["method": .string(method), "sessionIds": .array(sessionIds.map { .string($0.rawValue) })])])
}

/// The session that the empty trash handler of this suite refuses with
/// NOT_TRASHED.
private let liveAgainSessionId = SessionId(rawValue: "put-back")

/// Handlers that serve the three Trash methods. Each one answers with the
/// method and the ids that it got in the `_meta` of its result. The empty
/// trash handler throws the typed ``SAH/Trash/EmptyTrashError`` for
/// ``liveAgainSessionId``.
private func trashHandlers() -> ExtensionHandlers {
    var handlers = ExtensionHandlers()
    handlers.registerTrash(
        trash: { SAH.Trash.TrashResponse(meta: servedMeta(SAH.Trash.Method.trash, [$0.sessionId])) },
        putBack: { SAH.Trash.PutBackResponse(meta: servedMeta(SAH.Trash.Method.putBack, [$0.sessionId])) },
        emptyTrash: { request in
            if request.sessionIds?.contains(liveAgainSessionId) == true {
                throw SAH.Trash.EmptyTrashError.notTrashed(sessionIds: [liveAgainSessionId])
            }
            return SAH.Trash.EmptyTrashResponse(meta: servedMeta(SAH.Trash.Method.emptyTrash, request.sessionIds ?? []))
        }
    )
    return handlers
}

/// An `_sah/session/*` call goes from a client-side connection to the
/// handler of an agent-side connection, and its result or its error comes
/// back.
@Suite struct SAHTrashConnectionTests {
    /// A session to trash, to put back, or to delete.
    private let sessionId = SessionId(rawValue: "s-1")

    @Test func aTrashCallReachesTheTrashHandlerOfTheAgent() async throws {
        let peers = await ExtensionPeers.connect(agentHandlers: trashHandlers())
        defer { await peers.close() }

        let response = try await peers.client.trashSession(SAH.Trash.TrashRequest(sessionId: sessionId))

        #expect(response.meta == servedMeta(SAH.Trash.Method.trash, [sessionId]))
    }

    @Test func aPutBackCallReachesThePutBackHandlerOfTheAgent() async throws {
        let peers = await ExtensionPeers.connect(agentHandlers: trashHandlers())
        defer { await peers.close() }

        let response = try await peers.client.putBackSession(SAH.Trash.PutBackRequest(sessionId: sessionId))

        #expect(response.meta == servedMeta(SAH.Trash.Method.putBack, [sessionId]))
    }

    @Test func anEmptyTrashCallReachesTheEmptyTrashHandlerOfTheAgent() async throws {
        let peers = await ExtensionPeers.connect(agentHandlers: trashHandlers())
        defer { await peers.close() }

        let response = try await peers.client.emptyTrash(SAH.Trash.EmptyTrashRequest(sessionIds: [sessionId]))

        #expect(response.meta == servedMeta(SAH.Trash.Method.emptyTrash, [sessionId]))
    }

    @Test func aTypedEmptyTrashErrorOfTheAgentReadsBackOnTheClient() async throws {
        let peers = await ExtensionPeers.connect(agentHandlers: trashHandlers())
        defer { await peers.close() }

        let error = await #expect(throws: RequestError.self) {
            try await peers.client.emptyTrash(SAH.Trash.EmptyTrashRequest(sessionIds: [liveAgainSessionId]))
        }

        #expect(error.flatMap(SAH.Trash.EmptyTrashError.init) == .notTrashed(sessionIds: [liveAgainSessionId]))
    }
}
