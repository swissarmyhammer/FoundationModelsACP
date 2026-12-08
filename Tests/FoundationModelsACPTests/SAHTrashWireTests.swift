import Foundation
import Testing

@testable import FoundationModelsACP

/// The fixtures of the session Trash wire tests.
private enum TrashFixtures {
    /// The session that the requests name.
    static let sessionId = SessionId(rawValue: "s-1")

    /// A second session, for the lists of ids.
    static let otherSessionId = SessionId(rawValue: "s-2")

    /// The time of a move to the Trash, as ISO 8601 text with milliseconds.
    static let trashedAtText = "2026-12-07T10:15:30.250Z"

    /// The time of ``trashedAtText``.
    static let trashedAt = Date(timeIntervalSince1970: 1_796_638_530.25)

    /// The most difference, in seconds, between a parsed time and its
    /// expected value. A `Date` holds its time as a binary floating-point
    /// number, so a fraction of a second is not exact.
    static let timeTolerance = 0.000_01
}

/// The wire of the session Trash of SAH: the `_sah/session/*` messages, the
/// capability in `_meta.sah.trash` of `initialize`, the time of a trashed
/// session in `_meta.sah.trashed`, the filter of `session/list` in
/// `_meta.sah.trash`, and the errors of `_sah/session/emptyTrash`.
@Suite("SAH session Trash wire types")
struct SAHTrashWireTests {
    // MARK: - Method names

    @Test("the Trash method names are the _sah/session/* names")
    func methodNames() {
        #expect(
            [SAH.Trash.Method.trash, SAH.Trash.Method.putBack, SAH.Trash.Method.emptyTrash]
                == ["_sah/session/trash", "_sah/session/putBack", "_sah/session/emptyTrash"]
        )
    }

    // MARK: - Requests and responses

    @Test("the trash params name the session and keep _meta")
    func trashRequest() throws {
        let request = try WireRoundTrip.expectLossless(
            SAH.Trash.TrashRequest.self, #"{"sessionId": "s-1", "_meta": {"traceparent": "t"}}"#)
        #expect(request.sessionId == TrashFixtures.sessionId)
    }

    @Test("the trash params with no _meta encode no null")
    func trashRequestMinimal() throws {
        let encoded = try WireRoundTrip.encode(SAH.Trash.TrashRequest(sessionId: TrashFixtures.sessionId))
        #expect(encoded == (try WireRoundTrip.parse(#"{"sessionId": "s-1"}"#)))
    }

    @Test("the put back params name the session and keep _meta")
    func putBackRequest() throws {
        let request = try WireRoundTrip.expectLossless(
            SAH.Trash.PutBackRequest.self, #"{"sessionId": "s-1", "_meta": {"a": 1}}"#)
        #expect(request.sessionId == TrashFixtures.sessionId)
    }

    @Test("the empty trash params name the sessions to delete")
    func emptyTrashRequestWithIds() throws {
        let request = try WireRoundTrip.expectLossless(
            SAH.Trash.EmptyTrashRequest.self, #"{"sessionIds": ["s-1", "s-2"]}"#)
        #expect(request.sessionIds == [TrashFixtures.sessionId, TrashFixtures.otherSessionId])
    }

    @Test("the empty trash params with no ids encode no sessionIds member")
    func emptyTrashRequestWithNoIds() throws {
        #expect(try WireRoundTrip.encode(SAH.Trash.EmptyTrashRequest()) == WireRoundTrip.parse("{}"))
    }

    @Test("the empty trash params keep an empty id list apart from no list")
    func emptyTrashRequestWithEmptyIds() throws {
        let request = try WireRoundTrip.expectLossless(SAH.Trash.EmptyTrashRequest.self, #"{"sessionIds": []}"#)
        #expect(request.sessionIds == [])
    }

    @Test("the trash result is an empty object that keeps _meta", arguments: ["{}", #"{"_meta": {"a": 1}}"#])
    func trashResponse(json: String) throws {
        try WireRoundTrip.expectLossless(SAH.Trash.TrashResponse.self, json)
    }

    @Test("the put back result is an empty object that keeps _meta", arguments: ["{}", #"{"_meta": {"a": 1}}"#])
    func putBackResponse(json: String) throws {
        try WireRoundTrip.expectLossless(SAH.Trash.PutBackResponse.self, json)
    }

    @Test("the empty trash result is an empty object that keeps _meta", arguments: ["{}", #"{"_meta": {"a": 1}}"#])
    func emptyTrashResponse(json: String) throws {
        try WireRoundTrip.expectLossless(SAH.Trash.EmptyTrashResponse.self, json)
    }

    // MARK: - Capability

    @Test("initialize advertises the Trash in _meta.sah.trash")
    func capabilityAdvertised() throws {
        let meta = try WireRoundTrip.parse(#"{"sah": {"version": 1, "graphql": [], "trash": true}}"#)
        #expect(SAH.InitializeMeta.extract(from: meta)?.trash == true)
    }

    @Test("an initialize with _meta.sah.trash false advertises no Trash")
    func capabilityFalse() throws {
        let meta = try WireRoundTrip.parse(#"{"sah": {"version": 1, "graphql": [], "trash": false}}"#)
        #expect(SAH.InitializeMeta.extract(from: meta)?.trash == false)
    }

    @Test("a trash flag that is not a Boolean gives no flag and keeps the SAH object")
    func capabilityMalformed() throws {
        let meta = try WireRoundTrip.parse(#"{"sah": {"version": 1, "graphql": [], "trash": "yes"}}"#)
        let sah = SAH.InitializeMeta.extract(from: meta)
        #expect(sah == SAH.InitializeMeta(graphql: []))
    }

    @Test("an initialize with no _meta.sah.trash advertises no Trash")
    func capabilityAbsent() throws {
        let meta = try WireRoundTrip.parse(#"{"sah": {"version": 1, "graphql": []}}"#)
        #expect(SAH.InitializeMeta.extract(from: meta)?.trash == nil)
    }

    @Test("the SAH object with no Trash flag encodes no trash member")
    func capabilityNotEncodedWhenAbsent() throws {
        let sah = SAH.InitializeMeta(graphql: [])
        #expect(try sah.inject(into: nil) == WireRoundTrip.parse(#"{"sah": {"version": 1, "graphql": []}}"#))
    }

    @Test("the SAH object with the Trash flag encodes trash true")
    func capabilityEncoded() throws {
        let sah = SAH.InitializeMeta(graphql: [], trash: true)
        #expect(
            try sah.inject(into: nil)
                == WireRoundTrip.parse(#"{"sah": {"version": 1, "graphql": [], "trash": true}}"#))
    }

    // MARK: - Trashed

    @Test("a trashed session gives its trash time in _meta.sah.trashed.at")
    func trashedExtract() throws {
        let meta = try WireRoundTrip.parse(#"{"sah": {"trashed": {"at": "\#(TrashFixtures.trashedAtText)"}}}"#)
        #expect(SAH.Trashed.extract(from: meta)?.at == TrashFixtures.trashedAt)
    }

    @Test("a trash time with no fractional seconds is valid")
    func trashedExtractWholeSeconds() throws {
        let meta = try WireRoundTrip.parse(#"{"sah": {"trashed": {"at": "2026-12-07T10:15:30Z"}}}"#)
        #expect(SAH.Trashed.extract(from: meta)?.at == Date(timeIntervalSince1970: 1_796_638_530))
    }

    @Test(
        "a trash time with microseconds or a numeric UTC offset is valid",
        arguments: [
            ("2026-12-07T10:15:30.250123Z", 1_796_638_530.250123),
            ("2026-12-07T10:15:30+00:00", 1_796_638_530),
            ("2026-12-07T11:15:30.250+01:00", 1_796_638_530.25),
        ]
    )
    func trashedExtractOtherForms(text: String, seconds: Double) throws {
        let meta = try WireRoundTrip.parse(#"{"sah": {"trashed": {"at": "\#(text)"}}}"#)
        let at = try #require(SAH.Trashed.extract(from: meta)?.at)
        #expect(abs(at.timeIntervalSince1970 - seconds) < TrashFixtures.timeTolerance)
    }

    @Test("a listed session carries its trash time in _meta.sah.trashed")
    func trashedOnSessionInfo() throws {
        let info = try WireRoundTrip.decode(
            SessionInfo.self,
            from: #"{"sessionId": "s-1", "cwd": "/work", "_meta": {"sah": {"trashed": {"at": "\#(TrashFixtures.trashedAtText)"}}}}"#
        )
        #expect(SAH.Trashed.extract(from: info.meta)?.at == TrashFixtures.trashedAt)
    }

    @Test("a trash time that is not ISO 8601 text gives no payload")
    func trashedExtractInvalid() throws {
        let meta = try WireRoundTrip.parse(#"{"sah": {"trashed": {"at": "yesterday"}}}"#)
        #expect(SAH.Trashed.extract(from: meta) == nil)
    }

    @Test("a live session has no _meta.sah.trashed")
    func trashedAbsent() throws {
        #expect(SAH.Trashed.extract(from: try WireRoundTrip.parse(#"{"sah": {}}"#)) == nil)
    }

    @Test("the trash time goes under _meta.sah.trashed as ISO 8601 text and keeps the other members")
    func trashedInject() throws {
        let other = try WireRoundTrip.parse(#"{"traceparent": "t", "sah": {"agentRun": {"sessionId": "c"}}}"#)
        let meta = try SAH.Trashed(at: TrashFixtures.trashedAt).inject(into: other)
        let expected = try WireRoundTrip.parse(
            #"{"traceparent": "t", "sah": {"agentRun": {"sessionId": "c"}, "trashed": {"at": "\#(TrashFixtures.trashedAtText)"}}}"#
        )
        #expect(meta == expected)
    }

    // MARK: - List filter

    @Test("a list request with no _meta.sah.trash excludes the Trash")
    func filterDefault() throws {
        #expect(try SAH.TrashFilter.extract(from: nil) == .exclude)
    }

    @Test("the list filter reads each wire value", arguments: SAH.TrashFilter.allCases)
    func filterRoundTrip(filter: SAH.TrashFilter) throws {
        #expect(try SAH.TrashFilter.extract(from: try filter.inject(into: nil)) == filter)
    }

    @Test("the list filter goes under _meta.sah.trash as its wire name")
    func filterPlacement() throws {
        let meta = try SAH.TrashFilter.only.inject(into: nil)
        #expect(meta == (try WireRoundTrip.parse(#"{"sah": {"trash": "only"}}"#)))
    }

    @Test("the list filter wire values are exclude, only and include")
    func filterWireValues() {
        #expect(SAH.TrashFilter.allCases.map(\.rawValue) == ["exclude", "only", "include"])
    }

    @Test("a list filter of JSON null excludes the Trash")
    func filterNull() throws {
        let meta = try WireRoundTrip.parse(#"{"sah": {"trash": null}}"#)
        #expect(try SAH.TrashFilter.extract(from: meta) == .exclude)
    }

    @Test("a list request reads its filter from _meta.sah.trash")
    func filterOnListRequest() throws {
        let request = try WireRoundTrip.decode(
            ListSessionsRequest.self, from: #"{"cwd": "/work", "_meta": {"sah": {"trash": "include"}}}"#)
        #expect(try SAH.TrashFilter.extract(from: request.meta) == .include)
    }

    @Test(
        "a list filter that the agent does not know gives invalid params with the value in data.trash",
        arguments: [#""deleted""#, "1"]
    )
    func filterUnknown(value: String) throws {
        let meta = try WireRoundTrip.parse(#"{"sah": {"trash": \#(value)}}"#)
        let error = #expect(throws: RequestError.self) { try SAH.TrashFilter.extract(from: meta) }
        #expect(error == RequestError(code: .invalidParams, message: "Invalid params", data: .object(["trash": try WireRoundTrip.parse(value)])))
    }

    // MARK: - Errors

    @Test("NOT_TRASHED and LIVE_SESSION have their own codes in the server-error range")
    func errorCodes() {
        #expect(SAH.Trash.EmptyTrashError.notTrashedCode.wireValue == -32090)
        #expect(SAH.Trash.EmptyTrashError.liveSessionCode.wireValue == -32091)
    }

    @Test("a NOT_TRASHED error names its code and its sessions in data")
    func notTrashedWire() throws {
        let error = SAH.Trash.EmptyTrashError.notTrashed(sessionIds: [TrashFixtures.sessionId]).requestError
        #expect(
            try WireRoundTrip.encode(error)
                == WireRoundTrip.parse(
                    #"{"code": -32090, "message": "Not in the Trash", "data": {"code": "NOT_TRASHED", "sessionIds": ["s-1"]}}"#
                ))
    }

    @Test("a LIVE_SESSION error names its code and its sessions in data")
    func liveSessionWire() throws {
        let error = SAH.Trash.EmptyTrashError.liveSession(sessionIds: [TrashFixtures.otherSessionId]).requestError
        #expect(
            try WireRoundTrip.encode(error)
                == WireRoundTrip.parse(
                    #"{"code": -32091, "message": "A session is live", "data": {"code": "LIVE_SESSION", "sessionIds": ["s-2"]}}"#
                ))
    }

    @Test(
        "each empty trash error reads back from its request error",
        arguments: [
            SAH.Trash.EmptyTrashError.notTrashed(sessionIds: [TrashFixtures.sessionId]),
            SAH.Trash.EmptyTrashError.liveSession(sessionIds: [TrashFixtures.sessionId, TrashFixtures.otherSessionId]),
        ]
    )
    func errorReadBack(error: SAH.Trash.EmptyTrashError) {
        #expect(SAH.Trash.EmptyTrashError(error.requestError) == error)
    }

    @Test("an error with a different code is not an empty trash error")
    func otherErrorIsNotEmptyTrashError() {
        #expect(SAH.Trash.EmptyTrashError(RequestError.invalidParams) == nil)
    }

    @Test("an error with the code of NOT_TRASHED and another data.code is not an empty trash error")
    func errorWithOtherName() throws {
        let error = RequestError(
            code: SAH.Trash.EmptyTrashError.notTrashedCode,
            message: "Other",
            data: try WireRoundTrip.parse(#"{"code": "OTHER", "sessionIds": ["s-1"]}"#)
        )
        #expect(SAH.Trash.EmptyTrashError(error) == nil)
    }

    @Test("an empty trash error with no sessionIds in data names no session")
    func errorWithNoSessionIds() throws {
        let error = RequestError(
            code: SAH.Trash.EmptyTrashError.notTrashedCode,
            message: "Not in the Trash",
            data: try WireRoundTrip.parse(#"{"code": "NOT_TRASHED"}"#)
        )
        #expect(SAH.Trash.EmptyTrashError(error) == .notTrashed(sessionIds: []))
    }
}
