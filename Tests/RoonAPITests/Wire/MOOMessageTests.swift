import Foundation
import Testing
@testable import RoonAPI

@Test func bodylessRegistryRequestMatchesRoonWireFormat() throws {
    let request = MOOMessage(kind: .request, name: "com.roonlabs.registry:1/info", requestID: 0)
    let expected = Data("MOO/1 REQUEST com.roonlabs.registry:1/info\nRequest-Id: 0\n\n".utf8)

    #expect(try request.encoded() == expected)
    #expect(try MOOMessage(decoding: expected) == request)
}

@Test func contentLengthCountsUTF8Bytes() throws {
    let json = Data(#"{"title":"Été"}"#.utf8)
    let prefix = Data("MOO/1 CONTINUE Changed\nRequest-Id: 7\nContent-Length: 17\nContent-Type: application/json\n\n".utf8)
    let message = MOOMessage(kind: .continue, name: "Changed", requestID: 7, body: json)

    #expect(try message.encoded() == prefix + json)
    #expect(try MOOMessage(decoding: prefix + json) == message)
}

@Test func nonJSONBodyIsKeptAsBytes() throws {
    let bytes = Data([0xFF, 0xD8, 0x0A, 0x0A, 0xFF])
    let message = MOOMessage(kind: .complete, name: "Success", requestID: 1, body: bytes, contentType: "image/jpeg")
    let prefix = Data("MOO/1 COMPLETE Success\nRequest-Id: 1\nContent-Length: 5\nContent-Type: image/jpeg\n\n".utf8)

    #expect(try message.encoded() == prefix + bytes)
    #expect(try MOOMessage(decoding: prefix + bytes) == message)
}

@Test func unexpectedHeaderAndLengthErrorsAreReported() {
    #expect(throws: MOOFrameError.invalidRequestID) {
        try MOOMessage(decoding: Data("MOO/1 COMPLETE Success\n\n".utf8))
    }
    #expect(throws: MOOFrameError.duplicateHeader("request-id")) {
        try MOOMessage(decoding: Data("MOO/1 COMPLETE Success\nRequest-Id: 0\nrequest-id: 1\n\n".utf8))
    }
    #expect(throws: MOOFrameError.invalidContentLength) {
        try MOOMessage(decoding: Data("MOO/1 COMPLETE Success\nRequest-Id: 0\nContent-Length: -1\n\n".utf8))
    }
    #expect(throws: MOOFrameError.bodyLengthMismatch(expected: 3, actual: 2)) {
        try MOOMessage(decoding: Data("MOO/1 COMPLETE Success\nRequest-Id: 0\nContent-Length: 3\nContent-Type: application/json\n\n{}".utf8))
    }
    #expect(throws: MOOFrameError.bodyLengthMismatch(expected: 1, actual: 2)) {
        try MOOMessage(decoding: Data("MOO/1 COMPLETE Success\nRequest-Id: 0\nContent-Length: 1\nContent-Type: application/json\n\n{}".utf8))
    }
    #expect(throws: MOOFrameError.invalidContentType) {
        try MOOMessage(decoding: Data("MOO/1 COMPLETE Success\nRequest-Id: 0\nContent-Length: 2\n\n{}".utf8))
    }
}

@Test func encodersRejectInjectedHeaderLines() {
    let invalidName = MOOMessage(kind: .request, name: "service/method\nRequest-Id: 3", requestID: 7)
    let invalidType = MOOMessage(kind: .complete, name: "Success", requestID: 7, body: Data(), contentType: "text/plain\nQuiet: true")

    #expect(throws: MOOFrameError.invalidStartLine) { try invalidName.encoded() }
    #expect(throws: MOOFrameError.invalidContentType) { try invalidType.encoded() }
}

@Test func reassemblesSplitHeaderAndLargeBinaryBody() throws {
    let body = Data(repeating: 0x0A, count: 100_000)
    let original = MOOMessage(kind: .complete, name: "Success", requestID: 8, body: body, contentType: "image/jpeg")
    let message = try original.encoded()
    let headerLength = message.count - body.count
    var assembler = MOOMessageAssembler()

    // Include a split between the two newlines terminating the headers.
    for byte in message.prefix(headerLength) {
        #expect(try assembler.append(Data([byte])) == nil)
    }
    for offset in stride(from: headerLength, to: message.count - 1, by: 4_096) {
        let chunk = message[offset..<min(message.count - 1, offset + 4_096)]
        #expect(try assembler.append(chunk) == nil)
    }
    let result = try #require(try assembler.append(message.suffix(1)))
    #expect(result == message)
    #expect(try MOOMessage(decoding: result) == original)

    let next = try MOOMessage(kind: .complete, name: "Success", requestID: 9).encoded()
    #expect(try assembler.append(next) == next)
}

@Test func rejectsOversizeChunkedMessagesBeforeReadingTheirBodies() throws {
    let header = Data("MOO/1 COMPLETE Success\nRequest-Id: 0\nContent-Type: image/png\nContent-Length: 1000\n\n".utf8)
    var assembler = MOOMessageAssembler(maximumLength: 128)
    #expect(try assembler.append(header.prefix(19)) == nil)
    #expect(throws: MOOFrameError.messageTooLarge(maximumBytes: 128)) {
        try assembler.append(header.dropFirst(19))
    }

    var trailingData = MOOMessageAssembler()
    let shortHeader = Data("MOO/1 COMPLETE Success\nRequest-Id: 0\nContent-Type: application/json\nContent-Length: 2\n\n{".utf8)
    #expect(try trailingData.append(shortHeader) == nil)
    #expect(throws: MOOFrameError.bodyLengthMismatch(expected: 2, actual: 3)) {
        try trailingData.append(Data("}!".utf8))
    }

    var missingTerminator = MOOMessageAssembler()
    #expect(throws: MOOFrameError.missingHeaderTerminator) {
        try missingTerminator.append(Data(repeating: 0x41, count: MOOMessage.maximumHeaderLength))
    }
}
