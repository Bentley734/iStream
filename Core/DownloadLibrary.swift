import Foundation

struct DownloadedVideo: Codable, Identifiable, Sendable {
    let id: UUID
    let sourceID: String
    let source: String
    let media: Media
    let episode: Episode?
    let filename: String
    let bytes: Int64
    let date: Date
    var audioLanguages: [String]? = nil

    var title: String { Self.title(media, episode: episode) }

    static func title(_ media: Media, episode: Episode?) -> String {
        guard let episode else { return media.title }
        return "\(media.title) · S\(episode.season) E\(episode.episode)"
    }

    static func sourceID(_ media: Media, episode: Episode?, stream: Stream) -> String {
        [media.key, episode?.id ?? "", stream.id].joined(separator: "|")
    }
}

struct DownloadLibrary: Sendable {
    let folder: URL

    var records: [DownloadedVideo] {
        let files = FileManager.default
        let directories = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return directories.compactMap { directory -> DownloadedVideo? in
            guard let data = try? Data(contentsOf: directory.appendingPathComponent("Info.json")),
                  let record = try? JSONDecoder().decode(DownloadedVideo.self, from: data),
                  directory.lastPathComponent == record.id.uuidString,
                  file(for: record) != nil else { return nil }
            return record
        }.sorted { $0.date > $1.date }
    }

    func file(for record: DownloadedVideo) -> URL? {
        guard !record.filename.isEmpty, record.filename == (record.filename as NSString).lastPathComponent,
              ![".", ".."].contains(record.filename) else { return nil }
        let file = directory(for: record).appendingPathComponent(record.filename)
        guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
        return file
    }

    func download(_ stream: Stream, media: Media, episode: Episode?, session: URLSession = .shared) async throws -> DownloadedVideo {
        guard let ext = stream.downloadableExtension else { throw SourceError.invalidResponse }
        var request = URLRequest(url: stream.url)
        if let referer = stream.referer { request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer") }
        let (temp, response) = try await session.streamDownload(for: request)
        defer { try? FileManager.default.removeItem(at: temp) }
        try Task.checkCancellation()
        guard let response = response as? HTTPURLResponse, response.url?.scheme == "https" else {
            throw SourceError.invalidResponse
        }
        guard response.statusCode == 200 else { throw SourceError.http(response.statusCode) }
        return try save(temp, stream: stream, media: media, episode: episode, ext: ext)
    }

    func save(_ temporaryFile: URL, stream: Stream, media: Media, episode: Episode?, ext: String) throws -> DownloadedVideo {
        guard ext == stream.downloadableExtension,
              let size = try temporaryFile.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0,
              try Self.isVideo(temporaryFile, ext: ext) else { throw SourceError.invalidResponse }
        var snapshot = media
        snapshot.episodes = []
        let title = DownloadedVideo.title(media, episode: episode)
        let forbidden = CharacterSet(charactersIn: "/\\:").union(.controlCharacters)
        let cleaned = title.components(separatedBy: forbidden).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        let basename = cleaned.isEmpty ? "Video" : String(cleaned.prefix(50))
        let record = DownloadedVideo(id: UUID(), sourceID: DownloadedVideo.sourceID(media, episode: episode, stream: stream),
                                     source: stream.name, media: snapshot, episode: episode,
                                     filename: "\(basename).\(ext)", bytes: Int64(size), date: Date(), audioLanguages: stream.audioLanguages)
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let stage = folder.appendingPathComponent(".\(record.id.uuidString)", isDirectory: true)
        try files.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: stage) }
        try files.moveItem(at: temporaryFile, to: stage.appendingPathComponent(record.filename))
        try JSONEncoder().encode(record).write(to: stage.appendingPathComponent("Info.json"), options: .atomic)
        try files.moveItem(at: stage, to: directory(for: record))
        return record
    }

    func delete(_ record: DownloadedVideo) throws {
        let directory = directory(for: record)
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    private func directory(for record: DownloadedVideo) -> URL {
        folder.appendingPathComponent(record.id.uuidString, isDirectory: true)
    }

    private static func isVideo(_ file: URL, ext: String) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let bytes = try handle.read(upToCount: 16) ?? Data()
        switch ext {
        case "mkv", "webm": return bytes.starts(with: [0x1a, 0x45, 0xdf, 0xa3])
        case "avi": return bytes.starts(with: Data("RIFF".utf8)) && bytes.dropFirst(8).starts(with: Data("AVI ".utf8))
        case "mpg", "mpeg": return bytes.starts(with: [0, 0, 1, 0xba]) || bytes.starts(with: [0, 0, 1, 0xb3])
        default:
            let atom = String(decoding: bytes.dropFirst(4).prefix(4), as: UTF8.self)
            return ["ftyp", "moov", "mdat", "wide", "free", "skip", "pnot"].contains(atom)
        }
    }
}
