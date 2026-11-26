import Foundation
import Testing
import TVRemoteCore
@testable import TVRemoteMac

@Test func providerLinksAllowOrdinaryWatchAndTitlePages() throws {
    let youtube = try MacProviderLinks.makeListing(title: "  Example airing  ", provider: .youtubeTV,
        rawURL: "https://tv.youtube.com/watch/eXample_ID0?vp=abc%3D")
    #expect(youtube.title == "Example airing")
    #expect(youtube.matchStatus == .unverified)
    #expect(try MacProviderLinks.target(for: youtube, in: []).absoluteString ==
        "https://tv.youtube.com/watch/eXample_ID0?vp=abc%3D")

    let primeURL = "https://www.amazon.com/gp/video/detail/B0EXAMPLE0"
    let prime = try MacProviderLinks.makeListing(title: "Example movie", provider: .primeVideo, rawURL: primeURL)
    #expect(prime.matchStatus == .unverified)
    #expect(try MacProviderLinks.target(for: prime, in: []).absoluteString == primeURL)
}

@Test func providerLinksRejectUnsafeDomainsAndUnsupportedRoutes() {
    for url in [
        "http://tv.youtube.com/live", "https://tv.youtube.com.example.org/live",
        "https://tv.youtube.com@www.example.org/live", "https://someone@tv.youtube.com/live",
        "https://tv.youtube.com:443/live", "https://tv.youtube.com/live#watch",
        "https://tv.youtube.com/watch/%2e%2e", "https://tv.youtube.com/watch?id=EXAMPLE",
        "https://tv.youtube.com/watch/EXAMPLE?redirect=https%3A%2F%2Fexample.org",
        "https://tv.youtube.com/watch?v=EXAMPLE&v=DIFFERENT", "https://tv.youtube.com/watch?vp=abcdef",
        "https://www.primevideo.com/detail/EXAMPLE"
    ] {
        #expect(throws: (any Error).self) {
            try MacProviderLinks.makeListing(title: "Example", provider: .youtubeTV, rawURL: url)
        }
    }
    for url in [
        "https://www.primevideo.com/sports", "https://www.amazon.com/dp/EXAMPLE",
        "https://www.primevideo.com/detail/EXAMPLE?ref_=unrecognized", "https://tv.youtube.com/live"
    ] {
        #expect(throws: (any Error).self) {
            try MacProviderLinks.makeListing(title: "Example", provider: .primeVideo, rawURL: url)
        }
    }
}

@Test func migrateLegacyPrimaryESPNChannelToOfficialNetworkPage() throws {
    let legacy = ProgramListing(id: "yttv:channel:yttv:espn", title: "ESPN", provider: .youtubeTV,
                                source: "YouTube TV", observedAt: .now,
                                action: .youtubeChannel(id: "yttv:espn"), matchStatus: .verified)
    let alternate = ProgramListing(id: legacy.id + ":alternate", title: "ESPN", provider: .youtubeTV,
                                    source: "YouTube TV", observedAt: .now,
                                    action: .youtubeChannel(id: "yttv:espn:alternate"), matchStatus: .verified)
    let espn = try #require(MacProviderLinks.builtInListings.first { $0.title == legacy.title })
    #expect(try MacProviderLinks.target(for: legacy, in: []) == MacProviderLinks.target(for: espn, in: []))
    #expect(try MacProviderLinks.target(for: espn, in: []).path.hasPrefix("/browse/espn-"))
    #expect(throws: (any Error).self) { try MacProviderLinks.target(for: alternate, in: []) }
}

@Test func importedPrimeLinkStillRequiresCurrentVerifiedCatalogEntry() throws {
    let now = Date(timeIntervalSince1970: 1_000)
    let url = try #require(URL(string: "https://www.primevideo.com/detail/EXAMPLE"))
    let listing = ProgramListing(id: "import:example", title: "Example", provider: .primeVideo,
                                 source: "Public catalog", observedAt: now,
                                 expiresAt: now.addingTimeInterval(10), action: .primeEvent(url), matchStatus: .verified)
    #expect(try MacProviderLinks.target(for: listing, in: [listing], now: now) == url)
    #expect(throws: (any Error).self) { try MacProviderLinks.target(for: listing, in: [], now: now) }
    #expect(throws: (any Error).self) {
        try MacProviderLinks.target(for: listing, in: [listing], now: now.addingTimeInterval(11))
    }
}

@Test func youtubeShareAndShortsLinksSaveTheExactWatchDestination() throws {
    for rawURL in [
        "https://www.youtube.com/watch?v=abc_DEF-123&list=PL123&index=3",
        "https://youtu.be/abc_DEF-123?si=share-token&t=15",
        "https://m.youtube.com/shorts/abc_DEF-123?feature=share"
    ] {
        let saved = try MacProviderLinks.makeListing(title: "Video", provider: .youtube, rawURL: rawURL)
        let encoded = try JSONEncoder().encode(saved)
        let decoded = try JSONDecoder().decode(ProgramListing.self, from: encoded)
        let target = try MacProviderLinks.target(for: decoded, in: [])
        #expect(target.absoluteString == "https://www.youtube.com/watch?v=abc_DEF-123")
        #expect(MacProviderLinks.playbackIdentity(target, provider: .youtube) == "abc_DEF-123")
    }
    let incomingShorts = try #require(URL(string: "https://www.youtube.com/shorts/abc_DEF-123"))
    #expect(MacProviderLinks.playbackIdentity(incomingShorts, provider: .youtube) == nil)
    let youtubeTV = try #require(URL(string: "https://tv.youtube.com/watch?v=abc_DEF-123"))
    #expect(MacProviderLinks.playbackIdentity(youtubeTV, provider: .youtube) == nil)
}

@Test func netflixTitleDoesNotClaimPlaybackIdentity() throws {
    let title = try MacProviderLinks.makeListing(title: "Series", provider: .netflix,
        rawURL: "https://www.netflix.com/us/title/88001234?trackId=42&tctx=share")
    let watch = try MacProviderLinks.makeListing(title: "Episode", provider: .netflix,
        rawURL: "https://www.netflix.com/watch/88001235?trackId=42")
    let titleURL = try MacProviderLinks.target(for: title, in: [])
    let watchURL = try MacProviderLinks.target(for: watch, in: [])
    #expect(titleURL.absoluteString == "https://www.netflix.com/title/88001234")
    #expect(watchURL.absoluteString == "https://www.netflix.com/watch/88001235")
    #expect(MacProviderLinks.mediaIdentity(for: titleURL, provider: .netflix) == .netflixTitle("88001234"))
    #expect(MacProviderLinks.playbackIdentity(titleURL, provider: .netflix) == nil)
    #expect(MacProviderLinks.playbackIdentity(watchURL, provider: .netflix) == "88001235")
    #expect(MacProviderLinks.isNavigationPage(titleURL, provider: .netflix))
}

@Test func ordinaryVideoLinksRejectUnsafeOriginsAmbiguousIDsAndAccountRoutes() throws {
    for (provider, rawURL) in [
        (Provider.youtube, "https://www.youtube.com/watch?v=abc_DEF-123&v=def_ABC-123"),
        (.youtube, "https://www.youtube.com/watch?v=abc_DEF-123&autoplay=1"),
        (.youtube, "https://youtu.be/abc_DEF-123/extra"),
        (.youtube, "https://www.youtube.com.evil.invalid/watch?v=abc_DEF-123"),
        (.youtube, "https://www.youtube.com/redirect?q=https://evil.invalid"),
        (.netflix, "https://netflix.com.evil.invalid/watch/88001234"),
        (.netflix, "https://you@www.netflix.com/watch/88001234"),
        (.netflix, "https://www.netflix.com:443/watch/88001234"),
        (.netflix, "https://www.netflix.com/watch/%2E%2E/88001234"),
        (.netflix, "https://www.netflix.com/watch/88001234?autoplay=true"),
        (.netflix, "https://www.netflix.com/login?nextpage=/browse"),
        (.netflix, "https://www.netflix.com/YourAccount")
    ] {
        let url = try #require(URL(string: rawURL))
        #expect(!MacProviderLinks.isNavigationPage(url, provider: provider))
        #expect(MacProviderLinks.playbackIdentity(url, provider: provider) == nil)
        #expect(throws: (any Error).self) {
            try MacProviderLinks.makeListing(title: "Video", provider: provider, rawURL: rawURL)
        }
    }
    let netflixHome = try #require(MacProviderLinks.builtInListings.first { $0.provider == .netflix })
    let youtubeHome = try #require(MacProviderLinks.builtInListings.first { $0.provider == .youtube })
    #expect(try MacProviderLinks.target(for: netflixHome, in: []).absoluteString == "https://www.netflix.com/browse")
    #expect(try MacProviderLinks.target(for: youtubeHome, in: []).absoluteString == "https://www.youtube.com/")
}
