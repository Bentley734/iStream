import SwiftUI

@MainActor
final class DownloadStore: ObservableObject {
    struct Active: Identifiable {
        let id: String
        let title: String
    }

    @Published private(set) var completed: [DownloadedVideo] = []
    @Published private(set) var active: [Active] = []
    @Published var failure: String?
    private var tasks: [String: Task<Void, Never>] = [:]
    private let library: DownloadLibrary

    init() {
        #if os(tvOS)
        let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        #else
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #endif
        library = DownloadLibrary(folder: root.appendingPathComponent("iStream/Downloads", isDirectory: true))
        completed = library.records
    }

    func start(_ stream: Stream, media: Media, episode: Episode?) {
        let id = DownloadedVideo.sourceID(media, episode: episode, stream: stream)
        guard stream.downloadableExtension != nil, tasks[id] == nil,
              !completed.contains(where: { $0.sourceID == id }) else { return }
        active.append(Active(id: id, title: DownloadedVideo.title(media, episode: episode)))
        tasks[id] = Task {
            defer {
                active.removeAll { $0.id == id }
                tasks[id] = nil
            }
            do {
                let item = try await library.download(stream, media: media, episode: episode)
                completed.insert(item, at: 0)
            } catch {
                if !Task.isCancelled { failure = "Couldn’t download \(media.title). \(error.localizedDescription)" }
            }
        }
    }

    func cancel(_ id: String) { tasks[id]?.cancel() }

    func reload() { completed = library.records }

    func delete(_ item: DownloadedVideo) {
        do { try library.delete(item); completed.removeAll { $0.id == item.id } }
        catch { failure = "Couldn’t delete \(item.title). \(error.localizedDescription)" }
    }

    func file(for item: DownloadedVideo) -> URL? { library.file(for: item) }
}
