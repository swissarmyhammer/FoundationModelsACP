import Foundation
import Testing

@testable import FoundationModelsACP

// MARK: - Helpers

/// The bytes of a text, as a client sends them.
///
/// - Parameter text: The text of the request.
/// - Returns: The UTF-8 bytes of `text`.
private func wire(_ text: String) -> Data {
    Data(text.utf8)
}

/// A complete `POST` request with a body of two bytes.
private let postRequest = "POST /acp HTTP/1.1\r\nHost: localhost\r\nContent-Length: 2\r\n\r\n{}"

// MARK: - Parsing requests

@Test func aCompleteRequestParsesToItsMethodTargetHeadersAndBody() throws {
    var parser = HTTPRequestParser(maximumBodyBytes: nil)

    let requests = try parser.append(wire(postRequest))

    let request = try #require(requests.first)
    #expect(requests.count == 1)
    #expect(request.method == "POST")
    #expect(request.target == "/acp")
    #expect(request.header(named: "host") == "localhost")
    #expect(request.body == wire("{}"))
}

@Test func aRequestSplitAcrossChunksParsesWhenItsLastByteArrives() throws {
    var parser = HTTPRequestParser(maximumBodyBytes: nil)
    let bytes = wire(postRequest)

    let early = try parser.append(bytes.prefix(bytes.count - 1))
    let late = try parser.append(bytes.suffix(1))

    #expect(early.isEmpty)
    #expect(late.first?.body == wire("{}"))
}

@Test func twoPipelinedRequestsParseInOrder() throws {
    var parser = HTTPRequestParser(maximumBodyBytes: nil)

    let requests = try parser.append(wire(postRequest + "GET /acp HTTP/1.1\r\n\r\n"))

    #expect(requests.map(\.method) == ["POST", "GET"])
}

@Test func aHeaderNameMatchesInAnyCase() throws {
    var parser = HTTPRequestParser(maximumBodyBytes: nil)

    let request = try #require(try parser.append(wire("GET / HTTP/1.1\r\nACP-CONNECTION-ID: abc\r\n\r\n")).first)

    #expect(request.header(named: HTTPServerTransport.connectionIdHeader) == "abc")
}

@Test func aRequestWithNoContentLengthHasAnEmptyBody() throws {
    var parser = HTTPRequestParser(maximumBodyBytes: nil)

    let request = try #require(try parser.append(wire("DELETE /acp HTTP/1.1\r\n\r\n")).first)

    #expect(request.body.isEmpty)
}

@Test func aChunkedRequestBodyIsRefused() {
    var parser = HTTPRequestParser(maximumBodyBytes: nil)

    #expect(throws: HTTPParseError.unsupportedTransferEncoding) {
        try parser.append(wire("POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n"))
    }
}

@Test func aMalformedRequestLineIsRefused() {
    var parser = HTTPRequestParser(maximumBodyBytes: nil)

    #expect(throws: HTTPParseError.malformed) {
        try parser.append(wire("NOT-HTTP\r\n\r\n"))
    }
}

@Test func anInvalidContentLengthIsRefused() {
    var parser = HTTPRequestParser(maximumBodyBytes: nil)

    #expect(throws: HTTPParseError.malformed) {
        try parser.append(wire("POST / HTTP/1.1\r\nContent-Length: -2\r\n\r\n"))
    }
}

@Test func aHeaderSectionPastTheLimitIsRefused() {
    var parser = HTTPRequestParser(maximumBodyBytes: nil)
    let oversized = Data(repeating: UInt8(ascii: "a"), count: HTTPRequestParser.maximumHeaderBytes + 1)

    #expect(throws: HTTPParseError.headerTooLarge) {
        try parser.append(oversized)
    }
}

@Test func aBodyPastTheLimitOfTheHostIsRefused() throws {
    var parser = HTTPRequestParser(maximumBodyBytes: 4)

    #expect(try parser.append(wire("POST / HTTP/1.1\r\nContent-Length: 4\r\n\r\nbody")).count == 1)
    #expect(throws: HTTPParseError.bodyTooLarge) {
        try parser.append(wire("POST / HTTP/1.1\r\nContent-Length: 5\r\n\r\n"))
    }
}

@Test func aBodyHasNoLimitWhenTheHostGivesNone() throws {
    var parser = HTTPRequestParser(maximumBodyBytes: nil)
    let body = Data(repeating: UInt8(ascii: "a"), count: 16_777_217)  // One byte more than the limit of before.

    #expect(try parser.append(wire("POST / HTTP/1.1\r\nContent-Length: \(body.count)\r\n\r\n")).isEmpty)
    #expect(try parser.append(body).first?.body == body)
}

// MARK: - The bearer token

@Test func theBearerTokenIsTheCredentialOfTheAuthorizationHeader() {
    let request = HTTPTestSupport.makeRequest("POST", token: nil, headers: ["Authorization": "Bearer abc"])

    #expect(request.bearerToken == "abc")
}

@Test func theBearerSchemeMatchesInAnyCase() {
    let request = HTTPTestSupport.makeRequest("POST", token: nil, headers: ["authorization": "BEARER abc"])

    #expect(request.bearerToken == "abc")
}

@Test func anotherAuthorizationSchemeGivesNoBearerToken() {
    let request = HTTPTestSupport.makeRequest("POST", token: nil, headers: ["Authorization": "Basic abc"])

    #expect(request.bearerToken == nil)
}

@Test func anEmptyBearerCredentialGivesNoBearerToken() {
    let request = HTTPTestSupport.makeRequest("POST", token: nil, headers: ["Authorization": "Bearer "])

    #expect(request.bearerToken == nil)
}

// MARK: - Writing responses

@Test func aResponseWritesItsStatusLineHeadersAndBody() {
    let response = HTTPResponse(status: .notFound, headers: ["X-Test": "1"], body: wire("gone"))

    let text = String(decoding: response.serialized(), as: UTF8.self)

    #expect(text.hasPrefix("HTTP/1.1 404 Not Found\r\n"))
    #expect(text.contains("\r\nContent-Length: 4\r\n"))
    #expect(text.contains("\r\nX-Test: 1\r\n"))
    #expect(text.hasSuffix("\r\n\r\ngone"))
}

@Test func aWrittenResponseParsesBackWithTheSameHeaders() throws {
    let response = HTTPResponse(
        status: .accepted,
        headers: [HTTPServerTransport.connectionIdHeader: "abc"],
        body: Data()
    )
    // A response has the same header section as a request; a request line
    // in place of the status line lets the request parser read it back.
    let written = response.serialized()
    let headerSection = try #require(String(data: written, encoding: .utf8)?.split(separator: "\r\n", maxSplits: 1).last)
    var parser = HTTPRequestParser(maximumBodyBytes: nil)

    let parsed = try #require(try parser.append(wire("POST / HTTP/1.1\r\n" + headerSection)).first)

    #expect(parsed.header(named: HTTPServerTransport.connectionIdHeader) == "abc")
    #expect(parsed.header(named: "content-length") == "0")
}

@Test func aStreamChunkIsFramedWithItsHexadecimalLength() {
    let chunk = HTTPResponse.chunk(Data(repeating: UInt8(ascii: "x"), count: 26))

    let text = String(decoding: chunk, as: UTF8.self)

    #expect(text == "1a\r\n" + String(repeating: "x", count: 26) + "\r\n")
}
