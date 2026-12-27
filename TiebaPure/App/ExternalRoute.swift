import Foundation

/// Destination parsed from an externally supplied link: the custom
/// tiebapure:// scheme or a validated tieba.baidu.com HTTPS URL.
enum ExternalRoute: Equatable, Identifiable {
    private static let maximumForumNameCharacters = 100

    case thread(id: Int64, postID: UInt64?)
    case forum(name: String)

    var id: String {
        switch self {
        case let .thread(id, postID):
            return "thread-\(id)-\(postID.map(String.init) ?? "")"
        case let .forum(name):
            return "forum-\(name)"
        }
    }

    /// Accepted shapes:
    /// - tiebapure://thread/<id>[?pid=<postID>]
    /// - tiebapure://forum/<名字> and tiebapure://forum?kw=<名字>
    /// - tiebapure://open?url=<percent-encoded HTTPS tieba.baidu.com URL>
    /// - https://tieba.baidu.com/p/<id>[?pid=…] (including *.tieba.baidu.com)
    /// - https://tieba.baidu.com/f?kw=<名字>
    static func parse(_ url: URL) -> ExternalRoute? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        switch components.scheme?.lowercased() {
        case "tiebapure":
            return parseCustomScheme(components)
        case "https":
            return parseWebURL(components)
        default:
            return nil
        }
    }

    /// Wraps a supported Tieba webpage in the app's custom URL scheme. This is
    /// shared with the Safari Action Extension so unsupported or deceptive
    /// hosts never reach the containing app.
    static func importURL(forWebURL url: URL) -> URL? {
        guard url.scheme?.lowercased() == "https", let route = parse(url) else {
            return nil
        }

        // Only the destination belongs in the custom scheme. A shared web page
        // may also contain unrelated query parameters and a private fragment.
        var page = URLComponents()
        page.scheme = "https"
        page.host = "tieba.baidu.com"
        switch route {
        case let .thread(id, postID):
            page.path = "/p/\(id)"
            if let postID {
                page.queryItems = [URLQueryItem(name: "pid", value: String(postID))]
            }
        case let .forum(name):
            page.path = "/f"
            page.queryItems = [URLQueryItem(name: "kw", value: name)]
        }
        guard let destination = page.string else { return nil }

        var components = URLComponents()
        components.scheme = "tiebapure"
        components.host = "open"
        components.queryItems = [URLQueryItem(name: "url", value: destination)]
        return components.url
    }

    private static func parseCustomScheme(_ components: URLComponents) -> ExternalRoute? {
        guard components.user == nil, components.password == nil, components.port == nil else {
            return nil
        }
        let pathParts = components.path.split(separator: "/").map(String.init)
        switch components.host?.lowercased() {
        case "thread":
            guard pathParts.count == 1, let idText = pathParts.first,
                  let id = positiveDecimal(idText) else {
                return nil
            }
            return .thread(id: id, postID: queryPostID(components))
        case "forum":
            guard pathParts.count <= 1 else { return nil }
            // The legacy custom path may be a display name. A kw value is
            // already a protocol identifier, even when it ends in 吧.
            if let label = pathParts.first {
                let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
                return forumRoute(name: name.hasSuffix("吧") ? String(name.dropLast()) : name)
            }
            return forumRoute(name: queryValue(components, name: "kw") ?? "")
        case "open":
            guard let nested = queryValue(components, name: "url"),
                  let nestedURL = URL(string: nested),
                  let nestedComponents = URLComponents(url: nestedURL, resolvingAgainstBaseURL: false) else {
                return nil
            }
            return parseWebURL(nestedComponents)
        default:
            return nil
        }
    }

    private static func parseWebURL(_ components: URLComponents) -> ExternalRoute? {
        guard components.scheme?.lowercased() == "https",
              components.user == nil,
              components.password == nil,
              components.port == nil || components.port == 443,
              let host = components.host?.lowercased(),
              host == "tieba.baidu.com" || host.hasSuffix(".tieba.baidu.com") else {
            return nil
        }
        let pathParts = components.percentEncodedPath.split(separator: "/").map(String.init)
        if pathParts.count == 2, pathParts[0] == "p",
           let id = positiveDecimal(pathParts[1]) {
            return .thread(id: id, postID: queryPostID(components))
        }
        if pathParts == ["f"] || pathParts.isEmpty,
           let keyword = queryValue(components, name: "kw") {
            return forumRoute(name: keyword)
        }
        return nil
    }

    private static func forumRoute(name: String) -> ExternalRoute? {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalized.isEmpty == false,
              normalized.count <= maximumForumNameCharacters,
              normalized.rangeOfCharacter(from: .controlCharacters) == nil,
              !normalized.contains("/"), !normalized.contains("\\") else { return nil }
        return .forum(name: normalized)
    }

    private static func positiveDecimal(_ value: String) -> Int64? {
        guard value.utf8.allSatisfy({ (48...57).contains($0) }),
              let id = Int64(value), id > 0 else { return nil }
        return id
    }

    private static func queryPostID(_ components: URLComponents) -> UInt64? {
        let targets = components.queryItems?.filter { $0.name == "pid" || $0.name == "post_id" }
        guard targets?.count == 1, let value = targets?.first?.value,
              let id = positiveDecimal(value) else { return nil }
        return UInt64(id)
    }

    private static func queryValue(_ components: URLComponents, name: String) -> String? {
        let matching = components.queryItems?.filter { $0.name == name }
        return matching?.count == 1 ? matching?.first?.value : nil
    }
}
