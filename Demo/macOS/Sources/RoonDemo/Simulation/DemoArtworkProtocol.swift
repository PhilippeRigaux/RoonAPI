import Foundation

/// An HTTP endpoint in memory for the demo-only URLSession. Claim every request
/// in this session so an unexpected address can never fall through to the network.
final class DemoArtworkProtocol: URLProtocol, @unchecked Sendable {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DemoArtworkProtocol.self]
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let prefix = "/api/image/"
        guard request.httpMethod == "GET", components.scheme == "http", components.host == "offline.invalid",
              components.port == 9330, components.percentEncodedPath.hasPrefix(prefix),
              let key = String(components.percentEncodedPath.dropFirst(prefix.count)).removingPercentEncoding,
              let record = DemoRecord.catalog.firstIndex(where: { $0.cover == key }) else {
            respond(url, status: 404)
            return
        }
        func parameter(_ name: String) -> String? {
            components.queryItems?.first(where: { $0.name == name })?.value
        }
        let width = parameter("width").flatMap(Int.init)
        let height = parameter("height").flatMap(Int.init)
        let format = parameter("format") ?? "image/png"
        guard ["image/png", "image/jpeg"].contains(format),
              width.map({ (1...1024).contains($0) }) ?? (parameter("width") == nil),
              height.map({ (1...1024).contains($0) }) ?? (parameter("height") == nil) else {
            respond(url, status: 400)
            return
        }
        guard let data = DemoArtwork.render(record: record, width: width, height: height, jpeg: format == "image/jpeg") else {
            respond(url, status: 500)
            return
        }
        respond(url, status: 200, type: format, data: data)
    }

    private func respond(_ url: URL, status: Int, type: String = "text/plain", data: Data = Data()) {
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                             headerFields: ["Content-Type": type, "Content-Length": String(data.count)]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !data.isEmpty { client?.urlProtocol(self, didLoad: data) }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
