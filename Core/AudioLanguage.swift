import Foundation

enum AudioLanguage: String, CaseIterable, Identifiable, Sendable {
    case all, en, es, fr, de, it, pt, hi, ta, te, ml, bn, ja, ko, zh, ar, ru, tr, nl, pl, th, id, sv
    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: "All languages"
        case .en: "English"
        case .es: "Spanish"
        case .fr: "French"
        case .de: "German"
        case .it: "Italian"
        case .pt: "Portuguese"
        case .hi: "Hindi"
        case .ta: "Tamil"
        case .te: "Telugu"
        case .ml: "Malayalam"
        case .bn: "Bengali"
        case .ja: "Japanese"
        case .ko: "Korean"
        case .zh: "Chinese"
        case .ar: "Arabic"
        case .ru: "Russian"
        case .tr: "Turkish"
        case .nl: "Dutch"
        case .pl: "Polish"
        case .th: "Thai"
        case .id: "Indonesian"
        case .sv: "Swedish"
        }
    }
    var aliases: [String] {
        switch self {
        case .all: []
        case .en: ["en", "eng", "english"]
        case .es: ["es", "spa", "spanish", "espanol", "español", "castellano", "latino"]
        case .fr: ["fr", "fra", "fre", "french", "francais", "français"]
        case .de: ["de", "deu", "ger", "german", "deutsch"]
        case .it: ["it", "ita", "italian", "italiano"]
        case .pt: ["pt", "por", "portuguese", "português", "portugues", "brazilian"]
        case .hi: ["hi", "hin", "hindi"]
        case .ta: ["ta", "tam", "tamil"]
        case .te: ["te", "tel", "telugu"]
        case .ml: ["ml", "mal", "malayalam"]
        case .bn: ["bn", "ben", "bengali", "bangla"]
        case .ja: ["ja", "jpn", "japanese"]
        case .ko: ["ko", "kor", "korean"]
        case .zh: ["zh", "zho", "chi", "chinese", "mandarin", "cantonese"]
        case .ar: ["ar", "ara", "arabic"]
        case .ru: ["ru", "rus", "russian"]
        case .tr: ["tr", "tur", "turkish"]
        case .nl: ["nl", "nld", "dut", "dutch"]
        case .pl: ["pl", "pol", "polish"]
        case .th: ["th", "tha", "thai"]
        case .id: ["id", "ind", "indonesian"]
        case .sv: ["sv", "swe", "swedish"]
        }
    }
    static func codes(_ value: Any?) -> [String] {
        let values: [String]
        if let string = value as? String { values = [string] }
        else if let strings = value as? [String] { values = strings }
        else if let entries = value as? [[String: Any]] {
            values = entries.compactMap { ($0["language"] ?? $0["lang"] ?? $0["code"] ?? $0["name"]) as? String }
        } else { values = [] }
        let words = Set(values.flatMap { $0.lowercased().components(separatedBy: .letters.inverted) }.filter { !$0.isEmpty })
        return allCases.filter { $0 != .all && !$0.aliases.allSatisfy { !words.contains($0) } }.map(\.rawValue)
    }
    static func fromAudioLabels(_ labels: [String]) -> [String] {
        // Descriptive source labels can tag audio, but subtitle labels are never audio evidence.
        let audio = labels.map { $0.replacingOccurrences(of: #"(?i)\b(?:subs?|subtitles?|captions?|cc)\b.*$"#, with: "", options: .regularExpression) }
        // Two-letter words such as "it" or "Hi" are too ambiguous in free-form text.
        let words = Set(audio.flatMap { $0.lowercased().components(separatedBy: .letters.inverted) }.filter { !$0.isEmpty })
        return allCases.filter { language in
            language != .all && language.aliases.filter { $0.count > 3 }.contains(where: words.contains)
        }.map(\.rawValue)
    }
    static func tags(_ item: [String: Any], labels: [String] = []) -> [String] {
        let explicit = ["language", "languages", "audioLanguage", "audioLanguages", "audio_languages", "audio_tracks"]
            .flatMap { codes(item[$0]) }
        return Array(Set(explicit + fromAudioLabels(labels))).sorted()
    }
    func matchesAudioTrack(languageTag: String?, name: String) -> Bool {
        guard self != .all else { return false }
        if let taggedLanguage = Self.trackLanguage(for: languageTag) {
            return taggedLanguage == self
        }
        if let namedLanguage = Self.trackLanguage(for: name) {
            return namedLanguage == self
        }
        // VLC also exposes descriptive names such as "Track 2 - [Spanish]".
        // A short code buried in a name can be an unrelated word.
        let words = Set(name.lowercased().components(separatedBy: .letters.inverted))
        let languages = Self.allCases.filter { language in
            language.aliases.contains { $0.count >= 3 && words.contains($0) }
        }
        return languages == [self]
    }

    private static func trackLanguage(for value: String?) -> Self? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return nil }
        let primary = value.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init)
        return allCases.first { language in
            language.aliases.contains(value) ||
                (primary.map { $0.count <= 3 && language.aliases.contains($0) } ?? false)
        }
    }

    func matches(_ stream: Stream, includeUnknown: Bool = false) -> Bool {
        self == .all || stream.audioLanguages.contains(rawValue) || (includeUnknown && stream.audioLanguages.isEmpty)
    }
}
