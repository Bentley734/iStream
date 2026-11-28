import CommonCrypto
import Foundation

struct KotoPlayResolver: Sendable {
    let http: HTTPClient
    private static let origin = URL(string: "https://kotoplay.to/")!
    private static let player = URL(string: "https://megaplay.buzz/")!

    func streams(site: AnimeSite, media: Media, episode: Int) async -> [Stream] {
        guard let id = Int(media.id), id > 0, episode > 0 else { return [] }
        let titles = [media.title, media.animeSearchTitle].compactMap { $0 }.filter { !$0.isEmpty }
        var slug: String?
        var tried = Set<String>()
        for title in titles where tried.insert(title).inserted {
            let result = await json(Self.origin, "data/suggest", [.init(name: "q", value: title)])
            slug = (result?["anime"] as? [[String: Any]])?.first { $0["ani_id"] as? Int == id }?["slug"] as? String
            if slug != nil { break }
        }
        guard let slug,
              let anime = await json(Self.origin, "data/anime", [.init(name: "slug", value: slug)]),
              let match = (anime["anime"] as? [[String: Any]])?.first(where: { $0["ani_id"] as? Int == id && $0["slug"] as? String == slug }),
              let chapters = match["chapters"] as? [[String: Any]],
              let chapter = chapters.first(where: { Self.number($0["chapter_number"]) == episode }),
              let chapterID = Self.number(chapter["id"]), chapterID > 0,
              let servers = await json(Self.origin, "data/servers", [.init(name: "chapter", value: String(chapterID))]),
              Self.number(servers["chapter_id"]) == chapterID,
              let lanes = servers["servers"] as? [String: [[String: Any]]] else { return [] }

        return await withTaskGroup(of: Stream?.self) { group in
            for (mode, language) in [("sub", media.animeOriginalLanguage), ("dub", "en")] {
                let embeds = (lanes[mode] ?? []).compactMap { ($0["link"] as? String).flatMap(URL.init(string:)) }
                // Use the default MegaPlay embed. Some alternate servers require their browser-specific player.
                guard let embed = embeds.first(where: { Self.playerEmbed($0, mode: mode) }) else { continue }
                group.addTask { await resolve(embed, site: site, mode: mode, language: language) }
            }
            var result: [Stream] = []
            for await stream in group { if let stream { result.append(stream) } }
            return result
        }
    }

    private func resolve(_ embed: URL, site: AnimeSite, mode: String, language: String?) async -> Stream? {
        var page = URLRequest(url: embed)
        page.setValue(Self.origin.absoluteString, forHTTPHeaderField: "Referer")
        guard let data = try? await http.data(page, timeout: 8),
              let playerID = Self.playerID(String(decoding: data, as: UTF8.self)),
              let payload = await json(Self.player, "stream/getSourcesNew", [.init(name: "id", value: playerID)], referer: embed),
              let address = Self.sourceAddress(payload), let url = URL(string: address),
              url.scheme == "https", url.host != nil, url.user == nil, url.password == nil,
              url.pathExtension.lowercased() == "m3u8" else { return nil }

        var request = URLRequest(url: url)
        request.setValue(Self.player.absoluteString, forHTTPHeaderField: "Referer")
        request.setValue("bytes=0-16383", forHTTPHeaderField: "Range")
        guard let playlist = try? await http.data(request, timeout: 8),
              String(decoding: playlist, as: UTF8.self).hasPrefix("#EXTM3U") else { return nil }
        let heights = String(decoding: playlist, as: UTF8.self).split(separator: "\n")
            .filter { $0.hasPrefix("#EXT-X-STREAM-INF:") }
            .compactMap { Self.capture(#"\bRESOLUTION=\d+x(\d+)"#, in: String($0)).flatMap(Int.init) }
        let detail = heights.max().map { "\($0)p · MegaPlay" } ?? "HLS · MegaPlay"
        return Stream(id: site.id + "|" + mode, name: site.name, detail: detail, url: url,
                      audioLanguages: language.map { [$0] } ?? [], referer: Self.player)
    }

    private func json(_ origin: URL, _ path: String, _ query: [URLQueryItem], referer: URL? = nil) async -> [String: Any]? {
        var endpoint = URLComponents(url: origin.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        endpoint?.queryItems = query
        guard let url = endpoint?.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let referer {
            request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer")
            request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        }
        return try? await http.json(request, timeout: 8)
    }

    static func playerEmbed(_ url: URL, mode: String) -> Bool {
        url.scheme == "https" && url.host == player.host && url.port == nil && url.user == nil && url.password == nil &&
            url.query == nil && url.fragment == nil && url.lastPathComponent == mode &&
            (url.path.hasPrefix("/stream/s-2/") || url.path.hasPrefix("/stream/mal/"))
    }

    static func playerID(_ html: String) -> String? {
        guard let player = capture(#"(?is)(<div\b[^>]*\bid=["']megaplay-player["'][^>]*>)"#, in: html) else { return nil }
        return capture(#"(?i)\bdata-id=["']([0-9]{1,12})["']"#, in: player)
    }

    static func sourceAddress(_ payload: [String: Any]) -> String? {
        if let file = payload["file"] as? String { return file }
        if let source = (payload["sources"] as? [[String: Any]])?.first?["file"] as? String { return source }
        guard let encoded = payload["enc"] as? String, encoded.count <= 8192 else { return nil }
        let base64 = encoded.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let cipher = Data(base64Encoded: base64 + String(repeating: "=", count: (4 - base64.count % 4) % 4)) else { return nil }
        // MegaPlay's public web player wraps its JSON response in AES-CBC.
        var key = Array("i?LMTAx0Q6,:}50U".utf8)
        key += Array(repeating: 0, count: kCCKeySizeAES256 - key.count)
        let iv = Array("W0;27ToaUpl_P%'c".utf8)
        var output = Data(count: cipher.count + kCCBlockSizeAES128)
        let capacity = output.count
        var written = 0
        let status = cipher.withUnsafeBytes { input in
            output.withUnsafeMutableBytes { buffer in
                CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                        key, key.count, iv, input.baseAddress, cipher.count, buffer.baseAddress, capacity, &written)
            }
        }
        guard status == kCCSuccess,
              let body = (try? JSONSerialization.jsonObject(with: output.prefix(written))) as? [String: Any] else { return nil }
        return body["file"] as? String
    }

    private static func number(_ value: Any?) -> Int? {
        (value as? Int) ?? (value as? String).flatMap(Int.init)
    }

    private static func capture(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}
