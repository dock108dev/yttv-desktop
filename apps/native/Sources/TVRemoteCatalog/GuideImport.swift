import Foundation
import TVRemoteCore

struct ImportedListing: Sendable {
    let id: String
    let identity: String
    let title: String
    let provider: Provider
    let channel: String?
    let startsAt: Date?
    let endsAt: Date?
    let source: String
    let observedAt: Date
    let expiresAt: Date
    let eventURL: URL?
}

enum GuideImportError: LocalizedError {
    case size
    case schema
    case listing(Int)

    var errorDescription: String? {
        switch self {
        case .size: "The listings file must be 1 MB or smaller."
        case .schema: "The listings file needs schema version 1 and at most 1,000 rows."
        case .listing(let row): "Check the identity, source and dates of listings row \(row)."
        }
    }
}

enum GuideImport {
    private static let maxBytes = 1_048_576
    private static let maxRows = 1_000

    private struct Document: Decodable {
        let schemaVersion: Int
        let listings: [Row]
    }

    private struct Row: Decodable {
        let id: String
        let matchKey: String?
        let title: String
        let provider: Provider
        let channel: String?
        let startsAt: Date?
        let endsAt: Date?
        let source: String
        let observedAt: Date
        let expiresAt: Date
        let eventURL: String?
    }

    static func read(from file: URL, now: Date) throws -> [ImportedListing] {
        try decode(readData(from: file), now: now)
    }

    static func readData(from file: URL) throws -> Data {
        var file = file
        file.removeAllCachedResourceValues()
        let fileValues = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard fileValues.isRegularFile == true, let size = fileValues.fileSize, size <= maxBytes else {
            throw GuideImportError.size
        }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        return try handle.read(upToCount: maxBytes + 1) ?? Data()
    }

    static func decode(_ data: Data, now: Date) throws -> [ImportedListing] {
        guard data.count <= maxBytes else { throw GuideImportError.size }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            let format = ISO8601DateFormatter()
            if let result = format.date(from: value) { return result }
            format.formatOptions.insert(.withFractionalSeconds)
            if let result = format.date(from: value) { return result }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected an ISO-8601 date and time.")
        }
        let document = try decoder.decode(Document.self, from: data)
        guard document.schemaVersion == 1, document.listings.count <= maxRows else { throw GuideImportError.schema }

        var seen = Set<String>()
        return try document.listings.enumerated().map { index, row in
            guard isIdentifier(row.id), seen.insert(row.id).inserted,
                  row.matchKey.map(isIdentifier) ?? true, isText(row.title, maxLength: 300),
                  isText(row.source, maxLength: 150), row.channel.map({ isText($0, maxLength: 150) }) ?? true,
                  row.observedAt <= now, row.expiresAt > row.observedAt else {
                throw GuideImportError.listing(index + 1)
            }
            if let start = row.startsAt, let end = row.endsAt, end <= start {
                throw GuideImportError.listing(index + 1)
            }
            let suppliedURL = row.eventURL.flatMap(URL.init(string:))
            let eventURL: URL? = switch row.provider {
            case .primeVideo: suppliedURL.flatMap(exactPrimeURL)
            case .youtube, .netflix: suppliedURL.flatMap { NativeMediaDestination.canonicalURL($0, provider: row.provider) }
            case .youtubeTV: nil
            }
            return ImportedListing(id: row.id, identity: "\(row.provider.rawValue):\(row.matchKey ?? row.id)",
                title: trim(row.title), provider: row.provider, channel: row.channel.map(trim), startsAt: row.startsAt,
                endsAt: row.endsAt, source: trim(row.source), observedAt: row.observedAt, expiresAt: row.expiresAt, eventURL: eventURL)
        }
    }

    static func exactPrimeURL(_ url: URL) -> URL? {
        let absolute = url.absoluteString
        let pattern = #"\Ahttps://(www\.amazon\.com/gp/video/detail|www\.primevideo\.com/detail)/[A-Za-z0-9]{1,64}\z"#
        guard absolute.range(of: pattern, options: .regularExpression) != nil else { return nil }
        return url
    }

    private static func isIdentifier(_ value: String) -> Bool {
        value.range(of: #"\A[A-Za-z0-9_-]{1,150}\z"#, options: .regularExpression) != nil
    }

    private static func isText(_ value: String, maxLength: Int) -> Bool {
        value.count <= maxLength && !trim(value).isEmpty && value.rangeOfCharacter(from: .controlCharacters) == nil
    }

    private static func trim(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
