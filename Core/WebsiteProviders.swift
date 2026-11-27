import Foundation

struct WebsiteSource: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let homepage: URL
    var enabled = true
    static let defaults: [WebsiteSource] = [
        WebsiteSource(id: "7movies", name: "7Movies", homepage: URL(string: "https://7movies.ws")!),
        WebsiteSource(id: "rive", name: "Rive", homepage: URL(string: "https://www.rivestream.app")!),
        WebsiteSource(id: "nova", name: "NOVA", homepage: URL(string: "https://novahd.cc")!),
        WebsiteSource(id: "cineruv", name: "Cineruv", homepage: URL(string: "https://cineruv.website")!),
        WebsiteSource(id: "cinejoy", name: "Cinejoy via Cineruv", homepage: URL(string: "https://cinejoy.pk")!),
        WebsiteSource(id: "vumeto", name: "Vumeto", homepage: URL(string: "https://vumeto.live")!),
        WebsiteSource(id: "flicx", name: "Flicx", homepage: URL(string: "https://fli.cx")!),
        WebsiteSource(id: "q62", name: "Q62", homepage: URL(string: "https://q62flix.ws")!),
        WebsiteSource(id: "cno", name: "Cno Beta", homepage: URL(string: "https://beta.cno.to")!),
        WebsiteSource(id: "moonflix", name: "Moonflix", homepage: URL(string: "https://moonflix.website")!)
    ]
    static func restoring(_ saved: [WebsiteSource]) -> [WebsiteSource] {
        defaults.map { current in
            var value = current
            if let previous = saved.first(where: { $0.id == current.id }) { value.enabled = previous.enabled }
            else if current.id == "cinejoy", let cineruv = saved.first(where: { $0.id == "cineruv" }) { value.enabled = cineruv.enabled }
            return value
        }
    }
    var sharesCineruvLookup: Bool { id == "cineruv" || id == "cinejoy" }
    func matches(_ media: Media) -> Bool {
        id == "flicx" ? FlicxResolver.imdbID(for: media) != nil : media.tmdbID != nil
    }

    func resolver(http: HTTPClient = HTTPClient(), companion: WebsiteSource? = nil) -> (any WebsiteResolver)? {
        switch id {
        case "7movies": SevenMoviesResolver(http: http)
        case "rive": RiveResolver(http: http)
        case "nova": JSONWebsiteResolver(id: id, name: name, endpoint: URL(string: "https://novahd.cc/api/sources")!, http: http)
        case "cineruv", "cinejoy":
            JSONWebsiteResolver(id: id, name: name, endpoint: URL(string: "https://api.movenerds.space/api/stream")!,
                                http: http, companion: companion)
        case "vumeto": VumetoResolver(http: http)
        case "flicx": FlicxResolver(http: http)
        case "q62": Q62Resolver(http: http)
        case "cno": CnoResolver(http: http)
        case "moonflix": MoonflixResolver(http: http)
        default: nil
        }
    }
}

protocol WebsiteResolver: Sendable {
    func streams(_ media: Media, episode: Episode?) async throws -> StreamReport
}

protocol TMDBWebsiteResolver: WebsiteResolver {
    func streams(tmdbID: Int, type: String, episode: Episode?) async throws -> StreamReport
}

extension TMDBWebsiteResolver {
    func streams(_ media: Media, episode: Episode?) async throws -> StreamReport {
        guard let id = media.tmdbID else { throw SourceError.invalidResponse }
        return try await streams(tmdbID: id, type: media.type, episode: episode)
    }
}

struct SevenMoviesResolver: TMDBWebsiteResolver {
    var http = HTTPClient()
    let site = URL(string: "https://7movies.ws")!
    let embed = URL(string: "https://embed.vidrift.net")!
    func streams(tmdbID: Int, type: String, episode: Episode?) async throws -> StreamReport {
        let kind = type == "series" ? "tv" : "movie"
        var grant = URLRequest(url: site.appendingPathComponent("api/playback-token"))
        grant.httpMethod = "POST"
        grant.setValue("application/json", forHTTPHeaderField: "Content-Type")
        grant.setValue(site.absoluteString, forHTTPHeaderField: "Origin")
        grant.setValue(site.appendingPathComponent("\(kind)/\(tmdbID)/watch").absoluteString, forHTTPHeaderField: "Referer")
        grant.httpBody = try JSONSerialization.data(withJSONObject: ["tmdbId": tmdbID, "type": kind,
            "season": episode?.season ?? 0, "episode": episode?.episode ?? 0])
        let response = try await http.json(grant)
        guard let token = response["token"] as? String, !token.isEmpty else { throw SourceError.invalidResponse }
        var path = ["api", "source", kind, String(tmdbID)]
        if kind == "tv" {
            guard let episode else { throw SourceError.invalidResponse }
            path += [String(episode.season), String(episode.episode)]
        }
        // Follow the site's ordinary token flow. Tokens and signed links stay in memory.
        let sourcePath = path
        return await withTaskGroup(of: StreamReport.self) { group in
            for lane in ["titan", "atlas"] {
                group.addTask {
                    do {
                        var parts = URLComponents(url: HTTPClient.endpoint(embed, sourcePath), resolvingAgainstBaseURL: false)!
                        parts.queryItems = [URLQueryItem(name: "token", value: token), URLQueryItem(name: "provider", value: lane),
                                            URLQueryItem(name: "parent", value: site.host!), URLQueryItem(name: "nofallback", value: "1")]
                        var request = URLRequest(url: parts.url!)
                        request.setValue(site.absoluteString, forHTTPHeaderField: "Referer")
                        request.setValue(site.absoluteString, forHTTPHeaderField: "x-embed-parent")
                        let json = try await http.json(request)
                        var result = try Self.parse(json, lane: lane)
                        if result.streams.isEmpty { result.messages = ["7Movies · \(lane): no streams available."] }
                        return result
                    } catch { return StreamReport(messages: ["7Movies · \(lane): \(error.localizedDescription)"]) }
                }
            }
            var report = StreamReport()
            var seen = Set<URL>()
            for await result in group {
                report.streams += result.streams.filter { seen.insert($0.url).inserted }
                report.messages += result.messages
            }
            report.streams.sort { ($0.priority, $0.name, $0.id) < ($1.priority, $1.name, $1.id) }
            return report
        }
    }
    static func parse(_ json: [String: Any], lane: String = "primary") throws -> StreamReport {
        guard let raw = json["streams"] as? [[String: Any]] else { throw SourceError.invalidResponse }
        let streams: [Stream] = raw.enumerated().compactMap { index, item in
            // Some sources intentionally leave url empty and supply a ready-to-play proxyUrl.
            let proxy = item["proxyUrl"] as? String
            let direct = item["url"] as? String
            let candidate = (proxy?.isEmpty == false ? proxy : direct) ?? ""
            guard !candidate.isEmpty, let url = URL(string: candidate, relativeTo: URL(string: "https://embed.vidrift.net")!)?.absoluteURL,
                  ["https", "http"].contains(url.scheme), url.host != nil else { return nil }
            let provider = item["provider"] as? String ?? json["provider"] as? String ?? "Primary"
            let quality = item["quality"] as? String ?? json["quality"] as? String ?? "HLS"
            let label = item["name"] as? String ?? "Stream \(index + 1)"
            return Stream(id: "7movies:\(lane):\(index)", name: "7Movies · \(provider)",
                          detail: quality + " · " + label, url: url, priority: item["direct"] as? Bool == true ? 0 : 1, audioLanguages: AudioLanguage.tags(item, labels: [label, quality]))
        }
        return StreamReport(streams: streams, messages: streams.isEmpty ? ["7Movies: no playable streams found."] : [])
    }
}

struct RiveResolver: TMDBWebsiteResolver {
    var http = HTTPClient()
    let root = URL(string: "https://scrapper.rivestream.app/api/provider")!
    func streams(tmdbID: Int, type: String, episode: Episode?) async throws -> StreamReport {
        await withTaskGroup(of: StreamReport.self) { group in
            // The public provider list includes inactive lanes. These two were verified for this preview.
            for provider in ["citadel", "primevids", "riven", "rift"] {
                group.addTask {
                    do {
                        var parts = URLComponents(url: root, resolvingAgainstBaseURL: false)!
                        parts.queryItems = [URLQueryItem(name: "provider", value: provider), URLQueryItem(name: "id", value: String(tmdbID))]
                        if type == "series", let episode {
                            parts.queryItems! += [URLQueryItem(name: "season", value: String(episode.season)), URLQueryItem(name: "episode", value: String(episode.episode))]
                        }
                        var request = URLRequest(url: parts.url!)
                        request.setValue("https://www.rivestream.app/", forHTTPHeaderField: "Referer")
                        let json = try await http.json(request)
                        return Self.parse(json, provider: provider)
                    } catch { return StreamReport(messages: ["Rive · \(provider): \(error.localizedDescription)"]) }
                }
            }
            var report = StreamReport()
            for await result in group { report.streams += result.streams; report.messages += result.messages }
            return report
        }
    }
    static func nativeURL(_ value: URL) -> URL? {
        var url = value
        // This public web client adds a CORS-only relay. Native playback can use the supplied media URL directly.
        if url.host == "cors.corsflix.net", ["/m3u8", "/proxy"].contains(url.path),
           let raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "url" })?.value,
           let direct = URL(string: raw) { url = direct }
        guard ["http", "https"].contains(url.scheme), url.host != nil, url.user == nil, url.password == nil else { return nil }
        return url
    }
    static func parse(_ json: [String: Any], provider: String) -> StreamReport {
        let data = json["data"] as? [String: Any]
        let raw = data?["sources"] as? [[String: Any]] ?? []
        let streams: [Stream] = raw.enumerated().compactMap { index, item in
            guard let string = item["url"] as? String, let rawURL = URL(string: string),
                  let url = Self.nativeURL(rawURL) else { return nil }
            return Stream(id: "rive:\(provider):\(index)", name: "Rive · \(item["source"] as? String ?? provider)",
                          detail: item["quality"] as? String ?? "HLS", url: url, audioLanguages: AudioLanguage.tags(item, labels: [item["quality"] as? String ?? ""]))
        }
        return StreamReport(streams: streams, messages: streams.isEmpty ? ["Rive · \(provider): no streams found."] : [])
    }
}

struct StreamingProvider: MediaProvider {
    var http = HTTPClient()
    let addons: AddonProvider
    var websites: [WebsiteSource]
    func catalog(type: String, query: String) async throws -> [Media] { try await addons.catalog(type: type, query: query) }
    func details(_ media: Media) async throws -> Media { try await addons.details(media) }
    func streams(_ media: Media, episode: Episode?) async throws -> StreamReport {
        var report = StreamReport()
        for await partial in reports(media, episode: episode) { report.merge(partial) }
        return report
    }
    func reports(_ media: Media, episode: Episode?) -> AsyncStream<StreamReport> {
        AsyncStream { continuation in
            let task = Task {
                var operations: [@Sendable () async -> StreamReport] = []
                if addons.addons.contains(where: \.enabled) {
                    operations.append {
                        (try? await addons.streams(media, episode: episode)) ?? StreamReport(messages: ["Streaming add-ons could not be reached."])
                    }
                }
                let enabled = websites.filter(\.enabled)
                let matches = enabled.filter { $0.matches(media) }
                let cineruvSources = matches.filter(\.sharesCineruvLookup)
                for website in matches {
                    if website.sharesCineruvLookup && website.id != cineruvSources.first?.id { continue }
                    let companion = website.sharesCineruvLookup ? cineruvSources.dropFirst().first : nil
                    operations.append {
                        guard let resolver = website.resolver(http: http, companion: companion) else { return StreamReport(messages: ["\(website.name): adapter unavailable."]) }
                        do { return try await resolver.streams(media, episode: episode) }
                        catch {
                            let names = [website.name, companion?.name].compactMap { $0 }.joined(separator: " / ")
                            return StreamReport(messages: ["\(names): \(error.localizedDescription)"])
                        }
                    }
                }
                if matches.isEmpty && !enabled.isEmpty {
                    continuation.yield(StreamReport(messages: ["The enabled website sources could not match this title’s identifiers."]))
                } else if operations.isEmpty {
                    continuation.yield(StreamReport(messages: ["Enable a website source or add-on in Sources."]))
                }
                await withTaskGroup(of: StreamReport.self) { group in
                    var iterator = operations.makeIterator()
                    for _ in 0..<min(3, operations.count) {
                        if let operation = iterator.next() { group.addTask { await operation() } }
                    }
                    while let result = await group.next() {
                        guard !Task.isCancelled else { group.cancelAll(); break }
                        continuation.yield(result)
                        if let operation = iterator.next() { group.addTask { await operation() } }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

extension StreamReport {
    mutating func merge(_ other: StreamReport) {
        for stream in other.streams {
            if let index = streams.firstIndex(where: { $0.url == stream.url }) {
                streams[index].audioLanguages = Array(Set(streams[index].audioLanguages + stream.audioLanguages)).sorted()
                streams[index].priority = min(streams[index].priority, stream.priority)
                if streams[index].referer == nil { streams[index].referer = stream.referer }
                if streams[index].fileExtension == nil { streams[index].fileExtension = stream.fileExtension }
            } else { streams.append(stream) }
        }
        messages += other.messages.filter { !messages.contains($0) }
        streams.sort { ($0.priority, $0.name, $0.detail, $0.id) < ($1.priority, $1.name, $1.detail, $1.id) }
    }
}
