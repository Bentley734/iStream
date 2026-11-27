import Foundation
import Darwin

@main
struct WebsiteSmoke {
    static func main() async throws {
        setbuf(stdout, nil)
        let fixture: [String: Any] = ["quality": "1080p", "streams": [
            ["url": "", "proxyUrl": "https://example.com/proxy?token=fixture", "provider": "Atlas"],
            ["url": "https://example.com/direct.m3u8", "provider": "Direct"],
            ["url": "javascript:bad"],
            ["url": "", "proxyUrl": "/api/proxy/hls?url=fixture"]
        ]]
        let parsed = try SevenMoviesResolver.parse(fixture)
        precondition(parsed.streams.count == 3 && parsed.streams[0].url.path == "/proxy")
        precondition(parsed.streams[2].url.host == "embed.vidrift.net")
        let rive = RiveResolver.parse(["data": ["sources": [["quality": "720p", "url": "https://example.com/video.m3u8", "source": "Citadel"]]]], provider: "citadel")
        precondition(rive.streams.count == 1)
        precondition(RiveResolver.parse(["data": NSNull()], provider: "empty").streams.isEmpty)
        let metadata = AddonProvider.media(["id": "tt1", "name": "Fixture", "type": "movie", "moviedb_id": "27205"])!
        precondition(metadata.tmdbID == 27205)
        print("PASS: 7Movies proxy and direct URL parsing, invalid streams, Rive empty responses, TMDB identity")
        let vumeto = VumetoResolver.parse(["sources": [
            ["url": "/media/player-only"],
            ["url": "/media/player-only", "directUrl": "https://example.com/video.mp4", "language": "English"]
        ]], id: "test", name: "Test")
        precondition(vumeto.streams.count == 1 && vumeto.streams[0].audioLanguages == ["en"])
        let flicx: [String: Any] = ["imdb": "tt0903747", "season": 1, "episode": 1, "sources": [
            ["src": "/api/s/external.m3u8", "group": "external", "kind": "hls", "has": true],
            ["src": "https://example.com/video.m3u8", "group": "dedicated", "kind": "hls", "has": true],
            ["src": "/api/s/unavailable.m3u8", "group": "dedicated", "kind": "hls", "has": false],
            ["src": "/api/s/dedicated.m3u8", "group": "dedicated", "kind": "hls", "has": true]
        ]]
        let episode = Episode(id: "tt0903747:1:1", title: "Pilot", season: 1, episode: 1)
        let dedicated = try FlicxResolver.parse(flicx, imdbID: "tt0903747", episode: episode)
        precondition(dedicated.streams.count == 1 && dedicated.streams[0].url.path == "/api/s/dedicated.m3u8")
        precondition((try? FlicxResolver.parse(flicx, imdbID: "tt0903747", episode: nil)) == nil)
        let imdbOnly = Media(id: "tt0903747", provider: "addons", type: "series", title: "Breaking Bad")
        precondition(WebsiteSource.defaults.first { $0.id == "flicx" }!.matches(imdbOnly))
        print("PASS: Flicx dedicated playback route, episode identity, and IMDb-only title matching")
        guard CommandLine.arguments.contains("--live") else { return }
        let movie = Media(id: "tt1375666", provider: "addons", type: "movie", title: "Inception", tmdbID: 27205)
        let series = Media(id: "tt0903747", provider: "addons", type: "series", title: "Breaking Bad", tmdbID: 1396)
        let mobLand = Media(id: "tmdb:247718", provider: "addons", type: "series", title: "MobLand", tmdbID: 247718)
        let mobLandEpisode = Episode(id: "mobland:1:1", title: "Stick or Twist", season: 1, episode: 1)
        for website in WebsiteSource.defaults {
            let name = website.name
            let resolver = website.resolver()!
            let television = website.id == "q62" ? (mobLand, mobLandEpisode) : (series, episode)
            for (media, e) in [(movie, nil as Episode?), (television.0, television.1 as Episode?)] {
                let kind = media.type
                let result = try await resolver.streams(media, episode: e)
                precondition(!result.streams.isEmpty, "\(name) \(kind) returned no streams")
                if website.id == "q62" { precondition(result.streams[0].audioLanguages.contains("en")) }
                var validated = 0
                for stream in result.streams.prefix(20) {
                    var request = URLRequest(url: stream.url)
                    request.timeoutInterval = 15
                    request.setValue("bytes=0-65535", forHTTPHeaderField: "Range")
                    if let referer = stream.referer { request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer") }
                    do {
                        let (data, response) = try await URLSession.shared.data(for: request)
                        guard let http = response as? HTTPURLResponse else { continue }
                        print("Media check:", stream.name, stream.url.host ?? "", "status", http.statusCode, "bytes", data.count)
                        guard [200, 206].contains(http.statusCode) else { continue }
                        let isHLS = data.starts(with: Data("#EXTM3U".utf8))
                        let isMP4 = data.dropFirst(4).starts(with: Data("ftyp".utf8))
                        if isHLS || isMP4 { validated += 1; break }
                    } catch { }
                }
                precondition(validated > 0, "\(name) \(kind) returned no accessible media")
                print("PASS: \(name) \(kind) resolution and media response, \(result.streams.count) streams")
            }
        }
    }
}
