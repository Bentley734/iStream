import Foundation

struct FlicxResolver: WebsiteResolver {
    var http = HTTPClient()
    private static let site = URL(string: "https://fli.cx")!

    static func imdbID(for media: Media) -> String? {
        [media.imdbID, media.id].compactMap { $0 }.first { id in
            id.range(of: #"^tt[0-9]{7,12}$"#, options: .regularExpression) != nil
        }
    }

    func streams(_ media: Media, episode: Episode?) async throws -> StreamReport {
        guard let imdbID = Self.imdbID(for: media),
              media.type == "movie" || (media.type == "series" && episode != nil) else {
            throw SourceError.invalidResponse
        }
        let episode = media.type == "series" ? episode : nil
        let endpoint = HTTPClient.endpoint(Self.site, ["api", "sources", imdbID])
        var url = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        if let episode {
            url.queryItems = [.init(name: "s", value: String(episode.season)),
                              .init(name: "e", value: String(episode.episode))]
        }
        let response = try await http.json(url.url!)
        return try Self.parse(response, imdbID: imdbID, episode: episode)
    }

    static func parse(_ response: [String: Any], imdbID: String, episode: Episode?) throws -> StreamReport {
        guard response["imdb"] as? String == imdbID,
              response["season"] as? Int == episode?.season,
              response["episode"] as? Int == episode?.episode,
              let sources = response["sources"] as? [[String: Any]] else {
            throw SourceError.invalidResponse
        }
        for source in sources {
            guard source["group"] as? String == "dedicated", source["kind"] as? String == "hls",
                  source["has"] as? Bool == true, let path = source["src"] as? String,
                  let url = URL(string: path, relativeTo: site)?.absoluteURL, url.scheme == "https",
                  url.port == nil, url.user == nil, url.password == nil, url.pathExtension == "m3u8",
                  (url.host == site.host && url.path.hasPrefix("/api/s/")) ||
                    (url.host == "s.fli.cx" && url.path.hasPrefix("/s/")) else { continue }
            let quality = source["quality"] as? String ?? "HLS"
            return StreamReport(streams: [Stream(id: "flicx:dedicated", name: "Flicx", detail: quality, url: url,
                                                  audioLanguages: AudioLanguage.tags(source))])
        }
        return StreamReport(messages: ["Flicx: no dedicated stream found."])
    }
}
