import Foundation

enum MacPrimeControls {
    struct Title: Equatable {
        let host: String
        let identifier: String
    }

    static func title(_ url: URL) -> Title? {
        guard let parts = providerURL(url), let host = parts.host else { return nil }
        let components = pathComponents(parts)
        let prefix = titlePrefix(in: components, host: host)
        guard let prefix, components.count == prefix + 1,
              components[prefix].range(of: #"\A[A-Za-z0-9]{1,64}\z"#, options: .regularExpression) != nil
        else { return nil }
        let queryKeys = (parts.queryItems ?? []).map(\.name)
        // The signed-in redirect can add a tracking marker; playback instructions
        // such as trailer autoplay are a different route for this purpose.
        guard Set(queryKeys).count == queryKeys.count,
              queryKeys.allSatisfy({ $0 == "xdsso" || $0 == "ref_" }) else { return nil }
        return Title(host: host, identifier: components[prefix])
    }

    static func isNavigationPage(_ url: URL, for title: Title) -> Bool {
        guard let parts = providerURL(url), parts.host == title.host else { return false }
        if self.title(url) != nil { return true }
        var components = pathComponents(parts)
        if parts.host == "www.amazon.com" {
            guard components.starts(with: ["gp", "video"]) else { return false }
            components.removeFirst(2)
        } else if regionPrefix(components) {
            components.removeFirst(2)
        }
        return components.isEmpty || components == ["storefront"] || components == ["search"]
    }

    static func isTitlePlayLabel(_ label: String) -> Bool {
        switch label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "play", "watch", "watch live", "watch now", "resume": true
        default: false
        }
    }

    static func isPlayerLabel(_ label: String) -> Bool {
        label.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("Web Player") == .orderedSame
    }

    private static func providerURL(_ url: URL) -> URLComponents? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.port == nil, parts.user == nil, parts.password == nil,
              parts.fragment == nil, parts.host == "www.primevideo.com" || parts.host == "www.amazon.com"
        else { return nil }
        return parts
    }

    private static func pathComponents(_ parts: URLComponents) -> [String] {
        let path = parts.percentEncodedPath
        guard path.hasPrefix("/"), path != "/" else { return path == "/" ? [] : [path] }
        let body = path.dropFirst()
        return (body.hasSuffix("/") ? body.dropLast() : body).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    }

    private static func titlePrefix(in components: [String], host: String) -> Int? {
        if host == "www.amazon.com" {
            return components.starts(with: ["gp", "video", "detail"]) ? 3 : nil
        }
        if regionPrefix(components) { return components.dropFirst(2).first == "detail" ? 3 : nil }
        return components.first == "detail" ? 1 : nil
    }

    private static func regionPrefix(_ components: [String]) -> Bool {
        components.count >= 2 && components[0] == "region"
            && components[1].range(of: #"\A[a-z]{2}\z"#, options: .regularExpression) != nil
    }
}
