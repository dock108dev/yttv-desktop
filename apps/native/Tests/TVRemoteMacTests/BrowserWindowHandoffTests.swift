import Foundation
import Testing
@testable import TVRemoteMac

@MainActor
@Test func browserHandoffReleasesOnlyOneRedirectAfterPreparation() async throws {
    let destination = try #require(URL(string: "https://www.netflix.com/title/88001234"))
    let handoff = try BrowserWindowHandoff(destination: destination)
    let local = try await handoff.start()
    defer { handoff.stop() }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 3
    let session = URLSession(configuration: configuration, delegate: NoExternalRedirects(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }

    #expect(local.host == "127.0.0.1")
    let (preparation, initial) = try await session.data(from: local)
    #expect((initial as? HTTPURLResponse)?.statusCode == 200)
    let preparationText = String(decoding: preparation, as: UTF8.self)
    #expect(preparationText.contains(handoff.title))
    #expect(!preparationText.contains(destination.absoluteString))
    #expect(!handoff.didRedirect)

    let (_, unavailable) = try await session.data(from: local.deletingLastPathComponent().appending(path: "unrecognized"))
    #expect((unavailable as? HTTPURLResponse)?.statusCode == 404)

    let redirect = Task { try await handoff.redirect() }
    defer { redirect.cancel() }
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    var delivered: HTTPURLResponse?
    repeat {
        let (_, response) = try await session.data(from: local)
        let http = try #require(response as? HTTPURLResponse)
        if http.statusCode != 200 { delivered = http; break }
        try await Task.sleep(for: .milliseconds(25))
    } while ContinuousClock.now < deadline
    let response = try #require(delivered)
    #expect(response.statusCode == 303)
    #expect(response.value(forHTTPHeaderField: "Location") == destination.absoluteString)
    try await redirect.value
    #expect(handoff.didRedirect)

    let (_, consumed) = try await session.data(from: local)
    #expect((consumed as? HTTPURLResponse)?.statusCode == 410)
}

private final class NoExternalRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
