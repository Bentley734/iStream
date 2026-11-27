import Foundation

struct JSONWebsiteResolver: TMDBWebsiteResolver {
    let id: String
    let name: String
    let endpoint: URL
    var http = HTTPClient()
    var companion: WebsiteSource? = nil
    func streams(tmdbID: Int, type: String, episode: Episode?) async throws -> StreamReport {
        var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        let kind = type == "series" ? (id == "nova" ? "show" : "tv") : "movie"
        parts.queryItems = [URLQueryItem(name: "tmdbId", value: String(tmdbID)), URLQueryItem(name: "type", value: kind)]
        if type == "series" {
            guard let episode else { throw SourceError.invalidResponse }
            parts.queryItems! += [URLQueryItem(name: "season", value: String(episode.season)), URLQueryItem(name: "episode", value: String(episode.episode))]
        }
        let json = try await http.json(parts.url!)
        guard let companion else { return try Self.parse(json, id: id, name: name, origin: endpoint) }
        var report = StreamReport()
        for (feedID, feedName) in [(id, name), (companion.id, companion.name)] {
            do { report.merge(try Self.parse(json, id: feedID, name: feedName, origin: endpoint)) }
            catch { report.merge(StreamReport(messages: ["\(feedName): \(error.localizedDescription)"])) }
        }
        return report
    }
    private static func headersSupported(_ item: [String: Any], url: URL, origin: URL, id: String) -> Bool {
        let headers = item["headers"] as? [String: String] ?? [:]
        if headers.isEmpty { return true }
        // Cineruv returns the upstream request headers beside an already-rewritten media proxy URL.
        // Its server applies these headers; the native client should not forward them to the proxy.
        return ["cineruv", "cinejoy"].contains(id) && item["requiresProxy"] as? Bool == true &&
            url.scheme == "https" && url.host == origin.host && url.port == origin.port &&
            url.path.hasPrefix("/api/proxy/") && headers.keys.allSatisfy { ["referer", "origin", "user-agent"].contains($0.lowercased()) }
    }
    static func parse(_ json: [String: Any], id: String, name: String, origin: URL) throws -> StreamReport {
        var raw: [[String: Any]]
        let providers = json["allProviders"] as? [String: Any] ?? [:]
        let cinejoy = providers["cinejoy"] as? [[String: Any]] ?? []
        if id == "cinejoy" {
            raw = cinejoy
        } else if id == "cineruv" {
            guard let primary = json["primarySources"] as? [[String: Any]] else { throw SourceError.invalidResponse }
            let cinejoyURLs = Set(cinejoy.compactMap { ($0["url"] as? String).flatMap { URL(string: $0, relativeTo: origin)?.absoluteURL } })
            raw = primary
            for key in providers.keys.sorted() where key != "cinejoy" { raw += providers[key] as? [[String: Any]] ?? [] }
            raw.removeAll { item in
                guard let value = item["url"] as? String, let url = URL(string: value, relativeTo: origin)?.absoluteURL else { return false }
                return cinejoyURLs.contains(url)
            }
        } else {
            guard let sources = json["sources"] as? [[String: Any]] else { throw SourceError.invalidResponse }
            raw = sources
        }
        var seen = Set<URL>()
        let streams: [Stream] = raw.enumerated().compactMap { index, item in
            guard let string = item["url"] as? String, !string.isEmpty,
                  let url = URL(string: string, relativeTo: origin)?.absoluteURL,
                  ["https", "http"].contains(url.scheme), url.host != nil, url.user == nil, url.password == nil,
                  id != "cinejoy" || (url.scheme == "https" && (item["type"] as? String)?.lowercased() == "hls"),
                  !["iframe", "embed", "torrent"].contains(item["type"] as? String ?? ""),
                  headersSupported(item, url: url, origin: origin, id: id),
                  seen.insert(url).inserted else { return nil }
            let label = item["name"] as? String ?? item["providerName"] as? String ?? item["provider"] as? String ?? "Stream \(index + 1)"
            let quality = item["quality"] as? String ?? item["type"] as? String ?? "Stream"
            return Stream(id: "\(id):\(index)", name: name + " · " + label,
                          detail: quality, url: url, priority: item["requiresProxy"] as? Bool == true ? 1 : 0,
                          audioLanguages: AudioLanguage.tags(item, labels: [label, quality]))
        }
        return StreamReport(streams: streams, messages: streams.isEmpty ? ["\(name): no compatible streams found."] : [])
    }
}
