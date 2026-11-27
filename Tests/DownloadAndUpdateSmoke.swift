import Foundation

@main
struct DownloadAndUpdateSmoke {
    static func main() throws {
        let scratch = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let library = DownloadLibrary(folder: scratch.appending(path: "Library"))
        let media = Media(id: "tt0000001", provider: "addons", type: "movie", title: "Sample/Title")
        let file = Stream(id: "video", name: "Fixture", detail: "HD", url: URL(string: "https://example.com/file.mp4?token=private")!)
        let playlist = Stream(id: "playlist", name: "Fixture", detail: "HLS", url: URL(string: "https://example.com/master.m3u8")!)
        precondition(playlist.downloadableExtension == nil && file.downloadableExtension == "mp4")
        let source = scratch.appending(path: "payload")
        try Data("<html>Access denied</html>".utf8).write(to: source)
        precondition((try? library.save(source, stream: file, media: media, episode: nil, ext: "mp4")) == nil)
        try Data([0, 0, 0, 16] + Array("ftypmp42".utf8)).write(to: source)
        let record = try library.save(source, stream: file, media: media, episode: nil, ext: "mp4")
        precondition(record.filename == "Sample-Title.mp4" && library.records.map(\.id) == [record.id])
        precondition(library.file(for: record)?.isFileURL == true)
        let info = library.folder.appending(path: record.id.uuidString).appending(path: "Info.json")
        let metadata = try String(contentsOf: info, encoding: .utf8)
        precondition(!metadata.contains("token=private"))
        try library.delete(record)
        precondition(library.records.isEmpty && library.file(for: record) == nil)
        print("PASS: downloadable files, media validation, persistent library, and deletion")

        let root = PublishedRelease.repository
        let tag = "v0.2.10"
        let name = PublishedRelease.Platform.macOS.filename(tag: tag)
        let asset: [String: Any] = [
            "name": name, "state": "uploaded", "size": 1234, "digest": "sha256:" + String(repeating: "a", count: 64),
            "browser_download_url": "\(root)/releases/download/\(tag)/\(name)"
        ]
        let release: [String: Any] = ["tag_name": tag, "draft": false, "prerelease": true,
                                      "html_url": "\(root)/releases/tag/\(tag)", "assets": [asset]]
        let data = try JSONSerialization.data(withJSONObject: [release])
        let update = try PublishedRelease.newer(in: data, than: "0.2.9", platform: .macOS)
        precondition(update?.version == "0.2.10" && update?.size == 1234)
        let current = try PublishedRelease.newer(in: data, than: "0.2.10", platform: .macOS)
        let missing = try PublishedRelease.newer(in: data, than: "0.2.9", platform: .iOS)
        precondition(current == nil && missing == nil)
        precondition(Q62Resolver.playlistURL("/stream/movie/asset/master.m3u8?token=example")?.host == "proxy.7movie.ws")
        precondition(Q62Resolver.playlistURL("//example.com/stream/master.m3u8") == nil)
        print("PASS: numeric release ordering, exact platform asset matching, preview releases, Q62 playlist URL validation")
    }
}
