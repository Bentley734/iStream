import Foundation

struct PlexFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
struct PlexReference: Codable, Hashable, Sendable {
    let serverID: String
    let libraryID: String
    let ratingKey: String
    var thumbnail: String?
    var art: String?
}
struct PlexServer: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
}
struct PlexLibrary: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let type: String
}
struct PlexPIN: Identifiable, Sendable {
    let id: Int
    let code: String
    let expiresAt: Date
}
struct PlexSelection: Codable, Equatable, Sendable {
    var serverID = ""
    var movieLibraryID = ""
    var tvLibraryID = ""
    var enabled = true
    func library(type: String) -> String { type == "series" ? tvLibraryID : movieLibraryID }
    var key: String { "\(serverID)|\(movieLibraryID)|\(tvLibraryID)|\(enabled)" }
}
private struct PlexServerRecord: Sendable {
    let server: PlexServer
    let token: String
    let connections: [URL]
}

actor PlexClient {
    private let credentials: any PlexCredentialStore
    private let session: URLSession
    let clientIdentifier: String
    private var records: [String: PlexServerRecord] = [:]
    private var working: [String: URL] = [:]
    private var credentialGeneration = 0
    init(clientIdentifier: String, credentials: any PlexCredentialStore = PlexKeychainStore(), session: URLSession? = nil) {
        self.clientIdentifier = clientIdentifier
        self.credentials = credentials
        if let session { self.session = session }
        else {
            let config = URLSessionConfiguration.ephemeral
            config.httpShouldSetCookies = false
            config.urlCache = nil
            config.urlCredentialStorage = nil
            self.session = URLSession(configuration: config, delegate: PlexRedirectPolicy(), delegateQueue: nil)
        }
    }
    func isLinked() throws -> Bool { try credentials.contains("account") }
    func disconnect() throws {
        credentialGeneration += 1
        try credentials.removeValue(for: "account")
        records = [:]; working = [:]
    }
    private func request(_ url: URL, token: String? = nil, method: String = "GET") -> URLRequest {
        var value = URLRequest(url: url)
        value.httpMethod = method; value.timeoutInterval = 12
        value.setValue("application/json", forHTTPHeaderField: "Accept")
        value.setValue("iStream", forHTTPHeaderField: "X-Plex-Product")
        value.setValue("0.2.0", forHTTPHeaderField: "X-Plex-Version")
        value.setValue(clientIdentifier, forHTTPHeaderField: "X-Plex-Client-Identifier")
        value.setValue("iStream", forHTTPHeaderField: "X-Plex-Device-Name")
        value.setValue("iStream", forHTTPHeaderField: "X-Plex-Platform")
        if let token { value.setValue(token, forHTTPHeaderField: "X-Plex-Token") }
        return value
    }
    private func read(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.streamData(for: request)
        guard let response = response as? HTTPURLResponse else { throw PlexFailure("Plex returned an unexpected response.") }
        guard (200..<300).contains(response.statusCode) else {
            if response.statusCode == 401 || response.statusCode == 403 { throw PlexFailure("Plex access was denied. Reconnect your account or check library access.") }
            throw PlexFailure("Plex returned HTTP \(response.statusCode).")
        }
        guard data.count < 16 * 1024 * 1024 else { throw PlexFailure("The Plex response is too large.") }
        return data
    }
    func beginLink() async throws -> PlexPIN {
        let data = try await read(request(URL(string: "https://plex.tv/api/v2/pins?strong=false")!, method: "POST"))
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = json["id"] as? Int, let code = json["code"] as? String else { throw PlexFailure("Plex did not return a link code.") }
        return PlexPIN(id: id, code: code, expiresAt: Date().addingTimeInterval(json["expiresIn"] as? Double ?? 300))
    }
    func poll(_ pin: PlexPIN) async throws -> Bool {
        guard pin.expiresAt > Date() else { throw PlexFailure("The Plex code expired. Generate another code.") }
        let generation = credentialGeneration
        let data = try await read(request(URL(string: "https://plex.tv/api/v2/pins/\(pin.id)")!))
        try Task.checkCancellation()
        guard generation == credentialGeneration else { throw CancellationError() }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any], json["id"] as? Int == pin.id else { throw PlexFailure("Plex returned a mismatched link code.") }
        guard let token = json["authToken"] as? String, !token.isEmpty else { return false }
        try credentials.setValue(token, for: "account")
        return true
    }
    func servers() async throws -> [PlexServer] {
        guard let token = try credentials.value(for: "account") else { throw PlexFailure("Link your Plex account in Sources first.") }
        let generation = credentialGeneration
        let data = try await read(request(URL(string: "https://clients.plex.tv/api/v2/resources?includeHttps=1&includeRelay=1&includeIPv6=1")!, token: token))
        try Task.checkCancellation()
        guard generation == credentialGeneration else { throw CancellationError() }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw PlexFailure("Plex did not return a server list.") }
        var parsed: [String: PlexServerRecord] = [:]
        for item in json {
            guard (item["provides"] as? String ?? "").components(separatedBy: ",").contains("server"),
                  let id = item["clientIdentifier"] as? String, let name = item["name"] as? String,
                  let serverToken = item["accessToken"] as? String, !serverToken.isEmpty else { continue }
            let raw = item["connections"] as? [[String: Any]] ?? []
            let connections = raw.sorted { ($0["local"] as? Bool == true ? 0 : 1) < ($1["local"] as? Bool == true ? 0 : 1) }.compactMap { value -> URL? in
                guard let uri = value["uri"] as? String, let url = URL(string: uri), url.scheme == "https",
                      url.host != nil, url.user == nil, url.password == nil else { return nil }
                return url
            }
            parsed[id] = PlexServerRecord(server: PlexServer(id: id, name: name), token: serverToken, connections: connections)
        }
        records = parsed; working = [:]
        return parsed.values.map(\.server).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    private func record(_ server: String) async throws -> PlexServerRecord {
        if let record = records[server] { return record }
        _ = try await servers()
        guard let record = records[server] else { throw PlexFailure("The selected Plex server is unavailable.") }
        return record
    }
    private func serverData(server: String, path: String, query: [URLQueryItem] = []) async throws -> (Data, URL, String) {
        let record = try await record(server)
        let generation = credentialGeneration
        var roots = record.connections
        if let known = working[server] { roots.removeAll { $0 == known }; roots.insert(known, at: 0) }
        guard !roots.isEmpty else { throw PlexFailure("This Plex server has no secure connection available.") }
        for root in roots {
            try Task.checkCancellation()
            do {
                var parts = URLComponents(url: root, resolvingAgainstBaseURL: false)!
                parts.path = path; parts.queryItems = query.isEmpty ? nil : query
                guard let url = parts.url else { continue }
                let data = try await read(request(url, token: record.token))
                try Task.checkCancellation()
                guard generation == credentialGeneration else { throw CancellationError() }
                working[server] = root
                return (data, root, record.token)
            } catch is CancellationError { throw CancellationError() }
            catch { continue }
        }
        throw PlexFailure("The Plex server could not be reached. Check that it is online and remote access is enabled if needed.")
    }
    private func container(_ data: Data) throws -> [String: Any] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any], let container = json["MediaContainer"] as? [String: Any] else { throw PlexFailure("Plex returned an unexpected media response.") }
        return container
    }
    func libraries(server: String) async throws -> [PlexLibrary] {
        let (data, _, _) = try await serverData(server: server, path: "/library/sections")
        return try (container(data)["Directory"] as? [[String: Any]] ?? []).compactMap { row in
            guard let id = row["key"] as? String, let name = row["title"] as? String, let type = row["type"] as? String, ["movie", "show"].contains(type) else { return nil }
            return PlexLibrary(id: id, name: name, type: type)
        }
    }
    func catalog(selection: PlexSelection, type: String, query: String, offset: Int = 0) async throws -> [Media] {
        let library = selection.library(type: type)
        guard !selection.serverID.isEmpty, !library.isEmpty else { throw PlexFailure("Choose your \(type == "series" ? "TV" : "movie") library in Sources → Plex.") }
        var params = [URLQueryItem(name: "includeGuids", value: "1"), URLQueryItem(name: "X-Plex-Container-Start", value: String(offset)), URLQueryItem(name: "X-Plex-Container-Size", value: "100"), URLQueryItem(name: "sort", value: "titleSort:asc")]
        if !query.isEmpty { params.append(URLQueryItem(name: "title", value: query)) }
        let (data, _, _) = try await serverData(server: selection.serverID, path: "/library/sections/\(library)/all", query: params)
        return try (container(data)["Metadata"] as? [[String: Any]] ?? []).compactMap { Self.media($0, server: selection.serverID, library: library) }.filter { $0.type == type }
    }
    static func media(_ row: [String: Any], server: String, library: String) -> Media? {
        guard let key = row["ratingKey"] as? String, let title = row["title"] as? String,
              let kind = row["type"] as? String, ["movie", "show"].contains(kind) else { return nil }
        let guids = row["Guid"] as? [[String: Any]] ?? []
        let ids = guids.compactMap { $0["id"] as? String }
        let tmdb = ids.first { $0.hasPrefix("tmdb://") }.flatMap { Int($0.dropFirst(7)) }
        let imdb = ids.first { $0.hasPrefix("imdb://") }.map { String($0.dropFirst(7)) }
        return Media(id: key, provider: "plex", type: kind == "show" ? "series" : "movie", title: title,
                     summary: row["summary"] as? String ?? "", year: (row["year"] as? Int).map(String.init) ?? "",
                     tmdbID: tmdb, imdbID: imdb,
                     plex: PlexReference(serverID: server, libraryID: library, ratingKey: key, thumbnail: row["thumb"] as? String, art: row["art"] as? String))
    }
    func details(_ media: Media) async throws -> Media {
        guard let reference = media.plex else { throw PlexFailure("The Plex item is missing its server reference.") }
        let (data, _, _) = try await serverData(server: reference.serverID, path: "/library/metadata/\(reference.ratingKey)", query: [URLQueryItem(name: "includeGuids", value: "1")])
        guard let row = try (container(data)["Metadata"] as? [[String: Any]])?.first, var result = Self.media(row, server: reference.serverID, library: reference.libraryID) else { throw PlexFailure("The Plex title is no longer available.") }
        if result.type == "series" {
            let (episodes, _, _) = try await serverData(server: reference.serverID, path: "/library/metadata/\(reference.ratingKey)/allLeaves")
            result.episodes = try (container(episodes)["Metadata"] as? [[String: Any]] ?? []).compactMap { value in
                guard let key = value["ratingKey"] as? String, let season = value["parentIndex"] as? Int, let number = value["index"] as? Int else { return nil }
                return Episode(id: key, title: value["title"] as? String ?? "Episode \(number)", season: season, episode: number, plexRatingKey: key)
            }.sorted { ($0.season, $0.episode) < ($1.season, $1.episode) }
        }
        return result
    }
    func streams(_ media: Media, episode: Episode?, selection: PlexSelection) async throws -> StreamReport {
        guard selection.enabled else { return StreamReport() }
        var target = media
        if target.plex == nil {
            let matches = try await catalog(selection: selection, type: media.type, query: media.title)
            guard let match = matches.first(where: { candidate in
                (media.tmdbID != nil && candidate.tmdbID == media.tmdbID) || (media.imdbID != nil && candidate.imdbID == media.imdbID)
            }) else { return StreamReport(messages: ["Plex: no matching title in the selected library."]) }
            target = try await details(match)
        }
        guard let reference = target.plex else { return StreamReport() }
        let key: String
        if target.type == "series" {
            guard let episode, let match = target.episodes.first(where: { $0.season == episode.season && $0.episode == episode.episode }) else { return StreamReport(messages: ["Plex: this episode is not in the selected TV library."]) }
            key = match.plexRatingKey ?? match.id
        } else { key = reference.ratingKey }
        let (data, root, token) = try await serverData(server: reference.serverID, path: "/library/metadata/\(key)")
        guard let row = try (container(data)["Metadata"] as? [[String: Any]])?.first else { return StreamReport() }
        var streams: [Stream] = []
        for (version, media) in (row["Media"] as? [[String: Any]] ?? []).enumerated() {
            let parts = media["Part"] as? [[String: Any]] ?? []
            // A split-file movie needs a playlist; skip it instead of presenting an incomplete movie.
            guard parts.count == 1, let part = parts.first, let path = part["key"] as? String,
                  path.hasPrefix("/library/parts/") else { continue }
            var components = URLComponents(url: root, resolvingAgainstBaseURL: false)!
            components.path = path; components.queryItems = [URLQueryItem(name: "X-Plex-Token", value: token)]
            guard let url = components.url else { continue }
            let tracks = part["Stream"] as? [[String: Any]] ?? []
            let audio = tracks.filter { $0["streamType"] as? Int == 2 }
            let languages = Array(Set(audio.flatMap { AudioLanguage.codes($0["languageCode"] ?? $0["language"]) })).sorted()
            let resolution = (media["videoResolution"] as? String).map { $0.lowercased() == "4k" ? "4K" : $0 + "p" } ?? "Original"
            let container = media["container"] as? String
            streams.append(Stream(id: "plex:\(reference.serverID):\(key):\(version)", name: "Plex",
                                  detail: resolution + " · " + (container ?? "Original file"), url: url,
                                  priority: -1, audioLanguages: languages, fileExtension: container))
        }
        return StreamReport(streams: streams, messages: streams.isEmpty ? ["Plex: no single-file version is available for direct playback."] : [])
    }
    func artwork(_ reference: PlexReference, backdrop: Bool = false) async throws -> Data? {
        guard let path = backdrop ? reference.art : reference.thumbnail, path.hasPrefix("/library/metadata/"), !path.contains("?") else { return nil }
        return try await serverData(server: reference.serverID, path: path).0
    }
}

private final class PlexRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // Plex account/server tokens must never follow a redirect onto a different host.
        guard request.url?.scheme == "https", request.url?.host == response.url?.host else { completionHandler(nil); return }
        completionHandler(request)
    }
}
