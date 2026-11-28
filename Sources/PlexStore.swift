import SwiftUI

@MainActor
final class PlexStore: ObservableObject {
    @Published var linked = false
    @Published var servers: [PlexServer] = []
    @Published var libraries: [PlexLibrary] = []
    @Published var selection: PlexSelection {
        didSet {
            if let data = try? JSONEncoder().encode(selection) { UserDefaults.standard.set(data, forKey: "iStreamPlexSelection") }
        }
    }
    @Published var message: String?
    @Published var busy = false
    @Published var pin: PlexPIN?
    let client: PlexClient
    private var linking: Task<Void, Never>?
    init() {
        let saved = UserDefaults.standard.data(forKey: "iStreamPlexSelection")
        selection = saved.flatMap { try? JSONDecoder().decode(PlexSelection.self, from: $0) } ?? PlexSelection()
        let identifier = UserDefaults.standard.string(forKey: "iStreamPlexClientIdentifier") ?? UUID().uuidString
        UserDefaults.standard.set(identifier, forKey: "iStreamPlexClientIdentifier")
        client = PlexClient(clientIdentifier: identifier)
        Task {
            do { linked = try await client.isLinked(); if linked { await refresh() } }
            catch { message = error.localizedDescription }
        }
    }
    var movieLibraries: [PlexLibrary] { libraries.filter { $0.type == "movie" } }
    var tvLibraries: [PlexLibrary] { libraries.filter { $0.type == "show" } }
    var stateKey: String { "\(linked)|\(selection.key)" }
    func beginLink() {
        cancelLink(); busy = true; message = nil
        linking = Task {
            do {
                let value = try await client.beginLink()
                try Task.checkCancellation()
                pin = value; busy = false
                message = "Enter this code at plex.tv/link."
                while !Task.isCancelled {
                    if try await client.poll(value) {
                        linked = true; pin = nil
                        await refresh()
                        return
                    }
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                }
            } catch {
                guard !Task.isCancelled else { return }
                message = error.localizedDescription; pin = nil; busy = false
            }
        }
    }
    func cancelLink() { linking?.cancel(); linking = nil; pin = nil; busy = false }
    func disconnect() async {
        cancelLink()
        do {
            try await client.disconnect()
            linked = false; servers = []; libraries = []; selection = PlexSelection(); message = nil
        } catch { message = error.localizedDescription }
    }
    func refresh() async {
        busy = true; message = nil
        defer { busy = false }
        do {
            servers = try await client.servers()
            if !servers.contains(where: { $0.id == selection.serverID }) {
                selection.serverID = servers.count == 1 ? servers[0].id : ""
            }
            if !selection.serverID.isEmpty { await selectServer(selection.serverID) }
            else { libraries = []; message = servers.isEmpty ? "No Plex Media Servers are available to this account." : "Choose a Plex server." }
        } catch { message = error.localizedDescription }
    }
    func selectServer(_ id: String) async {
        let sameServer = selection.serverID == id
        selection.serverID = id; libraries = []; message = nil
        if !sameServer { selection.movieLibraryID = ""; selection.tvLibraryID = "" }
        guard !id.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            let result = try await client.libraries(server: id)
            guard selection.serverID == id else { return }
            libraries = result
            let saved = UserDefaults.standard.dictionary(forKey: "iStreamPlexLibraries.\(id)") as? [String: String] ?? [:]
            let movies = saved["movies"] ?? selection.movieLibraryID
            let tv = saved["tv"] ?? selection.tvLibraryID
            selection.movieLibraryID = movieLibraries.contains { $0.id == movies } ? movies : (movieLibraries.count == 1 ? movieLibraries[0].id : "")
            selection.tvLibraryID = tvLibraries.contains { $0.id == tv } ? tv : (tvLibraries.count == 1 ? tvLibraries[0].id : "")
        } catch { if selection.serverID == id { message = error.localizedDescription } }
    }
    func rememberLibraries() {
        UserDefaults.standard.set(["movies": selection.movieLibraryID, "tv": selection.tvLibraryID], forKey: "iStreamPlexLibraries.\(selection.serverID)")
    }
}

struct PlexProvider: MediaProvider {
    let client: PlexClient
    let selection: PlexSelection
    func catalog(type: String, query: String) async throws -> [Media] { try await client.catalog(selection: selection, type: type, query: query) }
    func details(_ media: Media) async throws -> Media { try await client.details(media) }
    func streams(_ media: Media, episode: Episode?) async throws -> StreamReport { try await client.streams(media, episode: episode, selection: selection) }
}

#if !ISTREAM_LEGACY
struct PlexArtwork: View {
    let media: Media
    var backdrop = false
    @EnvironmentObject private var plex: PlexStore
    @State private var data: Data?
    var body: some View {
        Group {
            if let data {
                #if os(macOS)
                if let image = NSImage(data: data) { Image(nsImage: image).resizable() }
                #else
                if let image = UIImage(data: data) { Image(uiImage: image).resizable() }
                #endif
            } else { Rectangle().fill(.white.opacity(0.06)).overlay { Image(systemName: "film").foregroundStyle(.secondary) } }
        }
        .task(id: media.key + "|\(backdrop)") {
            if let reference = media.plex { data = try? await plex.client.artwork(reference, backdrop: backdrop) }
        }
    }
}
#endif
