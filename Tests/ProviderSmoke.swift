import Foundation

final class FixtureProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let json: String
        if request.url!.lastPathComponent == "manifest.json" {
            json = #"{"id":"fixture","name":"Fixture","types":["movie","series"],"resources":[{"name":"stream","types":["movie","series"]}]}"#
        } else if request.url!.path.hasPrefix("/meta/movie/") {
            let id = request.url!.deletingPathExtension().lastPathComponent
            precondition(MovieCategory.christmasMovieIDs.contains(id))
            json = #"{"meta":{"id":"\#(id)","type":"movie","name":"Holiday Fixture"}}"#
        } else if request.url!.path.hasPrefix("/catalog/") {
            let path = request.url!.path
            precondition(["/catalog/movie/top/genre=Action.json", "/catalog/movie/top/search=Alien.json",
                          "/catalog/series/top.json"].contains(path))
            let type = path.contains("/series/") ? "series" : "movie"
            json = #"{"metas":[{"id":"tt1","type":"\#(type)","name":"Catalog Fixture"}]}"#
        } else {
            precondition(request.url!.path == "/configured/token/stream/movie/tt1.json")
            json = #"{"streams":[{"name":"HD","url":"https://example.com/video.mp4"},{"infoHash":"torrent"},{"externalUrl":"https://example.com/page"},{"url":"https://example.com/headers.m3u8","behaviorHints":{"proxyHeaders":{"request":{"Referer":"https://example.com"}}}}]}"#
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type":"application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main
struct ProviderSmoke {
    static func main() async throws {
        let manifest = try AddonProvider.manifestURL("stremio://example.com/configured/token/manifest.json")
        precondition(manifest.absoluteString == "https://example.com/configured/token/manifest.json")
        for invalid in ["http://example.com/manifest.json", "https://example.com/watch", "https://example.com/manifest.json?token=private", "https://user:pass@example.com/manifest.json"] {
            do { _ = try AddonProvider.manifestURL(invalid); fatalError("Accepted invalid manifest") }
            catch SourceError.invalidURL { }
        }
        let url = HTTPClient.endpoint(URL(string: "https://example.com/configured/token")!, ["stream", "series", "tt123:2:4.json"])
        precondition(url.path == "/configured/token/stream/series/tt123:2:4.json")
        let item = AddonProvider.media(["id": "tt1", "name": "Fixture", "type": "series", "videos": [
            ["id": "tt1:2:1", "season": 2, "episode": 1], ["id": "tt1:1:2", "season": 1, "episode": 2], ["id": "invalid"]
        ]])!
        precondition(item.episodes.map(\.id) == ["tt1:1:2", "tt1:2:1"])
        let roundtrip = try JSONDecoder().decode(Media.self, from: JSONEncoder().encode(item))
        precondition(roundtrip == item)
        print("PASS: configured manifest paths, invalid URL rejection, episode ordering, persistence encoding")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureProtocol.self]
        let fixtureClient = HTTPClient(session: URLSession(configuration: configuration))
        let installer = AddonProvider(http: fixtureClient, addons: [])
        let action = try await installer.catalog(type: "movie", query: "", movieCategory: .action)
        precondition(action.map(\.id) == ["tt1"])
        let christmas = try await installer.catalog(type: "movie", query: "", movieCategory: .christmas)
        precondition(christmas.map(\.id) == MovieCategory.christmasMovieIDs)
        let searchFromCategory = try await installer.catalog(type: "movie", query: "Alien", movieCategory: .action)
        precondition(searchFromCategory.map(\.id) == ["tt1"])
        let seriesIgnoresMovieCategory = try await installer.catalog(type: "series", query: "", movieCategory: .christmas)
        precondition(seriesIgnoresMovieCategory.map(\.type) == ["series"])
        print("PASS: movie genre routes, ordered Christmas collection, and unchanged search and TV catalogs")
        let installed = try await installer.install("https://example.com/configured/token/manifest.json")
        let provider = AddonProvider(http: fixtureClient, addons: [installed])
        let fixtureMovie = Media(id: "tt1", provider: "addons", type: "movie", title: "Fixture")
        let parsed = try await provider.streams(fixtureMovie, episode: nil)
        precondition(parsed.streams.count == 1 && parsed.messages.count == 1)
        precondition(parsed.streams[0].url.absoluteString == "https://example.com/video.mp4")
        var disabled = installed
        disabled.enabled = false
        let none = try await AddonProvider(http: fixtureClient, addons: [disabled]).streams(fixtureMovie, episode: nil)
        precondition(none.streams.isEmpty)
        print("PASS: add-on installation, configured path routing, stream filtering, disabled sources")
        guard CommandLine.arguments.contains("--live") else { return }
        let cinema = AddonProvider(addons: [])
        let movies = try await cinema.catalog(type: "movie", query: "")
        let shows = try await cinema.catalog(type: "series", query: "")
        precondition(!movies.isEmpty && !shows.isEmpty)
        let search = try await cinema.catalog(type: "movie", query: "Star Wars")
        precondition(!search.isEmpty)
        for category in [MovieCategory.action, .horror, .christmas] {
            let categorized = try await cinema.catalog(type: "movie", query: "", movieCategory: category)
            precondition(!categorized.isEmpty)
        }
        let show = try await cinema.details(shows[0])
        precondition(!show.episodes.isEmpty)
        let empty = try await cinema.streams(movies[0], episode: nil)
        precondition(empty.streams.isEmpty && !empty.messages.isEmpty)
        print("PASS: live movie/TV catalogs, search, episodes, missing-provider explanation")
    }
}
