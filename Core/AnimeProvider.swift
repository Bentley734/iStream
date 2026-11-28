import Foundation

struct AnimeSite: Decodable, Identifiable, Sendable {
    let id: String
    let name: String
    let homepage: URL
    var path: String?
    var query: String?
    var adapter: String?

    static func load() -> [Self] {
        guard let url = Bundle.main.url(forResource: "AnimeSources", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }

    func link(title: String) -> URL {
        guard let path, let query, var parts = URLComponents(url: homepage, resolvingAgainstBaseURL: false) else { return homepage }
        parts.path = path
        parts.queryItems = [URLQueryItem(name: query, value: title)]
        return parts.url ?? homepage
    }
}

struct AnimeProvider: MediaProvider {
    var http = HTTPClient()
    let sites: [AnimeSite]
    private static let fields = """
        id title { english romaji } countryOfOrigin format status episodes nextAiringEpisode { episode }
        description(asHtml: false) startDate { year } coverImage { large } bannerImage
        """
    static let pageSize = 24

    func catalog(type: String, query: String) async throws -> [Media] {
        try await page(query: query, number: 1).items
    }

    func page(query: String, number: Int) async throws -> (items: [Media], hasMore: Bool) {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let argument = search.isEmpty ? "sort: TRENDING_DESC" : "search: $search, sort: SEARCH_MATCH"
        let definition = search.isEmpty ? "" : ", $search: String!"
        var variables: [String: Any] = ["page": number]
        if !search.isEmpty { variables["search"] = search }
        let data = try await catalogRequest("""
            query ($page: Int!\(definition)) {
                Page(page: $page, perPage: \(Self.pageSize)) {
                    pageInfo { hasNextPage }
                    media(type: ANIME, isAdult: false, \(argument)) { \(Self.fields) }
                }
            }
            """, variables: variables)
        guard let page = data["Page"] as? [String: Any],
              let entries = page["media"] as? [[String: Any]] else { throw SourceError.invalidResponse }
        return (entries.compactMap { Self.media($0, includeEpisodes: false) },
                (page["pageInfo"] as? [String: Any])?["hasNextPage"] as? Bool ?? false)
    }

    func details(_ media: Media) async throws -> Media {
        guard let id = Int(media.id), id > 0 else { throw SourceError.invalidResponse }
        let result = try await catalogRequest("""
            query ($id: Int!) { Media(id: $id, type: ANIME, isAdult: false) { \(Self.fields) } }
            """, variables: ["id": id])
        guard let row = result["Media"] as? [String: Any], let title = Self.media(row, includeEpisodes: true) else {
            throw SourceError.invalidResponse
        }
        return title
    }

    private func catalogRequest(_ query: String, variables: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: "https://graphql.anilist.co")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        let result = try await http.json(request)
        guard let data = result["data"] as? [String: Any] else { throw SourceError.invalidResponse }
        return data
    }

    private static func media(_ row: [String: Any], includeEpisodes: Bool) -> Media? {
        guard let id = row["id"] as? Int, let names = row["title"] as? [String: Any],
              let name = names["english"] as? String ?? names["romaji"] as? String else { return nil }
        let originalLanguage = ["JP": "ja", "CN": "zh", "TW": "zh", "KR": "ko"][row["countryOfOrigin"] as? String ?? ""]
        let isMovie = row["format"] as? String == "MOVIE"
        let episodeCount = row["episodes"] as? Int ?? 0
        let nextEpisode = (row["nextAiringEpisode"] as? [String: Any])?["episode"] as? Int
        let available = row["status"] as? String == "NOT_YET_RELEASED" ? 0 : (nextEpisode.map { $0 - 1 } ?? episodeCount)
        let count = includeEpisodes && !isMovie ? min(5000, max(0, available)) : 0
        let episodes = (0..<count).map { index in
            Episode(id: "anime:\(id):\(index + 1)", title: "Episode \(index + 1)", season: 1, episode: index + 1)
        }
        let description = (row["description"] as? String ?? "")
            .replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return Media(id: String(id), provider: "anime", type: isMovie ? "movie" : "series", title: name,
                     poster: ((row["coverImage"] as? [String: Any])?["large"] as? String).flatMap(URL.init(string:)),
                     summary: description, year: ((row["startDate"] as? [String: Any])?["year"] as? Int).map(String.init) ?? "",
                     episodes: episodes, backdrop: (row["bannerImage"] as? String).flatMap(URL.init(string:)),
                     animeSearchTitle: names["romaji"] as? String, animeOriginalLanguage: originalLanguage)
    }

    func streams(_ media: Media, episode: Episode?) async throws -> StreamReport {
        var combined = StreamReport()
        for await report in reports(media, episode: episode) {
            combined.streams += report.streams
            combined.messages += report.messages
        }
        return combined
    }

    func reports(_ media: Media, episode: Episode?) -> AsyncStream<StreamReport> {
        AsyncStream { continuation in
            let task = Task {
                let native = sites.filter { $0.adapter != nil }
                await withTaskGroup(of: StreamReport.self) { group in
                    for site in native {
                        group.addTask {
                            let streams = await self.resolve(site, media: media, episode: episode?.episode ?? 1)
                            return StreamReport(streams: streams, messages: streams.isEmpty ? ["\(site.name): no in-app streams found."] : [])
                        }
                    }
                    for await report in group where !Task.isCancelled { continuation.yield(report) }
                }
                if native.isEmpty && !Task.isCancelled {
                    continuation.yield(StreamReport(messages: ["No in-app Anime sources are enabled."]))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func resolve(_ site: AnimeSite, media: Media, episode: Int) async -> [Stream] {
        switch site.adapter {
        case "kotoplay": return await KotoPlayResolver(http: http).streams(site: site, media: media, episode: episode)
        case "animex": return await AnimeXResolver(http: http).streams(site: site, media: media, episode: episode)
        case "anilight": return await AniLightResolver(http: http).streams(site: site, media: media, episode: episode)
        case "animo": return await AnimoResolver(http: http).streams(site: site, media: media, episode: episode)
        default: return []
        }
    }
}
