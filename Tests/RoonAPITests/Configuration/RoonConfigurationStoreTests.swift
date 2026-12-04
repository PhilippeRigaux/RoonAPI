import Foundation
import Testing
@testable import RoonAPI

@Test func roonConfigurationPersistsValuesAndRemovesKeys() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("config.json")
    let store = RoonConfigurationStore(url: url)
    #expect(try await store.load("settings") == nil)
    try await store.remove("absent")
    #expect(!FileManager.default.fileExists(atPath: url.path))

    let settings = RoonJSONValue.object([
        "enabled": .bool(true),
        "gain": .number(-1.5),
        "names": .array([.string("Main"), .null]),
    ])
    async let saveSettings: Void = store.save(settings, for: "settings")
    async let saveOther: Void = store.save(.integer(42), for: "other")
    _ = try await (saveSettings, saveOther)

    let reopened = RoonConfigurationStore(url: url)
    #expect(try await reopened.load("settings") == settings)
    try await reopened.remove("settings")
    let reloaded = RoonConfigurationStore(url: url)
    #expect(try await reloaded.load("settings") == nil)
    #expect(try await reloaded.load("other") == .integer(42))
}

@Test func roonConfigurationPreservesMalformedContents() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("config.json")
    let malformed = Data("corrupt json".utf8)
    try malformed.write(to: url)

    let store = RoonConfigurationStore(url: url)
    await #expect(throws: DecodingError.self) { try await store.load("settings") }
    await #expect(throws: DecodingError.self) { try await store.save(.bool(false), for: "settings") }
    #expect(try Data(contentsOf: url) == malformed)
}
