import Foundation

/// The public browser routes used by ordinary YouTube and Netflix. A Netflix
/// title and an exact playback destination can identify different episodes.
public enum NativeMediaDestination: Equatable, Sendable {
    case youtube(String)
    case netflixTitle(String)
    case netflixWatch(String)

    private static let youtubeHosts: Set<String> = ["www.youtube.com", "youtube.com", "m.youtube.com"]
    private static let youtubeRecordingKeys: Set<String> = ["si", "feature", "t", "start", "list", "index", "pp", "ab_channel"]
    private static let netflixHosts: Set<String> = ["www.netflix.com", "netflix.com"]
    private static let netflixRecordingKeys: Set<String> = ["trackId", "tctx", "trkid", "s", "vlang", "clip", "locale", "fromWatch"]

    public static func home(for provider: Provider) -> URL? {
        switch provider {
        case .youtube: URL(string: "https://www.youtube.com/")
        case .netflix: URL(string: "https://www.netflix.com/browse")
        case .youtubeTV, .primeVideo: nil
        }
    }

    public static func identity(for url: URL, provider: Provider) -> Self? {
        guard let parts = safeComponents(for: url) else { return nil }
        switch provider {
        case .youtube: return youtubeIdentity(parts)
        case .netflix: return netflixIdentity(parts)
        case .youtubeTV, .primeVideo: return nil
        }
    }

    public static func canonicalURL(_ url: URL, provider: Provider) -> URL? {
        switch identity(for: url, provider: provider) {
        case .youtube(let id): URL(string: "https://www.youtube.com/watch?v=\(id)")
        case .netflixTitle(let id): URL(string: "https://www.netflix.com/title/\(id)")
        case .netflixWatch(let id): URL(string: "https://www.netflix.com/watch/\(id)")
        case nil: nil
        }
    }

    public static func playbackIdentity(_ url: URL, provider: Provider) -> String? {
        guard let parts = safeComponents(for: url) else { return nil }
        switch provider {
        case .youtube:
            guard pathSegments(parts) == ["watch"], case .youtube(let id) = youtubeIdentity(parts) else { return nil }
            return id
        case .netflix:
            guard case .netflixWatch(let id) = netflixIdentity(parts) else { return nil }
            return id
        case .youtubeTV, .primeVideo:
            return nil
        }
    }

    public static func isNavigationPage(_ url: URL, provider: Provider) -> Bool {
        guard let parts = safeComponents(for: url), let host = parts.host?.lowercased() else { return false }
        if identity(for: url, provider: provider) != nil { return true }
        let path = pathSegments(parts)
        switch provider {
        case .youtube:
            guard youtubeHosts.contains(host) else { return false }
            switch path {
            case ["results"]: return hasAllowedQuery(parts, ["search_query", "sp"])
            case [], ["feed", "subscriptions"], ["feed", "trending"]: return hasAllowedQuery(parts, ["gl", "hl", "persist_gl", "persist_hl"])
            default: return false
            }
        case .netflix:
            guard netflixHosts.contains(host) else { return false }
            if path.isEmpty || path == ["browse"] { return hasAllowedQuery(parts, ["jbv", "jbp", "trackId", "tctx", "trkid"]) }
            if path == ["search"] { return hasAllowedQuery(parts, ["q", "trackId", "tctx", "trkid"]) }
            return path.count == 3 && path.starts(with: ["browse", "genre"]) && isNetflixID(path[2])
                && hasAllowedQuery(parts, ["trackId", "tctx", "trkid"])
        case .youtubeTV, .primeVideo:
            return false
        }
    }

    private static func youtubeIdentity(_ parts: URLComponents) -> Self? {
        guard let host = parts.host?.lowercased() else { return nil }
        let path = pathSegments(parts)
        let id: String
        if youtubeHosts.contains(host), path == ["watch"] {
            guard hasAllowedQuery(parts, youtubeRecordingKeys.union(["v"])),
                  let videoID = parts.queryItems?.first(where: { $0.name == "v" })?.value else { return nil }
            id = videoID
        } else {
            guard hasAllowedQuery(parts, youtubeRecordingKeys) else { return nil }
            if host == "youtu.be", path.count == 1 {
                id = path[0]
            } else if youtubeHosts.contains(host), path.count == 2, path[0] == "shorts" {
                id = path[1]
            } else {
                return nil
            }
        }
        return matches(id, #"\A[A-Za-z0-9_-]{11}\z"#) ? .youtube(id) : nil
    }

    private static func netflixIdentity(_ parts: URLComponents) -> Self? {
        guard let host = parts.host?.lowercased(), netflixHosts.contains(host),
              hasAllowedQuery(parts, netflixRecordingKeys) else { return nil }
        var path = pathSegments(parts)
        if path.count == 3, matches(path[0], #"\A[a-z]{2}(?:-[a-z]{2})?\z"#) { path.removeFirst() }
        guard path.count == 2, isNetflixID(path[1]) else { return nil }
        switch path[0] {
        case "title": return .netflixTitle(path[1])
        case "watch": return .netflixWatch(path[1])
        default: return nil
        }
    }

    private static func safeComponents(for url: URL) -> URLComponents? {
        guard url.absoluteString.utf8.count <= 8192,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.scheme == "https",
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil else { return nil }
        return parts
    }

    private static func pathSegments(_ parts: URLComponents) -> [String] {
        let path = parts.percentEncodedPath
        if path.isEmpty || path == "/" { return [] }
        let body = path.dropFirst()
        return (body.hasSuffix("/") ? body.dropLast() : body).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    }

    private static func hasAllowedQuery(_ parts: URLComponents, _ keys: Set<String>) -> Bool {
        var seen = Set<String>()
        return (parts.queryItems ?? []).allSatisfy { item in
            keys.contains(item.name) && seen.insert(item.name).inserted && item.value != nil
        }
    }

    private static func isNetflixID(_ id: String) -> Bool {
        matches(id, #"\A[0-9]{1,16}\z"#) && id.contains { $0 != "0" }
    }

    private static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: pattern, options: .regularExpression) != nil
    }
}
