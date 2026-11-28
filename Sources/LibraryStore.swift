import SwiftUI

enum VideoSubtitleMode { case automatic, off }

struct WatchRecord: Codable, Identifiable {
    let media: Media
    let episode: Episode?
    var seconds: Double
    var completed: Bool
    var updated: Date
    var id: String { media.key + "|" + (episode?.id ?? "movie") }
}

@MainActor
final class LibraryStore: ObservableObject {
    @Published var websites: [WebsiteSource] = WebsiteSource.defaults { didSet { save(websites, "websites") } }
    @Published var addons: [Addon] = [] { didSet { save(addons, "addons") } }
    @Published var watchlist: [Media] = [] { didSet { save(watchlist, "watchlist") } }
    @Published var history: [WatchRecord] = [] { didSet { save(history, "history") } }
    let animeSites = AnimeSite.load()
    @Published var disabledAnimeSites: Set<String> = [] { didSet { save(disabledAnimeSites, "disabledAnimeSites") } }
    var anime: AnimeProvider { AnimeProvider(sites: animeSites.filter { !disabledAnimeSites.contains($0.id) }) }
    let plex = PlexStore()
    private let defaults = UserDefaults.standard
    init() {
        websites = WebsiteSource.restoring(load("websites") ?? [])
        addons = load("addons") ?? []
        disabledAnimeSites = load("disabledAnimeSites") ?? []
        watchlist = (load("watchlist") as [Media]? ?? []).filter { $0.provider != "archive" }
        history = (load("history") as [WatchRecord]? ?? []).filter { $0.media.provider != "archive" }
    }
    var provider: AddonProvider { AddonProvider(addons: addons) }
    var streaming: StreamingProvider { StreamingProvider(addons: provider, websites: websites) }
    func source(for media: Media) -> any MediaProvider {
        if media.provider == "anime" { return anime }
        if media.plex != nil { return PlexProvider(client: plex.client, selection: plex.selection) }
        return streaming
    }
    func reports(_ media: Media, episode: Episode?) -> AsyncStream<StreamReport> {
        if media.provider == "anime" { return anime.reports(media, episode: episode) }
        let web = streaming
        let client = plex.client
        let selection = plex.selection
        let enabled = plex.linked && selection.enabled
        let external = Media(id: media.imdbID ?? media.id, provider: "addons", type: media.type, title: media.title,
                             poster: media.poster, summary: media.summary, year: media.year, tmdbID: media.tmdbID, imdbID: media.imdbID)
        let externalEpisode = episode.map { e in
            Episode(id: media.plex != nil ? "\(media.imdbID ?? media.id):\(e.season):\(e.episode)" : e.id,
                    title: e.title, season: e.season, episode: e.episode)
        }
        return AsyncStream { continuation in
            let task = Task {
                await withTaskGroup(of: Void.self) { group in
                    group.addTask {
                        for await report in web.reports(external, episode: externalEpisode) {
                            guard !Task.isCancelled else { break }
                            continuation.yield(report)
                        }
                    }
                    if enabled {
                        group.addTask {
                            do {
                                let report = try await client.streams(media, episode: episode, selection: selection)
                                if !Task.isCancelled { continuation.yield(report) }
                            } catch {
                                if !Task.isCancelled { continuation.yield(StreamReport(messages: ["Plex: \(error.localizedDescription)"])) }
                            }
                        }
                    }
                    await group.waitForAll()
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    func isSaved(_ media: Media) -> Bool { watchlist.contains { $0.key == media.key } }
    func toggleSaved(_ media: Media) {
        if isSaved(media) { watchlist.removeAll { $0.key == media.key } }
        else { watchlist.insert(snapshot(media), at: 0) }
    }
    func record(_ media: Media, episode: Episode?) -> WatchRecord? {
        history.first { $0.media.key == media.key && $0.episode?.id == episode?.id }
    }
    func update(_ media: Media, episode: Episode?, seconds: Double, completed: Bool) {
        guard seconds.isFinite, seconds >= 0 else { return }
        if !completed && seconds < 5 { return }
        let old = record(media, episode: episode)
        let value = WatchRecord(media: snapshot(media), episode: episode, seconds: seconds,
                                completed: completed || (old?.completed ?? false), updated: Date())
        history.removeAll { $0.id == value.id }
        history.insert(value, at: 0)
        history = Array(history.prefix(100))
    }
    func add(_ input: String) async throws {
        let addon = try await provider.install(input)
        addons.removeAll { $0.id == addon.id }
        addons.append(addon)
    }
    private func snapshot(_ media: Media) -> Media {
        var result = media
        result.episodes = []
        result.summary = String(result.summary.prefix(600))
        return result
    }
    private func load<T: Decodable>(_ key: String) -> T? {
        guard let data = defaults.data(forKey: "iStream.v1." + key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
    private func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: "iStream.v1." + key) }
    }
}
