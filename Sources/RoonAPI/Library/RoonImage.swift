import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum RoonImageScale: String, Sendable, Encodable {
    case fit
    case fill
    case stretch
}

public enum RoonImageFormat: String, Sendable, Encodable {
    case jpeg = "image/jpeg"
    case png = "image/png"
}

/// Original bytes supplied by Roon, with their MIME type.
public struct RoonImage: Equatable, Sendable {
    public let data: Data
    public let contentType: String
}

public enum RoonLibraryError: Error, Equatable, Sendable, LocalizedError {
    case conflictingBrowseOptions
    case invalidImageDimensions
    case invalidImageURL
    case unexpectedImageHTTPResponse
    case imageHTTPError(statusCode: Int)
    case missingResponseBody
    case missingImageContentType

    public var errorDescription: String? {
        switch self {
        case .conflictingBrowseOptions: "A browse request cannot select an item while returning to the root."
        case .invalidImageDimensions: "Scaling an image requires positive width and height."
        case .invalidImageURL: "Could not build an artwork URL for this Roon server and image key."
        case .unexpectedImageHTTPResponse: "The Roon artwork endpoint did not return an HTTP response."
        case let .imageHTTPError(status): "The Roon artwork endpoint returned HTTP \(status)."
        case .missingResponseBody: "Roon returned a successful response without the expected data."
        case .missingImageContentType: "Roon returned an image without its content type."
        }
    }
}

extension RoonClient {
    /// Retrieves artwork using an image key returned by Roon. Set a scale and positive dimensions
    /// for a thumbnail. Without a scale, Roon returns the image at its original size.
    public func image(
        _ imageKey: String,
        scale: RoonImageScale? = nil,
        width: Int? = nil,
        height: Int? = nil,
        format: RoonImageFormat? = nil
    ) async throws -> RoonImage {
        let options = try ImageOptions(imageKey: imageKey, scale: scale, width: width, height: height, format: format)
        let response = try await request("com.roonlabs.image:1/get_image", body: JSONEncoder().encode(options))
        try response.requireSuccess()
        return try RoonImage(response.body, contentType: response.contentType)
    }

    /// Builds the official HTTP artwork URL for the connected server.
    public func imageURL(
        _ imageKey: String,
        scale: RoonImageScale? = nil,
        width: Int? = nil,
        height: Int? = nil,
        format: RoonImageFormat? = nil
    ) throws -> URL {
        guard case let .connected(core) = state else { throw RoonClientError.notRegistered }
        let options = try ImageOptions(imageKey: imageKey, scale: scale, width: width, height: height, format: format)
        return try options.url(host: core.host, port: core.httpPort)
    }

    /// Retrieves artwork from Roon's HTTP endpoint using a separate URL session.
    public func imageViaHTTP(
        _ imageKey: String,
        scale: RoonImageScale? = nil,
        width: Int? = nil,
        height: Int? = nil,
        format: RoonImageFormat? = nil,
        session: URLSession = .shared
    ) async throws -> RoonImage {
        let url = try imageURL(imageKey, scale: scale, width: width, height: height, format: format)
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse else { throw RoonLibraryError.unexpectedImageHTTPResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw RoonLibraryError.imageHTTPError(statusCode: http.statusCode)
        }
        return try RoonImage(data, contentType: http.value(forHTTPHeaderField: "Content-Type"))
    }
}

private extension RoonImage {
    init(_ data: Data?, contentType: String?) throws {
        guard let data, !data.isEmpty else { throw RoonLibraryError.missingResponseBody }
        guard let contentType, !contentType.isEmpty else { throw RoonLibraryError.missingImageContentType }
        self.init(data: data, contentType: contentType)
    }
}

private struct ImageOptions: Encodable {
    let imageKey: String
    let scale: RoonImageScale?
    let width: Int?
    let height: Int?
    let format: RoonImageFormat?

    enum CodingKeys: String, CodingKey {
        case imageKey = "image_key"
        case scale, width, height, format
    }

    init(imageKey: String, scale: RoonImageScale?, width: Int?, height: Int?, format: RoonImageFormat?) throws {
        if scale != nil, (width ?? 0) <= 0 || (height ?? 0) <= 0 {
            throw RoonLibraryError.invalidImageDimensions
        }
        self.imageKey = imageKey
        self.scale = scale
        self.width = width
        self.height = height
        self.format = format
    }

    func url(host: String, port: Int) throws -> URL {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard !imageKey.isEmpty,
              var encodedKey = imageKey.addingPercentEncoding(withAllowedCharacters: unreserved) else {
            throw RoonLibraryError.invalidImageURL
        }
        switch encodedKey {
        case ".": encodedKey = "%2E"
        case "..": encodedKey = "%2E%2E"
        default: break
        }

        var endpoint = URLComponents()
        endpoint.scheme = "http"
        endpoint.host = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        endpoint.port = port
        endpoint.percentEncodedPath = "/api/image/" + encodedKey
        var query: [URLQueryItem] = []
        if let scale { query.append(.init(name: "scale", value: scale.rawValue)) }
        if let width { query.append(.init(name: "width", value: String(width))) }
        if let height { query.append(.init(name: "height", value: String(height))) }
        if let format { query.append(.init(name: "format", value: format.rawValue)) }
        if !query.isEmpty { endpoint.queryItems = query }
        guard let url = endpoint.url else { throw RoonLibraryError.invalidImageURL }
        return url
    }
}
