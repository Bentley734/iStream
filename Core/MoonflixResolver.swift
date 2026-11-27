import Foundation

struct MoonflixResolver: TMDBWebsiteResolver {
    var http = HTTPClient()
    func streams(tmdbID: Int, type: String, episode: Episode?) async throws -> StreamReport {
        await withTaskGroup(of: StreamReport.self) { group in
            for backup in [false, true] {
                group.addTask {
                    do {
                        let root = URL(string: backup ? "https://vidzy-0aej.onrender.com/api/stream" : "https://vidbolt.onrender.com/api/stream")!
                        var parts = URLComponents(url: root, resolvingAgainstBaseURL: false)!
                        parts.queryItems = [URLQueryItem(name: "tmdb", value: String(tmdbID))]
                        if type == "series", let episode {
                            parts.queryItems! += [URLQueryItem(name: "s", value: String(episode.season)), URLQueryItem(name: "e", value: String(episode.episode))]
                            if backup { parts.queryItems!.append(URLQueryItem(name: "type", value: "tv")) }
                        } else { parts.queryItems!.append(URLQueryItem(name: "type", value: "movie")) }
                        let json = try await http.json(parts.url!)
                        return Self.parse(json, backup: backup)
                    } catch { return StreamReport(messages: ["Moonflix\(backup ? " backup" : ""): \(error.localizedDescription)"]) }
                }
            }
            var report = StreamReport()
            for await result in group { report.merge(result) }
            return report
        }
    }
    static func parse(_ json: [String: Any], backup: Bool) -> StreamReport {
        guard json["available"] as? Bool != false else { return StreamReport(messages: ["Moonflix: title unavailable."]) }
        var sources = json["sources"] as? [[String: Any]] ?? []
        if let url = json["m3u8"] as? String { sources.append(["url": url]) }
        if sources.isEmpty, let path = json["m3u8_path"] as? String, let base = json["_base"] as? String,
           let url = URL(string: path, relativeTo: URL(string: base))?.absoluteURL { sources.append(["url": url.absoluteString]) }
        let streams: [Stream] = sources.enumerated().compactMap { index, source in
            guard let value = source["url"] as? String, let url = URL(string: value), ["https", "http"].contains(url.scheme), url.host != nil else { return nil }
            return Stream(id: "moonflix:\(backup):\(index)", name: backup ? "Moonflix · Backup" : "Moonflix",
                          detail: source["quality"] as? String ?? "HLS", url: url, priority: backup ? 2 : 0,
                          audioLanguages: AudioLanguage.tags(source),
                          referer: URL(string: backup ? "https://player.vidzee.wtf/" : "https://embed.filmu.in/"))
        }
        return StreamReport(streams: streams, messages: streams.isEmpty ? ["Moonflix: no streams found."] : [])
    }
}
