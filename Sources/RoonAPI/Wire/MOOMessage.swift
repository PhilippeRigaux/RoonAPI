import Foundation

enum MOOFrameError: Error, Equatable, LocalizedError {
    case missingHeaderTerminator
    case invalidStartLine
    case invalidHeader
    case duplicateHeader(String)
    case invalidRequestID
    case invalidContentLength
    case invalidContentType
    case bodyLengthMismatch(expected: Int, actual: Int)
    case messageTooLarge(maximumBytes: Int)

    var errorDescription: String? {
        switch self {
        case .missingHeaderTerminator:
            "The MOO message has no blank line after its headers."
        case .invalidStartLine:
            "The MOO start line is invalid or uses an unsupported protocol version."
        case .invalidHeader:
            "The MOO message contains an invalid header."
        case .duplicateHeader(let name):
            "The MOO message repeats the \(name) header."
        case .invalidRequestID:
            "The MOO message is missing a valid Request-Id."
        case .invalidContentLength:
            "The MOO message has an invalid Content-Length."
        case .invalidContentType:
            "The MOO message has an invalid or unexpected Content-Type."
        case let .bodyLengthMismatch(expected, actual):
            "The MOO message declares \(expected) body bytes and contains \(actual)."
        case .messageTooLarge(let maximumBytes):
            "The MOO message exceeds the \(maximumBytes)-byte limit."
        }
    }
}

struct MOOMessage: Equatable, Sendable {
    enum Kind: String, Sendable {
        case request = "REQUEST"
        case `continue` = "CONTINUE"
        case complete = "COMPLETE"
    }

    private static let headerTerminator = Data([0x0A, 0x0A])
    static let maximumHeaderLength = 65_536
    static let maximumMessageLength = 32 * 1_024 * 1_024

    struct Header {
        let kind: Kind
        let name: String
        let requestID: UInt64
        let contentType: String?
        let bodyLength: Int
        let bodyStart: Data.Index
    }

    let kind: Kind
    let name: String
    let requestID: UInt64
    let body: Data?
    let contentType: String?

    init(kind: Kind, name: String, requestID: UInt64, body: Data? = nil, contentType: String? = nil) {
        self.kind = kind
        self.name = name
        self.requestID = requestID
        self.body = body
        self.contentType = contentType ?? (body == nil ? nil : "application/json")
    }

    init(decoding message: Data) throws {
        guard let header = try Self.header(in: message) else {
            throw MOOFrameError.missingHeaderTerminator
        }
        let payload = message[header.bodyStart...]
        guard header.bodyLength == payload.count else {
            throw MOOFrameError.bodyLengthMismatch(expected: header.bodyLength, actual: payload.count)
        }
        self.init(
            kind: header.kind, name: header.name, requestID: header.requestID,
            body: header.contentType == nil ? nil : Data(payload), contentType: header.contentType
        )
    }

    static func header(in message: Data, startingSearchAt offset: Int = 0) throws -> Header? {
        let headerBytes = message.prefix(maximumHeaderLength).dropFirst(offset)
        guard let separator = headerBytes.range(of: headerTerminator) else { return nil }
        guard let header = String(data: message[..<separator.lowerBound], encoding: .utf8) else {
            throw MOOFrameError.invalidHeader
        }
        let lines = header.split(separator: "\n", omittingEmptySubsequences: false)
        guard let startLine = lines.first else { throw MOOFrameError.invalidStartLine }
        let fields = startLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
        guard fields.count == 3, fields[0] == "MOO/1", let kind = Kind(rawValue: String(fields[1])),
              Self.isValidName(String(fields[2]), for: kind) else {
            throw MOOFrameError.invalidStartLine
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty,
                  parts[0].utf8.allSatisfy({ (33...126).contains($0) }),
                  parts[1].utf8.allSatisfy({ $0 == 9 || ($0 >= 32 && $0 != 127) }) else {
                throw MOOFrameError.invalidHeader
            }
            let key = parts[0].lowercased()
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            switch key {
            case "request-id", "content-length", "content-type":
                guard headers.updateValue(value, forKey: key) == nil else {
                    throw MOOFrameError.duplicateHeader(key)
                }
            default:
                break
            }
        }

        guard let id = headers["request-id"], Self.isDecimal(id), let requestID = UInt64(id) else {
            throw MOOFrameError.invalidRequestID
        }
        let contentType = headers["content-type"]
        let bodyLength: Int
        if let lengthHeader = headers["content-length"] {
            guard Self.isDecimal(lengthHeader), let length = Int(lengthHeader) else {
                throw MOOFrameError.invalidContentLength
            }
            bodyLength = length
            if let contentType {
                guard Self.isValidContentType(contentType) else { throw MOOFrameError.invalidContentType }
            } else if length > 0 {
                throw MOOFrameError.invalidContentType
            }
        } else {
            guard contentType == nil else { throw MOOFrameError.invalidContentType }
            bodyLength = 0
        }
        return Header(
            kind: kind, name: String(fields[2]), requestID: requestID, contentType: contentType,
            bodyLength: bodyLength, bodyStart: separator.upperBound
        )
    }

    func encoded() throws -> Data {
        guard Self.isValidName(name, for: kind) else { throw MOOFrameError.invalidStartLine }
        var header = "MOO/1 \(kind.rawValue) \(name)\nRequest-Id: \(requestID)\n"
        if let body, let contentType, Self.isValidContentType(contentType) {
            header += "Content-Length: \(body.count)\nContent-Type: \(contentType)\n"
        } else if body != nil || contentType != nil {
            throw MOOFrameError.invalidContentType
        }
        var message = Data((header + "\n").utf8)
        if let body { message.append(body) }
        return message
    }

    private static func isDecimal(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy { (48...57).contains($0) }
    }

    private static func isValidName(_ name: String, for kind: Kind) -> Bool {
        guard !name.isEmpty, name.first != " ", name.last != " ",
              name.utf8.allSatisfy({ (32...126).contains($0) }) else { return false }
        guard kind == .request else { return true }
        let parts = name.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && !parts[1].isEmpty && !name.contains(" ")
    }

    private static func isValidContentType(_ value: String) -> Bool {
        !value.isEmpty && value.first != " " && value.last != " "
            && value.utf8.allSatisfy { (32...126).contains($0) }
    }
}
