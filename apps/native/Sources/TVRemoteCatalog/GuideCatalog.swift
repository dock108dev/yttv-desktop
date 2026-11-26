import Foundation
import TVRemoteCore

public struct CatalogSnapshot: Sendable {
    public let listings: [ProgramListing]
    public let importStatus: String
}

/// Merges Chrome's existing guide observations and an owner-supplied listings file.
/// Refresh reads metadata only. The caller decides when to dispatch a browser command.
public actor GuideCatalog {
    public static let primeSportsPage = URL(string: "https://www.primevideo.com/sports")!
    public static let youtubeLivePage = URL(string: "https://tv.youtube.com/live")!

    private let importURL: URL
    private var importedRows: [ImportedListing] = []

    public init(importURL: URL) {
        self.importURL = importURL
    }

    public func installImport(data: Data, now: Date = .now) throws {
        let rows = try GuideImport.decode(data, now: now)
        try FileManager.default.createDirectory(at: importURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: importURL, options: .atomic)
        importedRows = rows
    }

    public func installImport(from file: URL, now: Date = .now) throws {
        try installImport(data: GuideImport.readData(from: file), now: now)
    }

    public func refresh(nativeYoutube: [ProgramListing], now: Date = .now) -> CatalogSnapshot {
        let status: String
        let importReadable: Bool
        do {
            importedRows = try GuideImport.read(from: importURL, now: now)
            status = importedRows.isEmpty ? "Listings file is empty." : "Listings file loaded."
            importReadable = true
        } catch let error as CocoaError where [.fileReadNoSuchFile, .fileNoSuchFile].contains(error.code) {
            importedRows = []
            status = "No supplemental listings file."
            importReadable = false
        } catch {
            status = importedRows.isEmpty
                ? "Supplemental listings file could not be read."
                : "Supplemental listings refresh failed. Showing the last readable file."
            importReadable = false
        }

        let published = Self.reconcile(importedRows, nativeYoutube: nativeYoutube, now: now, importReadable: importReadable)
        return CatalogSnapshot(listings: (nativeYoutube + published).sorted(by: Self.compare), importStatus: status)
    }

    /// Re-resolve against the latest snapshot. A stale or conflicting row grants no event authority.
    /// YouTube channel tuning still requires the worker's fresh native guide and player identity checks.
    public static func resolve(_ selected: ProgramListing, in current: [ProgramListing], now: Date = .now) -> LaunchAction {
        let matches = current.filter { $0.id == selected.id && $0.provider == selected.provider }
        if matches.count > 1 { return .unresolved }
        guard let row = matches.first,
              normalize(row.title) == normalize(selected.title) else {
            if selected.matchStatus == .conflicting { return .unresolved }
            return selected.provider == .primeVideo ? .providerPage(primeSportsPage) : .unresolved
        }
        if row.matchStatus == .conflicting { return .unresolved }
        if row.expiresAt.map({ $0 <= now }) == true || row.endsAt.map({ $0 <= now }) == true {
            return row.provider == .primeVideo ? .providerPage(primeSportsPage) : .unresolved
        }
        if let startsAt = row.startsAt, startsAt > now, row.provider == .youtubeTV {
            return .unresolved
        }
        switch (row.provider, row.matchStatus, row.action) {
        case (.youtubeTV, .verified, .youtubeChannel(let id)):
            return .youtubeChannel(id: id)
        case (.primeVideo, .verified, .primeEvent(let url)):
            return GuideImport.exactPrimeURL(url).map(LaunchAction.primeEvent) ?? .unresolved
        case (.youtube, .verified, .providerPage(let url)), (.netflix, .verified, .providerPage(let url)):
            return NativeMediaDestination.canonicalURL(url, provider: row.provider).map(LaunchAction.providerPage) ?? .unresolved
        case (.primeVideo, _, .providerPage):
            return .providerPage(primeSportsPage)
        case (.youtubeTV, _, .providerPage):
            return .providerPage(youtubeLivePage)
        default:
            return .unresolved
        }
    }

    private static func reconcile(
        _ rows: [ImportedListing], nativeYoutube: [ProgramListing], now: Date, importReadable: Bool
    ) -> [ProgramListing] {
        let groups = Dictionary(grouping: rows, by: \.identity)
        return rows.map { raw in
            let observations = groups[raw.identity, default: []].filter { $0.expiresAt > now }
            let conflicting = overlapsConflict(observations)
            let match = resolveImport(raw, nativeYoutube: nativeYoutube, now: now, importReadable: importReadable,
                                      conflicting: conflicting)
            return ProgramListing(id: "import:\(raw.id)", title: raw.title, provider: raw.provider,
                channel: raw.channel, startsAt: raw.startsAt, endsAt: raw.endsAt, source: raw.source,
                observedAt: raw.observedAt, expiresAt: raw.expiresAt, action: match.action, matchStatus: match.status)
        }
    }

    private static func overlapsConflict(_ group: [ImportedListing]) -> Bool {
        Set(group.map { normalize($0.title) }).count > 1
            || Set(group.compactMap(\.startsAt)).count > 1
            || Set(group.compactMap(\.endsAt)).count > 1
            || Set(group.compactMap(\.eventURL)).count > 1
    }

    private static func resolveImport(
        _ raw: ImportedListing, nativeYoutube: [ProgramListing], now: Date, importReadable: Bool, conflicting: Bool
    ) -> (action: LaunchAction, status: MatchStatus) {
        if conflicting { return (.unresolved, .conflicting) }
        let canResolve = importReadable && raw.expiresAt > now

        switch raw.provider {
        case .youtube, .netflix:
            if canResolve, let url = raw.eventURL { return (.providerPage(url), .verified) }
            return (.unresolved, .unverified)
        case .primeVideo:
            if canResolve, let url = raw.eventURL { return (.primeEvent(url), .verified) }
            return (.providerPage(primeSportsPage), .unverified)

        case .youtubeTV:
            guard canResolve, let channel = raw.channel, let start = raw.startsAt,
                  let end = raw.endsAt, start <= now, now < end else {
                return (.providerPage(youtubeLivePage), .unverified)
            }
            let matches = Set(nativeYoutube.compactMap { listing -> String? in
                guard listing.provider == .youtubeTV, listing.matchStatus == .verified,
                      normalize(listing.title) == normalize(raw.title),
                      listing.channel.map(normalize) == normalize(channel),
                      listing.expiresAt.map({ $0 > now }) ?? false,
                      listing.startsAt.map({ $0 <= now }) ?? true,
                      listing.endsAt.map({ $0 > now }) ?? true,
                      case .youtubeChannel(let channelID) = listing.action else { return nil }
                return channelID
            })
            if matches.count > 1 { return (.unresolved, .conflicting) }
            if let id = matches.first { return (.youtubeChannel(id: id), .verified) }
            return (.providerPage(youtubeLivePage), .unverified)
        }
    }

    private static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func compare(_ first: ProgramListing, _ second: ProgramListing) -> Bool {
        if first.startsAt != second.startsAt { return (first.startsAt ?? .distantFuture) < (second.startsAt ?? .distantFuture) }
        let titleOrder = first.title.localizedStandardCompare(second.title)
        if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
        return first.id < second.id
    }
}
