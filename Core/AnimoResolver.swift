import Foundation

struct AnimoResolver: Sendable {
    let http: HTTPClient

    func streams(site: AnimeSite, media: Media, episode: Int) async -> [Stream] {
        guard episode > 0 else { return [] }
        var attempted = Set<String>()
        for title in [media.title, media.animeSearchTitle ?? media.title] {
            let slug = Self.slug(title)
            guard !slug.isEmpty, attempted.insert(slug).inserted else { continue }
            let page = site.homepage.appendingPathComponent("\(slug)-episode-\(episode)", isDirectory: true)
            guard let html = try? await load(page), !Task.isCancelled else { continue }
            let items = Self.episodeVideos(html, page: page, number: episode)
            let streams = await withTaskGroup(of: Stream?.self) { group in
                for url in items {
                    group.addTask {
                        let detail: String
                        if url.pathExtension.lowercased() == "m3u8" {
                            guard let playlist = try? await load(url), playlist.hasPrefix("#EXTM3U") else { return nil }
                            let heights = Self.captures(#"(?im)^#EXT-X-STREAM-INF:[^\r\n]*\bRESOLUTION=\d+x(\d+)"#, in: playlist)
                                .compactMap(Int.init)
                            detail = heights.max().map { "\($0)p · Adaptive" } ?? "Adaptive stream"
                        } else { detail = "MP4" }
                        return Stream(id: site.id + "|" + url.absoluteString, name: site.name, detail: detail, url: url)
                    }
                }
                var values: [Stream] = []
                for await value in group { if let value { values.append(value) } }
                return values
            }
            if !streams.isEmpty { return streams }
        }
        return []
    }

    static func episodeVideos(_ html: String, page: URL, number: Int) -> [URL] {
        let scripts = captures(#"(?is)<script\b[^>]*\btype=["']application/ld\+json["'][^>]*>(.*?)</script\s*>"#, in: html)
        var urls = Set<URL>()
        for script in scripts {
            guard let root = (try? JSONSerialization.jsonObject(with: Data(script.utf8))) as? [String: Any],
                  let nodes = root["@graph"] as? [[String: Any]] else { continue }
            let episodeReferences = Set(nodes.compactMap { node -> String? in
                guard node["@type"] as? String == "TVEpisode", node["episodeNumber"] as? Int == number,
                      let address = node["url"] as? String, let canonical = URL(string: address),
                      canonical.scheme == page.scheme, canonical.host == page.host, canonical.path == page.path else { return nil }
                return (node["video"] as? [String: Any])?["@id"] as? String
            })
            for node in nodes {
                guard node["@type"] as? String == "VideoObject", let id = node["@id"] as? String,
                      episodeReferences.contains(id), let value = node["contentUrl"] as? String,
                      let url = URL(string: value), url.scheme == "https", url.host != nil,
                      url.user == nil, url.password == nil, ["m3u8", "mp4"].contains(url.pathExtension.lowercased()) else { continue }
                urls.insert(url)
            }
        }
        return urls.sorted { $0.absoluteString < $1.absoluteString }
    }

    private func load(_ url: URL) async throws -> String {
        let data = try await http.data(URLRequest(url: url), timeout: 8)
        return String(decoding: data, as: UTF8.self)
    }

    private static func slug(_ title: String) -> String {
        title.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX")).lowercased()
            .replacingOccurrences(of: #"['’]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[^a-z0-9]+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    private static func captures(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range(at: 1), in: text).map { String(text[$0]) }
        }
    }
}
