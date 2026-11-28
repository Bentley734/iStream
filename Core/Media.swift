import Foundation

struct Media: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let provider: String
    let type: String
    let title: String
    var poster: URL?
    var summary: String = ""
    var year: String = ""
    var episodes: [Episode] = []
    var tmdbID: Int? = nil
    var imdbID: String? = nil
    var backdrop: URL? = nil
    var plex: PlexReference? = nil
    var animeSearchTitle: String? = nil
    var animeOriginalLanguage: String? = nil
    var key: String { "\(provider)|\(plex?.serverID ?? "")|\(type)|\(id)" }
}
struct Episode: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let season: Int
    let episode: Int
    var plexRatingKey: String? = nil
}
struct Stream: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let detail: String
    let url: URL
    var priority: Int = 0
    var audioLanguages: [String] = []
    var referer: URL? = nil
    var fileExtension: String? = nil

    var downloadableExtension: String? {
        guard url.scheme == "https", url.host != nil, url.user == nil, url.password == nil else { return nil }
        let ext = (fileExtension ?? url.pathExtension).lowercased()
        return ["mp4", "m4v", "mov", "mkv", "webm", "avi", "mpg", "mpeg"].contains(ext) ? ext : nil
    }
}
struct Addon: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let manifest: URL
    let types: [String]
    let prefixes: [String]?
    var enabled: Bool = true
    var supportsStreams: Bool
}
struct StreamReport: Sendable {
    var streams: [Stream] = []
    var messages: [String] = []
}
enum SourceError: LocalizedError {
    case invalidURL, http(Int), invalidResponse, incompatibleAddon
    var errorDescription: String? {
        switch self {
        case .invalidURL: "Enter a valid HTTPS manifest URL."
        case .http(let status): "The source returned HTTP \(status). Try again later."
        case .invalidResponse: "The source returned an unexpected response."
        case .incompatibleAddon: "This add-on does not offer movie or series streams."
        }
    }
}

protocol MediaProvider: Sendable {
    func catalog(type: String, query: String) async throws -> [Media]
    func details(_ media: Media) async throws -> Media
    func streams(_ media: Media, episode: Episode?) async throws -> StreamReport
}

struct HTTPClient: Sendable {
    var session: URLSession = .shared
    func json(_ url: URL) async throws -> [String: Any] {
        try await json(URLRequest(url: url))
    }
    func json(_ input: URLRequest, timeout: TimeInterval = 25) async throws -> [String: Any] {
        let data = try await data(input, timeout: timeout)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw SourceError.invalidResponse }
        return object
    }
    func data(_ input: URLRequest, timeout: TimeInterval) async throws -> Data {
        var request = input
        request.timeoutInterval = timeout
        request.setValue("iStream/0.1", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.streamData(for: request)
        guard let response = response as? HTTPURLResponse else { throw SourceError.invalidResponse }
        guard (200..<300).contains(response.statusCode) else { throw SourceError.http(response.statusCode) }
        return data
    }
    static func endpoint(_ root: URL, _ components: [String]) -> URL {
        components.reduce(root) { $0.appendingPathComponent($1) }
    }
}

struct AddonProvider: MediaProvider {
    var http = HTTPClient()
    var addons: [Addon]
    let metadata = URL(string: "https://v3-cinemeta.strem.io")!

    static func manifestURL(_ input: String) throws -> URL {
        let normalized = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "stremio://", with: "https://")
        guard let url = URL(string: normalized), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.lastPathComponent == "manifest.json" else { throw SourceError.invalidURL }
        return url
    }
    func install(_ input: String) async throws -> Addon {
        let url = try Self.manifestURL(input)
        let json = try await http.json(url)
        guard let id = json["id"] as? String, let name = json["name"] as? String,
              let types = json["types"] as? [String] else { throw SourceError.invalidResponse }
        let resources = json["resources"] as? [Any] ?? []
        let streamResource = resources.contains { resource in
            (resource as? String == "stream") || ((resource as? [String: Any])?["name"] as? String == "stream")
        }
        guard streamResource, types.contains(where: { ["movie", "series"].contains($0) }) else { throw SourceError.incompatibleAddon }
        return Addon(id: id, name: name, manifest: url, types: types,
                     prefixes: json["idPrefixes"] as? [String], supportsStreams: true)
    }
    func catalog(type: String, query: String) async throws -> [Media] {
        try await catalog(type: type, query: query, movieCategory: .all)
    }

    func catalog(type: String, query: String, movieCategory: MovieCategory) async throws -> [Media] {
        let base = HTTPClient.endpoint(metadata, ["catalog", type, "top"])
        let category = type == "movie" && query.isEmpty ? movieCategory : .all
        if category == .christmas { return try await christmasMovies() }

        let extra = query.isEmpty ? category.genre.map { ("genre", $0) } : ("search", query)
        guard let (name, value) = extra else {
            return try await loadCatalog(base.appendingPathExtension("json"))
        }
        // Encode the value separately from the add-on extra syntax.
        guard let encoded = value.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let url = URL(string: base.absoluteString + "/\(name)=\(encoded).json") else { throw SourceError.invalidURL }
        return try await loadCatalog(url)
    }

    private func christmasMovies() async throws -> [Media] {
        let ids = MovieCategory.christmasMovieIDs
        let movies = await withTaskGroup(of: Media?.self, returning: [String: Media].self) { group in
            for id in ids {
                group.addTask {
                    let item = Media(id: id, provider: "addons", type: "movie", title: "")
                    return try? await details(item)
                }
            }
            var result: [String: Media] = [:]
            for await movie in group {
                if let movie { result[movie.id] = movie }
            }
            return result
        }
        try Task.checkCancellation()
        guard !movies.isEmpty else { throw SourceError.invalidResponse }
        return ids.compactMap { movies[$0] }
    }
    private func loadCatalog(_ url: URL) async throws -> [Media] {
        let json = try await http.json(url)
        guard let metas = json["metas"] as? [[String: Any]] else { throw SourceError.invalidResponse }
        return metas.compactMap(Self.media)
    }
    static func media(_ json: [String: Any]) -> Media? {
        guard let id = json["id"] as? String, let name = json["name"] as? String, let type = json["type"] as? String else { return nil }
        let videos = json["videos"] as? [[String: Any]] ?? []
        let episodes: [Episode] = videos.compactMap { v in
            guard let id = v["id"] as? String, let season = v["season"] as? Int, let episode = v["episode"] as? Int else { return nil }
            return Episode(id: id, title: v["title"] as? String ?? "Episode \(episode)", season: season, episode: episode)
        }.sorted { ($0.season, $0.episode) < ($1.season, $1.episode) }
        return Media(id: id, provider: "addons", type: type, title: name,
                     poster: (json["poster"] as? String).flatMap(URL.init(string:)),
                     summary: json["description"] as? String ?? "", year: json["releaseInfo"] as? String ?? "", episodes: episodes,
                     tmdbID: json["moviedb_id"] as? Int ?? (json["moviedb_id"] as? String).flatMap(Int.init),
                     imdbID: json["imdb_id"] as? String ?? id, backdrop: (json["background"] as? String).flatMap(URL.init(string:)))
    }
    func details(_ media: Media) async throws -> Media {
        let json = try await http.json(HTTPClient.endpoint(metadata, ["meta", media.type, media.id + ".json"]))
        guard let object = json["meta"] as? [String: Any], let result = Self.media(object) else { throw SourceError.invalidResponse }
        return result
    }
    func streams(_ media: Media, episode: Episode?) async throws -> StreamReport {
        let id = episode?.id ?? media.id
        let selected = addons.filter { $0.enabled && $0.supportsStreams && $0.types.contains(media.type) && ($0.prefixes == nil || $0.prefixes!.contains(where: id.hasPrefix)) }
        guard !selected.isEmpty else { return StreamReport(messages: ["Add a streaming add-on in Sources to watch this title."]) }
        return await withTaskGroup(of: StreamReport.self) { group in
            for addon in selected {
                group.addTask {
                    do {
                        let root = addon.manifest.deletingLastPathComponent()
                        let json = try await http.json(HTTPClient.endpoint(root, ["stream", media.type, id + ".json"]))
                        guard let raw = json["streams"] as? [[String: Any]] else { throw SourceError.invalidResponse }
                        var report = StreamReport()
                        var unsupported = 0
                        for (index, value) in raw.enumerated() {
                            let hints = value["behaviorHints"] as? [String: Any]
                            guard let string = value["url"] as? String, let url = URL(string: string),
                                  ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil,
                                  hints?["proxyHeaders"] == nil else { unsupported += 1; continue }
                            report.streams.append(Stream(id: addon.id + ":\(index)", name: addon.name,
                                detail: value["description"] as? String ?? value["title"] as? String ?? value["name"] as? String ?? "Play stream", url: url,
                                audioLanguages: AudioLanguage.tags(value, labels: [value["name"] as? String ?? "", value["description"] as? String ?? value["title"] as? String ?? ""])))
                        }
                        if unsupported > 0 { report.messages.append("\(addon.name): \(unsupported) streams require a torrent engine, external player, or custom headers and are unavailable in this preview.") }
                        if raw.isEmpty { report.messages.append("\(addon.name): no streams found.") }
                        return report
                    } catch { return StreamReport(messages: ["\(addon.name): \(error.localizedDescription)"]) }
                }
            }
            var result = StreamReport()
            for await report in group { result.streams += report.streams; result.messages += report.messages }
            result.streams.sort { $0.name < $1.name }
            return result
        }
    }
}
