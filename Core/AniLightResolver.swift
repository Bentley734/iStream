import Foundation

struct AniLightResolver: Sendable {
    let http: HTTPClient
    private static let api = URL(string: "https://api.anilight.live/api")!

    func streams(site: AnimeSite, media: Media, episode: Int) async -> [Stream] {
        guard let id = Int(media.id), id > 0, episode > 0 else { return [] }
        var session = URLRequest(url: Self.api.appendingPathComponent("sources/session"))
        session.httpMethod = "POST"
        session.setValue("application/json", forHTTPHeaderField: "Content-Type")
        session.httpBody = Data("{}".utf8)
        guard let credentials = try? await http.json(session, timeout: 8),
              let token = credentials["sessionToken"] as? String, !token.isEmpty else { return [] }

        async let sub = sources(site: site, id: id, episode: episode, mode: "sub", language: media.animeOriginalLanguage, token: token)
        async let dub = sources(site: site, id: id, episode: episode, mode: "dub", language: "en", token: token)
        return await sub + dub
    }

    private func sources(site: AnimeSite, id: Int, episode: Int, mode: String, language: String?, token: String) async -> [Stream] {
        var endpoint = URLComponents(url: Self.api.appendingPathComponent("sources"), resolvingAgainstBaseURL: false)!
        endpoint.queryItems = [.init(name: "id", value: String(id)), .init(name: "episode", value: String(episode)),
                               .init(name: "language", value: mode)]
        guard let url = endpoint.url else { return [] }
        var request = URLRequest(url: url)
        request.setValue(token, forHTTPHeaderField: "x-source-session")
        guard let payload = try? await http.json(request, timeout: 8) else { return [] }
        return Self.parse(payload, site: site, id: id, language: language, mode: mode)
    }

    static func parse(_ payload: [String: Any], site: AnimeSite, id: Int, language: String?, mode: String = "sub") -> [Stream] {
        guard payload["animeId"] as? Int == id, let rows = payload["sources"] as? [[String: Any]] else { return [] }
        var seen = Set<URL>()
        return rows.enumerated().flatMap { index, row -> [Stream] in
            guard let kind = (row["type"] as? String)?.lowercased(), ["mp4", "hls", "m3u8"].contains(kind) else { return [] }
            let values = (row["url"] as? [String]) ?? (row["url"] as? String).map { [$0] } ?? []
            let quality = row["quality"] as? String ?? ""
            let format = kind == "mp4" ? "MP4" : "HLS"
            let detail = quality.range(of: #"^(?:[0-9]{3,4}p|[248]K)$"#, options: [.regularExpression, .caseInsensitive]) != nil
                ? "\(quality) · \(format)" : format
            guard let url = values.lazy.compactMap({ playbackURL($0, allowOpaque: kind == "mp4") }).first, seen.insert(url).inserted else { return [] }
            return [Stream(id: "\(site.id)|\(mode)|\(kind)|\(quality)|\(index)", name: site.name,
                           detail: detail, url: url,
                           audioLanguages: language.map { [$0] } ?? [], fileExtension: kind == "mp4" ? "mp4" : nil)]
        }
    }

    private static func playbackURL(_ value: String, allowOpaque: Bool) -> URL? {
        if let url = URL(string: value), url.scheme != nil {
            guard url.scheme == "https", url.host != nil, url.user == nil, url.password == nil else { return nil }
            return url
        }
        // The API returns opaque media references as well as complete URLs.
        guard allowOpaque, value.count <= 4096,
              value.range(of: #"^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else { return nil }
        return Self.api.appendingPathComponent("lb/e").appendingPathComponent(value)
    }
}
