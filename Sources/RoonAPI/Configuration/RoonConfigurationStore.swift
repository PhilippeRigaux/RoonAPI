import Foundation

/// A persistent key-value store for extension-defined JSON configuration.
/// Use a file in the extension's private data directory, separate from authorization and pairing.
/// Share one instance when several tasks need to edit the same file.
public actor RoonConfigurationStore {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func load(_ key: String) throws -> RoonJSONValue? {
        try read()[key]
    }

    public func save(_ value: RoonJSONValue, for key: String) throws {
        var values = try read()
        values[key] = value
        try write(values)
    }

    public func remove(_ key: String) throws {
        var values = try read()
        guard values.removeValue(forKey: key) != nil else { return }
        try write(values)
    }

    private func read() throws -> [String: RoonJSONValue] {
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode([String: RoonJSONValue].self, from: data)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return [:]
        }
    }

    private func write(_ values: [String: RoonJSONValue]) throws {
        let data = try JSONEncoder().encode(values)
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
