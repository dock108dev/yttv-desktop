import Foundation
import TVRemoteCatalog
import TVRemoteCore
import Testing

@Suite
struct GuideCatalogTests {
    private let now = Date(timeIntervalSince1970: 1_752_000_000)

    @Test func testConflictingSourcesStayVisibleAndCannotStart() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let catalog = GuideCatalog(importURL: file)
        try await catalog.installImport(data: data([
            row(id: "one", matchKey: "shared", url: "https://www.primevideo.com/detail/EXACTA"),
            row(id: "two", matchKey: "shared", startOffset: 480, url: "https://www.primevideo.com/detail/EXACTB"),
            row(id: "three", matchKey: "another-airing", startOffset: 480, url: "https://www.primevideo.com/detail/EXACTC"),
        ]), now: now)
        let listings = await catalog.refresh(nativeYoutube: [], now: now).listings
        #expect(listings.count == 3)
        #expect(listings.filter { $0.matchStatus == .conflicting }.count == 2)
        let conflict = try #require(listings.first(where: { $0.id == "import:one" }))
        #expect(GuideCatalog.resolve(conflict, in: listings, now: now) == .unresolved)
        let distinct = try #require(listings.first(where: { $0.id == "import:three" }))
        #expect(distinct.matchStatus == .verified)
    }

    @Test func testStartReresolvesDetailAndDowngradesExpiredOrUnqualifiedLinks() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let catalog = GuideCatalog(importURL: file)
        let originalURL = try #require(URL(string: "https://www.amazon.com/gp/video/detail/EXACTA"))
        let revisedURL = try #require(URL(string: "https://www.primevideo.com/detail/EXACTB"))
        try await catalog.installImport(data: data([row(id: "one", url: originalURL.absoluteString)]), now: now)
        let first = await catalog.refresh(nativeYoutube: [], now: now).listings
        let selected = try #require(first.first)
        #expect(GuideCatalog.resolve(selected, in: first, now: now) == .primeEvent(originalURL))

        try await catalog.installImport(data: data([
            row(id: "one", url: revisedURL.absoluteString),
            row(id: "two", url: "https://www.primevideo.com/detail/EXACTA?signature=wrong"),
            row(id: "three", url: "https://www.primevideo.com.evil.invalid/detail/EXACTA"),
            row(id: "four", url: "https://www.primevideo.com/sports"),
        ]), now: now)
        let updated = await catalog.refresh(nativeYoutube: [], now: now).listings
        #expect(GuideCatalog.resolve(selected, in: updated, now: now) == .primeEvent(revisedURL))
        #expect(updated.filter { $0.matchStatus == .unverified }.count == 3)
        let expires = now.addingTimeInterval(600)
        #expect(GuideCatalog.resolve(selected, in: updated, now: expires) == .providerPage(GuideCatalog.primeSportsPage))
        #expect(GuideCatalog.resolve(selected, in: [], now: now) == .providerPage(GuideCatalog.primeSportsPage))
    }

    @Test func testYouTubeTVRequiresCurrentNativeTitleAndUniqueChannel() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let catalog = GuideCatalog(importURL: file)
        try await catalog.installImport(data: data([row(id: "one", provider: "yttv", channel: "Example Network")]), now: now)
        let native = nativeRow(id: "one", title: "Example Program", channelID: "native-one")
        let otherTitle = nativeRow(id: "two", title: "Different Program", channelID: "native-two")
        let current = await catalog.refresh(nativeYoutube: [native, otherTitle], now: now).listings
        let resolved = try #require(current.first { $0.id == "import:one" })
        #expect(GuideCatalog.resolve(resolved, in: current, now: now) == .youtubeChannel(id: "native-one"))

        let ambiguous = nativeRow(id: "three", title: "Example Program", channelID: "native-three")
        let conflict = await catalog.refresh(nativeYoutube: [native, ambiguous], now: now).listings
        let disputed = try #require(conflict.first { $0.id == "import:one" })
        #expect(disputed.matchStatus == .conflicting)
        #expect(GuideCatalog.resolve(resolved, in: conflict, now: now) == .unresolved)

        let missing = await catalog.refresh(nativeYoutube: [otherTitle], now: now).listings
        #expect(GuideCatalog.resolve(resolved, in: missing, now: now) == .providerPage(GuideCatalog.youtubeLivePage))
    }

    @Test func testVideoProvidersResolveOnlyCurrentCanonicalImportedLinks() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let catalog = GuideCatalog(importURL: file)
        try await catalog.installImport(data: data([
            row(id: "youtube", provider: "youtube", url: "https://youtu.be/abc_DEF-123?si=share"),
            row(id: "netflix", provider: "netflix", url: "https://www.netflix.com/title/88001234?trackId=42"),
            row(id: "login", provider: "netflix", url: "https://www.netflix.com/login"),
            row(id: "unmatched", provider: "youtube", url: "https://tv.youtube.com/watch?v=abc_DEF-123")
        ]), now: now)
        let listings = await catalog.refresh(nativeYoutube: [], now: now).listings
        let youtube = try #require(listings.first { $0.id == "import:youtube" })
        let netflix = try #require(listings.first { $0.id == "import:netflix" })
        let youtubeURL = try #require(URL(string: "https://www.youtube.com/watch?v=abc_DEF-123"))
        let netflixURL = try #require(URL(string: "https://www.netflix.com/title/88001234"))
        #expect(GuideCatalog.resolve(youtube, in: listings, now: now) == .providerPage(youtubeURL))
        #expect(GuideCatalog.resolve(netflix, in: listings, now: now) == .providerPage(netflixURL))
        #expect(GuideCatalog.resolve(netflix, in: listings, now: now.addingTimeInterval(600)) == .unresolved)
        #expect(GuideCatalog.resolve(youtube, in: [], now: now) == .unresolved)
        #expect(listings.filter { $0.matchStatus == .unverified }.map(\.action) == [.unresolved, .unresolved])
    }

    @Test func testMalformedImportDoesNotReplaceLastReadableFileAndRemovalClearsIt() async throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let catalog = GuideCatalog(importURL: file)
        let empty = await catalog.refresh(nativeYoutube: [], now: now)
        #expect(empty.importStatus == "No supplemental listings file.")
        let original = try data([row(id: "one", url: "https://www.primevideo.com/detail/EXACTA")])
        try await catalog.installImport(data: original, now: now)
        do {
            try await catalog.installImport(data: data([row(id: "duplicate"), row(id: "duplicate")]), now: now)
            Issue.record("Duplicate IDs must be rejected before replacing the file")
        } catch {
            #expect(try Data(contentsOf: file) == original)
        }
        try Data("{".utf8).write(to: file, options: .atomic)
        let retained = await catalog.refresh(nativeYoutube: [], now: now)
        #expect(retained.listings.count == 1)
        #expect(retained.importStatus.contains("last readable"))
        #expect(retained.listings.first?.action == .providerPage(GuideCatalog.primeSportsPage))
        try FileManager.default.removeItem(at: file)
        let removed = await catalog.refresh(nativeYoutube: [], now: now)
        #expect(removed.listings.isEmpty)
    }

    private func nativeRow(id: String, title: String, channelID: String) -> ProgramListing {
        ProgramListing(id: "native:\(id)", title: title, provider: .youtubeTV, channel: "Example Network",
            startsAt: nil, endsAt: nil, source: "Fixture native guide", observedAt: now,
            expiresAt: now.addingTimeInterval(600), action: .youtubeChannel(id: channelID), matchStatus: .verified)
    }

    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "guide-import.json")
    }

    private func row(id: String, matchKey: String? = nil, provider: String = "prime-video", channel: String? = nil,
                     startOffset: TimeInterval = -60, url: String? = nil) -> [String: String] {
        let iso = ISO8601DateFormatter()
        var fields = ["id": id, "title": "Example Program", "provider": provider, "source": "Fixture feed",
            "observedAt": iso.string(from: now.addingTimeInterval(-120)),
            "expiresAt": iso.string(from: now.addingTimeInterval(600)),
            "startsAt": iso.string(from: now.addingTimeInterval(startOffset)),
            "endsAt": iso.string(from: now.addingTimeInterval(1_800))]
        fields["matchKey"] = matchKey
        fields["channel"] = channel
        fields["eventURL"] = url
        return fields
    }

    private func data(_ rows: [[String: String]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["schemaVersion": 1, "listings": rows])
    }
}
