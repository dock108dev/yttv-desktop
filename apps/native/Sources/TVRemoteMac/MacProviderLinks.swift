import Foundation
import TVRemoteCatalog
import TVRemoteCore

enum MacProviderLinks {
    typealias MediaIdentity = NativeMediaDestination

    private static let espnPage = URL(string: "https://tv.youtube.com/browse/espn-UCakwQ1jKQnYJcUMghvnp-Yw")!
    private static let userLinkPrefix = "mac:link:"
    private static let legacyESPNID = "yttv:channel:yttv:espn"

    static let builtInListings: [ProgramListing] = [
        ProgramListing(id: "mac:espn", title: "ESPN", provider: .youtubeTV, channel: "ESPN",
                       source: "YouTube TV network page", observedAt: .now,
                       action: .providerPage(espnPage), matchStatus: .unverified),
        ProgramListing(id: "mac:youtube-live", title: "YouTube TV Live Guide", provider: .youtubeTV,
                       source: "YouTube TV", observedAt: .now,
                       action: .providerPage(GuideCatalog.youtubeLivePage), matchStatus: .unverified),
        ProgramListing(id: "mac:youtube-home", title: "Browse YouTube", provider: .youtube,
                       source: "YouTube", observedAt: .now,
                       action: .providerPage(NativeMediaDestination.home(for: .youtube)!), matchStatus: .unverified),
        ProgramListing(id: "mac:netflix-home", title: "Browse Netflix", provider: .netflix,
                       source: "Netflix", observedAt: .now,
                       action: .providerPage(NativeMediaDestination.home(for: .netflix)!), matchStatus: .unverified)
    ]

    static func mediaIdentity(for url: URL, provider: Provider) -> MediaIdentity? {
        NativeMediaDestination.identity(for: url, provider: provider)
    }

    static func playbackIdentity(_ url: URL, provider: Provider) -> String? {
        NativeMediaDestination.playbackIdentity(url, provider: provider)
    }

    static func isNavigationPage(_ url: URL, provider: Provider) -> Bool {
        NativeMediaDestination.isNavigationPage(url, provider: provider)
    }

    static func makeListing(title: String, provider: Provider, rawURL: String, now: Date = .now) throws -> ProgramListing {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 300, title.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw LinkError.invalidTitle
        }
        let rawURL = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard rawURL.utf8.count <= 8192, rawURL.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let url = URL(string: rawURL), let target = validate(url, for: provider) else {
            throw LinkError.invalidURL(provider)
        }
        let action: LaunchAction = provider == .primeVideo ? .primeEvent(target) : .providerPage(target)
        return ProgramListing(id: userLinkPrefix + UUID().uuidString, title: title, provider: provider,
                              source: "Saved provider link", observedAt: now,
                              action: action, matchStatus: .unverified)
    }

    static func target(for listing: ProgramListing, in guide: [ProgramListing], now: Date = .now) throws -> URL {
        if let builtIn = builtInListings.first(where: { $0.id == listing.id && $0.provider == listing.provider }),
           case .providerPage(let url) = builtIn.action {
            return url
        }
        if listing.provider == .youtubeTV, listing.id == legacyESPNID,
           listing.title.caseInsensitiveCompare("ESPN") == .orderedSame,
           listing.action == .youtubeChannel(id: "yttv:espn") {
            return espnPage
        }

        if listing.id.hasPrefix(userLinkPrefix) {
            switch (listing.provider, listing.action) {
            case (.youtubeTV, .providerPage(let url)), (.primeVideo, .primeEvent(let url)),
                 (.youtube, .providerPage(let url)), (.netflix, .providerPage(let url)):
                if let target = validate(url, for: listing.provider) { return target }
            default:
                break
            }
            throw LinkError.invalidURL(listing.provider)
        }

        if listing.provider == .primeVideo,
           case .primeEvent(let url) = GuideCatalog.resolve(listing, in: guide, now: now),
           let target = validate(url, for: .primeVideo) {
            return target
        }
        if listing.provider == .youtube || listing.provider == .netflix,
           case .providerPage(let url) = GuideCatalog.resolve(listing, in: guide, now: now),
           let target = NativeMediaDestination.canonicalURL(url, provider: listing.provider) {
            return target
        }
        throw LinkError.providerLinkNeeded(listing.title, listing.provider)
    }

    private static func validate(_ url: URL, for provider: Provider) -> URL? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.port == nil, parts.user == nil, parts.password == nil,
              parts.fragment == nil, url.absoluteString.utf8.count <= 8192 else { return nil }
        switch provider {
        case .youtube, .netflix:
            if let media = NativeMediaDestination.canonicalURL(url, provider: provider) { return media }
            guard parts.percentEncodedQuery == nil,
                  ["", "/", "/browse", "/browse/"].contains(parts.percentEncodedPath),
                  isNavigationPage(url, provider: provider) else { return nil }
            return NativeMediaDestination.home(for: provider)
        case .primeVideo:
            let path = switch parts.host {
            case "www.primevideo.com": #"\A/detail/[A-Za-z0-9]{1,64}\z"#
            case "www.amazon.com": #"\A/gp/video/detail/[A-Za-z0-9]{1,64}\z"#
            default: ""
            }
            return !path.isEmpty && parts.percentEncodedQuery == nil && matches(parts.percentEncodedPath, path) ? url : nil
        case .youtubeTV:
            guard parts.host == "tv.youtube.com" else { return nil }
            let path = parts.percentEncodedPath
            if path == "/live" || matches(path, #"\A/browse/[A-Za-z0-9_-]{1,180}\z"#) {
                return parts.percentEncodedQuery == nil ? url : nil
            }
            let hasPathID = matches(path, #"\A/watch/[A-Za-z0-9_-]{1,180}/?\z"#)
            guard hasPathID || path == "/watch" || path == "/watch/" else { return nil }
            let identityKeys: Set<String> = ["v", "channel", "channelId"]
            var seen = Set<String>()
            for item in parts.queryItems ?? [] {
                guard seen.insert(item.name).inserted, let value = item.value else { return nil }
                if identityKeys.contains(item.name) {
                    guard matches(value, #"\A[A-Za-z0-9_-]{1,180}\z"#) else { return nil }
                } else {
                    guard ["vp", "vpp"].contains(item.name), matches(value, #"\A[A-Za-z0-9_+/=-]{1,4096}\z"#) else {
                        return nil
                    }
                }
            }
            return hasPathID || !seen.isDisjoint(with: identityKeys) ? url : nil
        }
    }

    private static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: pattern, options: .regularExpression) != nil
    }

    private enum LinkError: LocalizedError {
        case invalidTitle
        case invalidURL(Provider)
        case providerLinkNeeded(String, Provider)

        var errorDescription: String? {
            switch self {
            case .invalidTitle:
                "Enter a title for this link."
            case .invalidURL(.youtubeTV):
                "Use a YouTube TV Live Guide, network, or watch link from tv.youtube.com."
            case .invalidURL(.primeVideo):
                "Use a Prime Video title link from primevideo.com or amazon.com."
            case .invalidURL(.youtube):
                "Use a YouTube watch, Shorts, or youtu.be video link."
            case .invalidURL(.netflix):
                "Use a Netflix /title/ or /watch/ link."
            case .providerLinkNeeded(let title, let provider):
                "Add a current \(provider.label) link and replace \(title) in this setup."
            }
        }
    }
}
