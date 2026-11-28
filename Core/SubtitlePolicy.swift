import Foundation

struct PlaybackTrack: Identifiable, Equatable {
    let id: Int32
    let name: String
    var language: String?

    var knownLanguage: AudioLanguage? {
        AudioLanguage.allCases.first { $0.matchesAudioTrack(languageTag: language, name: name) }
    }
}

enum PlaybackSubtitles {
    static func automatic(preference: AudioLanguage, audio: PlaybackTrack?, audioCount: Int,
                          sourceLanguages: [String], subtitles: [PlaybackTrack]) -> Int32 {
        let target: AudioLanguage = preference == .all ? .en : preference
        let tagged = Set(sourceLanguages.compactMap(AudioLanguage.init(rawValue:)).filter { $0 != .all })
        let assumed = audioCount <= 1 && tagged.count == 1 ? tagged.first : nil
        guard let spoken = audio?.knownLanguage ?? assumed, spoken != target else { return -1 }
        return subtitles.first { $0.knownLanguage == target }?.id ?? -1
    }
}
