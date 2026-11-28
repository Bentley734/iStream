import Foundation

struct AnimeXResolver: Sendable {
    let http: HTTPClient
    private static let player = URL(string: "https://plyr.animex.one/e")!
    private static let sources = URL(string: "https://pp.animex.one/rest/api/sources")!

    func streams(site: AnimeSite, media: Media, episode: Int) async -> [Stream] {
        guard let id = Int(media.id), id > 0, episode > 0 else { return [] }
        let page = HTTPClient.endpoint(Self.player, [String(id), String(episode)])
        guard let html = try? await http.data(URLRequest(url: page), timeout: 8),
              let reference = Self.reference(in: String(decoding: html, as: UTF8.self), id: id, episode: episode) else { return [] }

        return await withTaskGroup(of: [Stream].self) { group in
            for (mode, language) in [("sub", media.animeOriginalLanguage), ("dub", "en")] {
                for provider in ["nero", "zuna"] {
                    group.addTask {
                        await load(site: site, reference: reference, episode: episode, mode: mode, language: language, provider: provider)
                    }
                }
            }
            var result: [Stream] = []
            for await streams in group { result.append(contentsOf: streams) }
            return result
        }
    }

    static func reference(in html: String, id: Int, episode: Int) -> String? {
        let pattern = #"\bid:"([a-z0-9-]{1,160})",anilistId:"# + String(id)
            + #"\b[^{}<>]{0,800}\bembedId:""# + String(id) + #"",epNum:"# + String(episode) + #"\b"#
        return captures(pattern, in: html).first
    }

    private func load(site: AnimeSite, reference: String, episode: Int, mode: String, language: String?, provider: String) async -> [Stream] {
        var endpoint = URLComponents(url: Self.sources, resolvingAgainstBaseURL: false)!
        endpoint.queryItems = [.init(name: "id", value: reference), .init(name: "epNum", value: String(episode)),
                               .init(name: "type", value: mode), .init(name: "providerId", value: provider)]
        guard let address = endpoint.url,
              let payload = try? await http.json(URLRequest(url: address), timeout: 8),
              let rows = payload["sources"] as? [[String: Any]] else { return [] }
        let headers = payload["headers"] as? [String: String] ?? [:]
        let referer = headers.first { $0.key.lowercased() == "referer" }.flatMap { Self.webURL($0.value) }
        let label = provider.capitalized
        var result: [Stream] = []
        for (index, row) in rows.enumerated() {
            guard let address = row["url"] as? String, let url = Self.webURL(address) else { continue }
            var request = URLRequest(url: url)
            if let referer { request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer") }
            // Confirm that the listed URL is a playlist rather than a player or error page.
            request.setValue("bytes=0-16383", forHTTPHeaderField: "Range")
            guard let data = try? await http.data(request, timeout: 8) else { continue }
            let playlist = String(decoding: data, as: UTF8.self)
            guard playlist.hasPrefix("#EXTM3U") else { continue }
            let height = Self.captures(#"(?im)^#EXT-X-STREAM-INF:[^\r\n]*\bRESOLUTION=\d+x(\d+)"#, in: playlist).compactMap(Int.init).max()
            let detail = height.map { "\($0)p · \(label)" } ?? "HLS · \(label)"
            result.append(Stream(id: "\(site.id)|\(provider)|\(mode)|\(index)", name: site.name, detail: detail,
                                 url: url, audioLanguages: language.map { [$0] } ?? [], referer: referer))
        }
        return result
    }

    private static func webURL(_ value: String) -> URL? {
        guard let url = URL(string: value), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil else { return nil }
        return url
    }

    private static func captures(_ pattern: String, in string: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: string, range: NSRange(string.startIndex..., in: string)).compactMap {
            Range($0.range(at: 1), in: string).map { String(string[$0]) }
        }
    }
}
