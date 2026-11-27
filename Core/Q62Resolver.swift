import Foundation

struct Q62Resolver: WebsiteResolver {
    var http = HTTPClient()
    private let api = URL(string: "https://api.q62flix.ws")!
    private static let mediaOrigin = URL(string: "https://proxy.7movie.ws")!

    private struct SearchResult: Decodable {
        struct Title: Decodable {
            let id: String
            let tmdbId: Int?
        }
        let content: [Title]
    }

    private struct Season: Decodable {
        let id: String
        let seasonNumber: Int
    }

    private struct Chapter: Decodable {
        let id: String
        let episodeNumber: Int
    }

    private struct Release: Decodable {
        struct Video: Decodable { let resolution: Int? }
        struct Audio: Decodable { let language: String? }
        let m3u8Url: String?
        let video: [Video]?
        let audios: [Audio]?
    }

    func streams(_ media: Media, episode: Episode?) async throws -> StreamReport {
        let series = media.type == "series"
        guard let tmdbID = media.tmdbID, series || media.type == "movie", !series || episode != nil else {
            throw SourceError.invalidResponse
        }
        let kind = series ? "tvshow" : "movie"
        let query = [URLQueryItem(name: "q", value: media.title), .init(name: "size", value: "20")]
        let search: SearchResult = try await load([kind], query: query)
        guard let title = search.content.first(where: { $0.tmdbId == tmdbID }) else {
            return StreamReport(messages: ["Q62: title unavailable."])
        }

        let release: Release
        if let episode, series {
            let seasons: [Season] = try await load([kind, title.id, "season"])
            guard let season = seasons.first(where: { $0.seasonNumber == episode.season }) else {
                return StreamReport(messages: ["Q62: season unavailable."])
            }
            let chapters: [Chapter] = try await load(["season", season.id, "episode"])
            guard let chapter = chapters.first(where: { $0.episodeNumber == episode.episode }) else {
                return StreamReport(messages: ["Q62: episode unavailable."])
            }
            release = try await load(["season", season.id, "episode", chapter.id, "release"])
        } else {
            release = try await load([kind, title.id, "release"])
        }

        guard let path = release.m3u8Url, let url = Self.playlistURL(path) else {
            return StreamReport(messages: ["Q62: no native stream found."])
        }
        let resolution = release.video?.compactMap(\.resolution).max()
        let languages = AudioLanguage.codes(release.audios?.compactMap(\.language) ?? [])
        return StreamReport(streams: [
            Stream(id: "q62:release", name: "Q62", detail: resolution.map { "\($0)p" } ?? "HLS",
                   url: url, audioLanguages: languages)
        ])
    }

    static func playlistURL(_ path: String) -> URL? {
        guard path.hasPrefix("/stream/"), let url = URL(string: path, relativeTo: mediaOrigin)?.absoluteURL,
              url.host == mediaOrigin.host, url.path.hasPrefix("/stream/"), url.pathExtension == "m3u8" else { return nil }
        return url
    }

    private func load<T: Decodable>(_ path: [String], query: [URLQueryItem] = []) async throws -> T {
        let endpoint = HTTPClient.endpoint(api, path)
        var url = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        if !query.isEmpty { url.queryItems = query }
        let data = try await http.data(URLRequest(url: url.url!), timeout: 12)
        return try JSONDecoder().decode(T.self, from: data)
    }
}
