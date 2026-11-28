import Foundation

@main
struct PreferencesSmoke {
    static func main() async throws {
        let unknown = Stream(id: "unknown", name: "Fixture", detail: "", url: URL(string: "https://example.com/unknown.m3u8")!)
        precondition(AudioLanguage.es.matchesAudioTrack(languageTag: "es-MX", name: "Track 2"))
        precondition(AudioLanguage.fr.matchesAudioTrack(languageTag: "fre", name: "Track 3"))
        precondition(AudioLanguage.es.matchesAudioTrack(languageTag: "und", name: "Track 2 - [Spanish]"))
        precondition(AudioLanguage.pt.matchesAudioTrack(languageTag: nil, name: "pt_BR"))
        precondition(!AudioLanguage.en.matchesAudioTrack(languageTag: "jpn", name: "[English]"))
        precondition(!AudioLanguage.it.matchesAudioTrack(languageTag: nil, name: "Make it happen"))
        precondition(!AudioLanguage.es.matchesAudioTrack(languageTag: nil, name: "French / Spanish"))
        precondition(!AudioLanguage.all.matchesAudioTrack(languageTag: "eng", name: "English"))
        let englishAudio = PlaybackTrack(id: 1, name: "Track 1", language: "eng")
        let japaneseAudio = PlaybackTrack(id: 2, name: "Japanese")
        let captions = [PlaybackTrack(id: 3, name: "[French]"), PlaybackTrack(id: 4, name: "English", language: "eng")]
        precondition(PlaybackSubtitles.automatic(preference: .all, audio: englishAudio, audioCount: 1, sourceLanguages: [], subtitles: captions) == -1)
        precondition(PlaybackSubtitles.automatic(preference: .all, audio: japaneseAudio, audioCount: 2, sourceLanguages: ["en"], subtitles: captions) == 4)
        precondition(PlaybackSubtitles.automatic(preference: .fr, audio: englishAudio, audioCount: 2, sourceLanguages: [], subtitles: captions) == 3)
        precondition(PlaybackSubtitles.automatic(preference: .all, audio: nil, audioCount: 1, sourceLanguages: ["ja"], subtitles: captions) == 4)
        precondition(PlaybackSubtitles.automatic(preference: .all, audio: nil, audioCount: 2, sourceLanguages: ["ja"], subtitles: captions) == -1)
        precondition(PlaybackSubtitles.automatic(preference: .zh, audio: japaneseAudio, audioCount: 1, sourceLanguages: [], subtitles: captions) == -1)
        let qualityURL = URL(string: "https://example.com/video.m3u8")!
        let hevc = Stream(id: "full", name: "Plex", detail: "1080p · HEVC", url: qualityURL, priority: -1)
        let fourK = Stream(id: "4k", name: "Test", detail: "HLS · 4K UHD", url: qualityURL, priority: 2)
        let other1080 = Stream(id: "fhd", name: "Test", detail: "FHD", url: qualityURL)
        let unrated = Stream(id: "auto", name: "Test", detail: "Auto", url: qualityURL, priority: -2)
        precondition(PlaybackQuality.ordered([hevc, fourK, unrated]).map(\.id) == ["4k", "full", "auto"])
        precondition(PlaybackQuality.ordered([other1080, unrated, hevc]).map(\.id) == ["full", "fhd", "auto"])
        precondition(PlaybackQuality.ordered([unrated]).first?.id == "auto")
        precondition(PlaybackQuality.ordered([]).isEmpty)
        let english = Stream(id: "en", name: "Fixture", detail: "", url: URL(string: "https://example.com/en.m3u8")!, audioLanguages: ["en"])
        let hindi = Stream(id: "hi", name: "Fixture", detail: "", url: URL(string: "https://example.com/hi.m3u8")!, audioLanguages: ["hi"])
        precondition(!AudioLanguage.en.matches(unknown))
        precondition(AudioLanguage.en.matches(unknown, includeUnknown: true))
        precondition(AudioLanguage.en.matches(english))
        precondition(!AudioLanguage.en.matches(hindi, includeUnknown: true))
        precondition(AudioLanguage.all.matches(unknown))
        precondition(AudioLanguage.codes(["en-US", "pt-BR", "jpn"]) == ["en", "pt", "ja"])
        precondition(AudioLanguage.fromAudioLabels(["1080p | English + Hindi | Subs French"]) == ["en", "hi"])
        precondition(AudioLanguage.tags(["subtitles": [["language": "en"]]]).isEmpty)
        precondition(AudioLanguage.tags(["audioLanguages": ["en", "ta"]]) == ["en", "ta"])
        var saved = WebsiteSource.defaults[0]; saved.enabled = false
        let restored = WebsiteSource.restoring([saved])
        precondition(restored.count == WebsiteSource.defaults.count && !restored[0].enabled)
        precondition(restored.dropFirst().allSatisfy(\.enabled))
        var savedCineruv = WebsiteSource.defaults.first { $0.id == "cineruv" }!
        savedCineruv.enabled = false
        let migrated = WebsiteSource.restoring([savedCineruv])
        precondition(migrated.filter(\.sharesCineruvLookup).allSatisfy { !$0.enabled })
        precondition(WebsiteSource(id: "unsupported", name: "Unsupported", homepage: URL(string: "https://example.com")!).resolver() == nil)
        var report = StreamReport(streams: [english], messages: ["One"])
        report.merge(StreamReport(streams: [english, hindi], messages: ["One", "Two"]))
        precondition(report.streams.count == 2 && report.messages == ["One", "Two"])
        let json: [String: Any] = ["primarySources": [["name": "English video", "url": "/master.m3u8", "language": "en", "type": "hls"]], "allProviders": ["same": [["url": "/master.m3u8", "type": "hls"]], "other": [["url": "/iframe", "type": "iframe"]]]]
        let parsed = try JSONWebsiteResolver.parse(json, id: "cineruv", name: "Cineruv", origin: URL(string: "https://example.com/api/stream")!)
        precondition(parsed.streams.count == 1 && parsed.streams[0].audioLanguages == ["en"])
        let moon = MoonflixResolver.parse(["m3u8": "https://example.com/movie.m3u8", "available": true], backup: true)
        precondition(moon.streams.count == 1 && moon.streams[0].referer?.host == "player.vidzee.wtf")
        let native = RiveResolver.nativeURL(URL(string: "https://cors.corsflix.net/m3u8?url=https%3A%2F%2Fexample.com%2Fvideo.m3u8")!)
        precondition(native?.absoluteString == "https://example.com/video.m3u8")
        print("PASS: language filter, optional unknowns, automatic subtitles, ISO aliases, preference migration, deduplication, new adapters")
    }
}
