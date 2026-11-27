import Foundation

final class MemoryPlexCredentials: PlexCredentialStore {
    var values: [String: String] = [:]
    func value(for account: String) throws -> String? { values[account] }
    func setValue(_ value: String, for account: String) throws { values[account] = value }
    func removeValue(for account: String) throws { values.removeValue(forKey: account) }
    func removeValues(withPrefix prefix: String) throws { values = values.filter { !$0.key.hasPrefix(prefix) } }
}
final class PlexFixtureProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let object: Any
        let movie: [String: Any] = ["ratingKey": "101", "type": "movie", "title": "Inception", "year": 2010,
            "Guid": [["id": "tmdb://27205"], ["id": "imdb://tt1375666"]], "thumb": "/library/metadata/101/thumb/1",
            "Media": [["videoResolution": "1080", "container": "mkv", "Part": [["key": "/library/parts/1/file.mkv", "Stream": [
                ["streamType": 2, "languageCode": "eng"], ["streamType": 2, "languageCode": "fra"], ["streamType": 3, "languageCode": "jpn"]
            ]]]]]]
        let show: [String: Any] = ["ratingKey": "200", "type": "show", "title": "Breaking Bad", "Guid": [["id": "tmdb://1396"], ["id": "imdb://tt0903747"]]]
        if url.host == "plex.tv" && url.path == "/api/v2/pins" {
            precondition(request.httpMethod == "POST")
            precondition(request.value(forHTTPHeaderField: "X-Plex-Token") == nil)
            object = ["id": 42, "code": "ABCD", "expiresIn": 300]
        } else if url.host == "plex.tv" && url.path == "/api/v2/pins/42" {
            object = ["id": 42, "authToken": "fixture-account-token"]
        } else if url.host == "clients.plex.tv" {
            precondition(request.value(forHTTPHeaderField: "X-Plex-Token") == "fixture-account-token")
            object = [["provides": "server", "clientIdentifier": "fixture-server", "name": "Fixture Server", "accessToken": "fixture-server-token", "connections": [
                ["uri": "http://insecure.example", "local": true], ["uri": "https://fixture.plex.direct:32400", "local": true]
            ]]]
        } else {
            precondition(url.host == "fixture.plex.direct")
            precondition(request.value(forHTTPHeaderField: "X-Plex-Token") == "fixture-server-token")
            precondition(!url.absoluteString.contains("fixture-account-token"))
            switch url.path {
            case "/library/sections": object = ["MediaContainer": ["Directory": [["key": "1", "title": "Films", "type": "movie"], ["key": "2", "title": "Series", "type": "show"], ["key": "3", "title": "Music", "type": "artist"]]]]
            case "/library/sections/1/all": object = ["MediaContainer": ["Metadata": [movie]]]
            case "/library/sections/2/all": object = ["MediaContainer": ["Metadata": [show]]]
            case "/library/metadata/101": object = ["MediaContainer": ["Metadata": [movie]]]
            case "/library/metadata/200": object = ["MediaContainer": ["Metadata": [show]]]
            case "/library/metadata/200/allLeaves": object = ["MediaContainer": ["Metadata": [["ratingKey": "201", "parentIndex": 1, "index": 1, "title": "Pilot"]]]]
            case "/library/metadata/201": object = ["MediaContainer": ["Metadata": [["Media": [["videoResolution": "720", "container": "mp4", "Part": [["key": "/library/parts/2/file.mp4", "Stream": [["streamType": 2, "languageCode": "eng"]]]]]]]]]]
            default: fatalError("Unexpected Plex fixture request: \(url.path)")
            }
        }
        let data = try! JSONSerialization.data(withJSONObject: object)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
@main
struct PlexSmoke {
    static func main() async throws {
        let credentials = MemoryPlexCredentials()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PlexFixtureProtocol.self]
        let client = PlexClient(clientIdentifier: "fixture-client", credentials: credentials, session: URLSession(configuration: config))
        let initiallyLinked = try await client.isLinked()
        precondition(!initiallyLinked)
        let pin = try await client.beginLink()
        precondition(pin.code == "ABCD")
        let linked = try await client.poll(pin)
        precondition(linked && credentials.values["account"] == "fixture-account-token")
        let servers = try await client.servers()
        precondition(servers.count == 1)
        let libraries = try await client.libraries(server: servers[0].id)
        precondition(libraries.count == 2)
        let selection = PlexSelection(serverID: servers[0].id, movieLibraryID: "1", tvLibraryID: "2")
        let movies = try await client.catalog(selection: selection, type: "movie", query: "")
        let shows = try await client.catalog(selection: selection, type: "series", query: "")
        precondition(movies.count == 1 && shows.count == 1 && movies[0].type == "movie" && shows[0].type == "series")
        let details = try await client.details(shows[0])
        precondition(details.episodes.count == 1 && details.episodes[0].plexRatingKey == "201")
        let streams = try await client.streams(movies[0], episode: nil, selection: selection)
        precondition(streams.streams.count == 1 && streams.streams[0].audioLanguages == ["en", "fr"])
        precondition(!streams.streams[0].audioLanguages.contains("ja"))
        let episodeStreams = try await client.streams(details, episode: details.episodes[0], selection: selection)
        precondition(episodeStreams.streams.count == 1)
        let publicMovie = Media(id: "tt1375666", provider: "addons", type: "movie", title: "Inception", tmdbID: 27205, imdbID: "tt1375666")
        let matched = try await client.streams(publicMovie, episode: nil, selection: selection)
        precondition(matched.streams.count == 1)
        let encoded = try JSONEncoder().encode(movies[0])
        precondition(!String(decoding: encoded, as: UTF8.self).contains("token"))
        try await client.disconnect()
        let disconnected = try await client.isLinked()
        precondition(!disconnected && credentials.values.isEmpty)
        print("PASS: Plex PIN linking, credential separation, secure server selection, typed libraries, movie/TV browsing, episode resolution, audio metadata, exact-ID matching, disconnect")
    }
}
