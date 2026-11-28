import Foundation

enum PlaybackQuality {
    static let autoPlayPreferenceKey = "iStreamAutoPlayHighestQuality"

    // The resolver supplies these labels before playback. Adaptive and unlabeled streams
    // have no guaranteed resolution and rank below a known one.
    private static let tiers: [(Int, String)] = [
        (4320, #"\b(?:4320p?|8k)\b"#),
        (2160, #"\b(?:2160p?|4k|uhd|ultra[ -]?hd)\b"#),
        (1440, #"\b(?:1440p?|qhd|2k)\b"#),
        (1080, #"\b(?:1080[pi]?|fhd|full[ -]?hd)\b"#),
        (900, #"\b900p\b"#), (720, #"\b(?:720p?|hd)\b"#),
        (576, #"\b576[pi]?\b"#), (480, #"\b(?:480[pi]?|sd)\b"#),
        (360, #"\b360p?\b"#), (240, #"\b240p?\b"#)
    ]

    static func ordered(_ streams: [Stream]) -> [Stream] {
        let ranked = streams.enumerated().map { index, stream in
            let label = stream.detail.lowercased()
            let resolution = tiers.first { label.range(of: $0.1, options: .regularExpression) != nil }?.0 ?? 0
            return (stream: stream, resolution: resolution, index: index)
        }
        return ranked.sorted {
            if $0.resolution != $1.resolution { return $0.resolution > $1.resolution }
            if $0.stream.priority != $1.stream.priority { return $0.stream.priority < $1.stream.priority }
            return $0.index < $1.index
        }.map(\.stream)
    }
}
