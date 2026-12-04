import Foundation

/// Authorization tokens belong to one extension on one Roon server.
public protocol RoonTokenStore: Sendable {
    func token(for coreID: String, extensionID: String) async throws -> String?
    func save(_ token: String, for coreID: String, extensionID: String) async throws
}

public actor RoonMemoryTokenStore: RoonTokenStore {
    private var tokens: [String: [String: String]] = [:]

    public init() {}

    public func token(for coreID: String, extensionID: String) -> String? {
        tokens[extensionID]?[coreID]
    }

    public func save(_ token: String, for coreID: String, extensionID: String) {
        tokens[extensionID, default: [:]][coreID] = token
    }
}

/// Stores tokens in a JSON file in your app's private data directory.
/// Share one instance when several clients use the same file.
public actor RoonFileTokenStore: RoonTokenStore {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    private func read() throws -> [String: [String: String]] {
        do {
            return try JSONDecoder().decode([String: [String: String]].self, from: Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return [:]
        }
    }

    public func token(for coreID: String, extensionID: String) throws -> String? {
        try read()[extensionID]?[coreID]
    }

    public func save(_ token: String, for coreID: String, extensionID: String) throws {
        var tokens = try read()
        tokens[extensionID, default: [:]][coreID] = token
        let manager = FileManager.default
        let directory = url.deletingLastPathComponent()
        #if os(Windows)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        #else
        if !manager.fileExists(atPath: directory.path) {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        #endif
        try JSONEncoder().encode(tokens).write(to: url, options: .atomic)
        #if !os(Windows)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #endif
    }
}
