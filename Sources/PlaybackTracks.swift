import Foundation
#if os(macOS)
import VLCKit
#elseif os(iOS)
import MobileVLCKit
#elseif os(tvOS)
import TVVLCKit
#endif

extension VLCMediaPlayer {
    func playbackTracks(audio: Bool) -> [PlaybackTrack] {
        let ids = (audio ? audioTrackIndexes : videoSubTitlesIndexes) as? [NSNumber] ?? []
        let names = (audio ? audioTrackNames : videoSubTitlesNames) as? [String] ?? []
        let kind = audio ? VLCMediaTracksInformationTypeAudio : VLCMediaTracksInformationTypeText
        var languages: [Int32: String] = [:]
        for metadata in media?.tracksInformation as? [[String: Any]] ?? [] {
            guard metadata[VLCMediaTracksInformationType] as? String == kind,
                  let index = metadata[VLCMediaTracksInformationId] as? NSNumber,
                  let language = metadata[VLCMediaTracksInformationLanguage] as? String else { continue }
            languages[index.int32Value] = language
        }
        return ids.enumerated().compactMap { index, id in
            guard id.int32Value >= 0 else { return nil }
            return PlaybackTrack(id: id.int32Value, name: names.indices.contains(index) ? names[index] : "Track \(index + 1)",
                                 language: languages[id.int32Value])
        }
    }
}
