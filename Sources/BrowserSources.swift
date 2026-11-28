#if !os(tvOS)
import SwiftUI

struct BrowserSources: View {
    let media: Media
    let episode: Episode?
    @State private var expanded = false
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        if media.provider == "anime" {
            let sites = library.anime.sites
            if !sites.isEmpty {
                DisclosureGroup("Watch in browser", isExpanded: $expanded) {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(sites) { source in
                            Link(destination: source.link(title: media.animeSearchTitle ?? media.title)) {
                                Label(source.name + (source.query == nil ? " · Website" : ""), systemImage: "arrow.up.right.square")
                            }
                        }
                    }.padding(.vertical, 8)
                }
            }
        } else if let id = media.tmdbID,
           let title = try? WebsiteTitlePath(tmdbID: id, type: media.type, episode: episode) {
            DisclosureGroup("Watch in browser", isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("These sites use their own player and audio settings.")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(BrowserSource.starred) { source in
                        Link(destination: source.url(for: title)) {
                            Label(source.name, systemImage: "arrow.up.right.square")
                        }
                    }
                }
                .padding(.vertical, 8)
            }
        }
    }
}

private struct BrowserSource: Identifiable {
    let name: String
    let origin: String
    let route: (WebsiteTitlePath) -> (path: [String], query: [URLQueryItem])
    var id: String { name }

    func url(for title: WebsiteTitlePath) -> URL {
        let (path, query) = route(title)
        let endpoint = HTTPClient.endpoint(URL(string: origin)!, path)
        guard !query.isEmpty else { return endpoint }
        var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        parts.queryItems = query
        return parts.url!
    }

    static let starred: [Self] = [
        Self(name: "Cinejoy", origin: "https://cinejoy.pk") { (["watch"] + $0.components, []) },
        Self(name: "Cinecat", origin: "https://cinecat.eu") { title in
            (["media", "tmdb-\(title.kind)-\(title.id)"] + title.components.dropFirst(2), [])
        },
        Self(name: "Atlantic", origin: "https://atlantic.bz") { (["embed"] + $0.components, []) },
        Self(name: "ShuttleTV", origin: "https://shuttletv.pk") { title in
            (["watch", title.id], title.episode.map { [.init(name: "s", value: String($0.season)), .init(name: "e", value: String($0.episode))] } ?? [])
        },
        Self(name: "FlyStream", origin: "https://flystream.net") { ([$0.kind, $0.id], []) },
        Self(name: "CineLite", origin: "https://cinelite.xyz") { (["watch"] + $0.components, []) },
        Self(name: "ArrowTV", origin: "https://arrowtv.net") { (["watch", $0.kind, $0.id], $0.episodeQuery) },
        Self(name: "Movy", origin: "https://www.movy.sx") { ($0.components, [.init(name: "play", value: "true")]) },
        Self(name: "BingeBang", origin: "https://bingeapi.st") { (["embed"] + $0.components, []) }
    ]
}
#endif
