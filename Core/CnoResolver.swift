import Foundation

struct CnoResolver: TMDBWebsiteResolver {
    var http = HTTPClient()
    private let beta = URL(string: "https://beta.cno.to")!

    func streams(tmdbID: Int, type: String, episode: Episode?) async throws -> StreamReport {
        let title = try WebsiteTitlePath(tmdbID: tmdbID, type: type, episode: episode)
        let master = HTTPClient.endpoint(beta, ["screen", "master"] + title.components)
        let data = try await http.data(URLRequest(url: master), timeout: 12)
        guard let playlist = String(data: data, encoding: .utf8), playlist.hasPrefix("#EXTM3U"),
              playlist.contains("#EXT-X-STREAM-INF:") else {
            return StreamReport(messages: ["Cno Beta: no native stream found."])
        }
        return StreamReport(streams: [Stream(id: "cno:dedicated", name: "Cno Beta", detail: "HLS", url: master)])
    }
}
