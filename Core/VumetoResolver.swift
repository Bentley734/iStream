import Foundation

struct VumetoResolver: TMDBWebsiteResolver {
    var http = HTTPClient()
    private let player = URL(string: "https://vumeto.xyz")!

    func streams(tmdbID: Int, type: String, episode: Episode?) async throws -> StreamReport {
        let titlePath = try WebsiteTitlePath(tmdbID: tmdbID, type: type, episode: episode)
        let playerURL = HTTPClient.endpoint(player, ["embed"] + titlePath.components)
        let html = try await http.data(URLRequest(url: playerURL), timeout: 12)
        guard let page = String(data: html, encoding: .utf8),
              let match = try? NSRegularExpression(pattern: #"<meta\s+name="vumeto-session"\s+content="([A-Za-z0-9_-]{1,256})""#)
                  .firstMatch(in: page, range: NSRange(page.startIndex..., in: page)),
              let range = Range(match.range(at: 1), in: page) else {
            throw SourceError.invalidResponse
        }
        let session = String(page[range])
        return await withTaskGroup(of: StreamReport.self) { group in
            for (id, name) in [("stream-library", "Astra"), ("moviebox-0930", "Orion"), ("uwu", "Kumo")] {
                group.addTask {
                    do {
                        var components = URLComponents(url: player.appendingPathComponent("_player/resolve"), resolvingAgainstBaseURL: false)!
                        components.queryItems = titlePath.query + [URLQueryItem(name: "provider", value: id)]
                        var request = URLRequest(url: components.url!)
                        request.setValue(session, forHTTPHeaderField: "X-Vumeto-Session")
                        let response = try await http.json(request, timeout: 18)
                        return Self.parse(response, id: id, name: name)
                    } catch {
                        return StreamReport(messages: ["Vumeto · \(name): \(error.localizedDescription)"])
                    }
                }
            }
            var report = StreamReport()
            for await result in group { report.merge(result) }
            if report.streams.isEmpty && report.messages.isEmpty {
                report.messages = ["Vumeto: no direct streams found."]
            }
            return report
        }
    }

    static func parse(_ response: [String: Any], id: String, name: String) -> StreamReport {
        let sources = response["sources"] as? [[String: Any]] ?? []
        let streams: [Stream] = sources.enumerated().compactMap { index, source in
            guard let url = [source["directUrl"], source["url"]].compactMap({ candidate -> URL? in
                guard let value = candidate as? String, let url = URL(string: value),
                      url.scheme == "https", url.host != nil, url.user == nil, url.password == nil else { return nil }
                return url
            }).first else { return nil }
            let label = source["label"] as? String ?? ""
            return Stream(id: "vumeto:\(id):\(index)", name: "Vumeto · \(name)",
                          detail: source["quality"] as? String ?? "Auto", url: url,
                          audioLanguages: AudioLanguage.tags(source, labels: [label]))
        }
        return StreamReport(streams: streams)
    }
}
