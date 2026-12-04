import Foundation

/// Reassembles MOO messages from chunked FoundationNetworking receives.
struct MOOMessageAssembler {
    private let maximumLength: Int
    private var buffer = Data()
    private var header: MOOMessage.Header?
    private var searchOffset = 0

    init(maximumLength: Int = MOOMessage.maximumMessageLength) {
        self.maximumLength = maximumLength
    }

    mutating func append(_ chunk: Data) throws -> Data? {
        guard chunk.count <= maximumLength - buffer.count else {
            throw MOOFrameError.messageTooLarge(maximumBytes: maximumLength)
        }
        buffer.append(chunk)

        if header == nil {
            header = try MOOMessage.header(in: buffer, startingSearchAt: searchOffset)
        }
        guard let header else {
            guard buffer.count < MOOMessage.maximumHeaderLength else {
                throw MOOFrameError.missingHeaderTerminator
            }
            // The blank line can straddle the previous and next chunks.
            searchOffset = max(0, buffer.count - 1)
            return nil
        }
        guard header.bodyLength <= maximumLength - header.bodyStart else {
            throw MOOFrameError.messageTooLarge(maximumBytes: maximumLength)
        }
        let bodyBytes = buffer.count - header.bodyStart
        guard bodyBytes <= header.bodyLength else {
            throw MOOFrameError.bodyLengthMismatch(expected: header.bodyLength, actual: bodyBytes)
        }
        guard bodyBytes == header.bodyLength else { return nil }

        let message = buffer
        self = MOOMessageAssembler(maximumLength: maximumLength)
        return message
    }
}
