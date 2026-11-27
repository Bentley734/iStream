import Foundation

struct PublishedRelease {
    let version: String
    let page: URL
    let asset: URL
    let digest: String
    let size: Int

    enum Platform {
        case macOS, iOS, tvOS

        func filename(tag: String) -> String {
            switch self {
            case .macOS: "iStream-macOS-\(tag).zip"
            case .iOS: "iStream-iOS-\(tag)-unsigned.ipa"
            case .tvOS: "iStream-tvOS-\(tag)-unsigned.ipa"
            }
        }
    }

    static let repository = "https://github.com/Bentley734/iStream"
    static let endpoint = URL(string: "https://api.github.com/repos/Bentley734/iStream/releases?per_page=30")!

    static func newer(in data: Data, than current: String, platform: Platform) throws -> Self? {
        guard let releases = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw UpdateError("GitHub returned invalid release information.")
        }
        var available: [Self] = []
        for release in releases {
            guard release["draft"] as? Bool == false,
                  let tag = release["tag_name"] as? String, tag.range(of: #"^v[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil,
                  let page = release["html_url"] as? String, page == repository + "/releases/tag/" + tag,
                  let pageURL = URL(string: page),
                  let assets = release["assets"] as? [[String: Any]] else { continue }
            let version = String(tag.dropFirst())
            guard version.compare(current, options: .numeric) == .orderedDescending else { continue }
            let name = platform.filename(tag: tag)
            let matching = assets.filter { $0["name"] as? String == name }
            guard matching.count == 1, let item = matching.first, item["state"] as? String == "uploaded",
                  let address = item["browser_download_url"] as? String, address == repository + "/releases/download/" + tag + "/" + name,
                  let asset = URL(string: address),
                  let digest = item["digest"] as? String,
                  digest.range(of: #"^sha256:[0-9a-fA-F]{64}$"#, options: .regularExpression) != nil,
                  let size = item["size"] as? Int, size > 0, size <= 128 * 1024 * 1024 else { continue }
            available.append(Self(version: version, page: pageURL, asset: asset, digest: String(digest.dropFirst(7)).lowercased(), size: size))
        }
        return available.max { $0.version.compare($1.version, options: .numeric) == .orderedAscending }
    }
}

struct UpdateError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}
