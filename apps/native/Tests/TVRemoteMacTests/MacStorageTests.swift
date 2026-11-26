import Foundation
import Testing
@testable import TVRemoteMac

@Test @MainActor func unavailablePrivateStorageDoesNotLoadOrReplaceListings() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let realStorage = directory.appending(path: "real", directoryHint: .isDirectory)
    let redirectedStorage = directory.appending(path: "redirected")
    try FileManager.default.createDirectory(at: realStorage, withIntermediateDirectories: false)
    try FileManager.default.createSymbolicLink(at: redirectedStorage, withDestinationURL: realStorage)
    let original = Data("""
        {"schemaVersion":1,"listings":[{"id":"old","title":"Private fixture","provider":"youtube",
        "source":"Fixture","observedAt":"2025-01-01T00:00:00Z","expiresAt":"2099-01-01T00:00:00Z",
        "eventURL":"https://www.youtube.com/watch?v=abc_DEF-123"}]}
        """.utf8)
    let existing = realStorage.appending(path: "guide-import.json")
    try original.write(to: existing)
    let replacement = directory.appending(path: "replacement.json")
    try Data(#"{"schemaVersion":1,"listings":[]}"#.utf8).write(to: replacement)

    let model = MacModel(directory: redirectedStorage)
    model.open()
    await model.refreshGuide()
    #expect(!model.canImportListings)
    #expect(!model.guide.contains { $0.title == "Private fixture" })
    await model.installListings(replacement)
    #expect(try Data(contentsOf: existing) == original)
}
