import Foundation

struct WebsiteTitlePath {
    let id: String
    let kind: String
    let episode: Episode?

    init(tmdbID: Int, type: String, episode: Episode?) throws {
        guard tmdbID > 0 else { throw SourceError.invalidResponse }
        id = String(tmdbID)
        switch type {
        case "movie":
            kind = "movie"
            self.episode = nil
        case "series":
            guard let episode, episode.season >= 0, episode.episode > 0 else { throw SourceError.invalidResponse }
            kind = "tv"
            self.episode = episode
        default:
            throw SourceError.invalidResponse
        }
    }

    var components: [String] {
        [kind, id] + (episode.map { [String($0.season), String($0.episode)] } ?? [])
    }

    var query: [URLQueryItem] {
        [.init(name: "type", value: kind), .init(name: "id", value: id)] + episodeQuery
    }

    var episodeQuery: [URLQueryItem] {
        episode.map {
            [.init(name: "season", value: String($0.season)), .init(name: "episode", value: String($0.episode))]
        } ?? []
    }
}
