import Foundation
import Testing
@testable import TVRemoteMac

@MainActor
struct MacBrowserPlaybackTests {
    @Test func exactVideoControlsRequireTheSameWatchIdentity() throws {
        let saved = try #require(URL(string: "https://www.youtube.com/watch?v=DemoVideo01"))
        let other = try #require(URL(string: "https://www.youtube.com/watch?v=DemoVideo02"))
        let shortLink = try #require(URL(string: "https://youtu.be/DemoVideo01"))
        #expect(MacBrowser.playbackIdentity(in: saved, destination: saved, provider: .youtube) == "DemoVideo01")
        #expect(MacBrowser.playbackIdentity(in: other, destination: saved, provider: .youtube) == nil)
        #expect(MacBrowser.playbackIdentity(in: other, destination: shortLink, provider: .youtube) == nil)
        #expect(MacBrowser.playbackIdentity(in: saved, destination: saved, provider: .netflix) == nil)
    }

    @Test func anOwnedBrowseOrTitlePageCanReachAPlayer() throws {
        let youtubeHome = try #require(URL(string: "https://www.youtube.com/"))
        let youtubeWatch = try #require(URL(string: "https://www.youtube.com/watch?v=DemoVideo01"))
        #expect(MacBrowser.playbackIdentity(in: youtubeWatch, destination: youtubeHome, provider: .youtube) == "DemoVideo01")

        let title = try #require(URL(string: "https://www.netflix.com/title/12345678"))
        let episode = try #require(URL(string: "https://www.netflix.com/watch/87654321"))
        let signIn = try #require(URL(string: "https://www.netflix.com/login"))
        #expect(MacBrowser.playbackIdentity(in: episode, destination: title, provider: .netflix) == "87654321")
        #expect(MacBrowser.playbackIdentity(in: title, destination: title, provider: .netflix) == nil)
        #expect(MacBrowser.playbackIdentity(in: signIn, destination: title, provider: .netflix) == nil)
        #expect(MacBrowser.playbackIdentity(in: episode, destination: signIn, provider: .netflix) == nil)
    }
}
