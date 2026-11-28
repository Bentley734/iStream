import SwiftUI

struct LegacyDetails: View {
    let initial: Media
    let onBack: () -> Void
    let play: (LegacyPlayback) -> Void
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var downloads: DownloadStore
    @AppStorage("iStreamAudioLanguage") private var language = AudioLanguage.all
    @AppStorage("iStreamIncludeUnknownAudio") private var includeUnknown = false
    @AppStorage(PlaybackQuality.autoPlayPreferenceKey) private var autoPlay = false
    @State private var updated: Media?
    @State private var episode: Episode?
    @State private var fetching: Task<Void, Never>?
    @State private var resolving: Task<Void, Never>?
    @State private var busy = true
    @State private var failedDetails = false
    @State private var error: String?
    @State private var report = StreamReport()
    @State private var choosingEpisode = false
    @State private var attempted = Set<String>()

    private var media: Media { updated ?? initial }
    private var streams: [Stream] { PlaybackQuality.ordered(report.streams.filter { language.matches($0, includeUnknown: includeUnknown) }) }

    var body: some View {
        ZStack {
            LegacyBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Button(action: onBack) {
                        LegacyActionLabel(title: "Back", symbol: "chevron.left")
                    }.buttonStyle(PlainButtonStyle()).accessibilityIdentifier("legacy.details.back")
                    cover
                    if !media.summary.isEmpty {
                        Text(media.summary).foregroundColor(LegacyTheme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    if media.type == "series" {
                        Button(action: { choosingEpisode = true }) {
                            LegacyActionLabel(title: episode.map { "S\($0.season) · E\($0.episode)   \($0.title)" } ?? "Choose Episode",
                                              symbol: "list.bullet")
                        }
                        .disabled(media.episodes.isEmpty)
                        .accessibilityIdentifier("legacy.details.episodes")
                    }
                    streamSection
                }
                .padding(22)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
        }
        .foregroundColor(LegacyTheme.ink).accentColor(LegacyTheme.accent)
        .onAppear { if updated == nil { loadDetails() } }
        .onDisappear {
            if !choosingEpisode { fetching?.cancel(); resolving?.cancel() }
        }
        .sheet(isPresented: $choosingEpisode) {
            LegacyEpisodePicker(episodes: media.episodes) { selection in
                episode = selection
                choosingEpisode = false
                loadStreams()
            }
        }
    }

    private var cover: some View {
        ZStack(alignment: .bottomLeading) {
            LegacyArtwork(media: media, backdrop: true)
            LinearGradient(gradient: Gradient(colors: [.clear, LegacyTheme.background.opacity(0.35), LegacyTheme.background]),
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 10) {
                if !media.year.isEmpty { Text(media.year).font(.caption.bold()).foregroundColor(LegacyTheme.accent) }
                Text(media.title).font(.largeTitle.weight(.bold)).lineLimit(3)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("legacy.details.title")
                Button(action: { library.toggleSaved(media) }) {
                    LegacyActionLabel(title: library.isSaved(media) ? "Saved" : "Watchlist",
                                      symbol: library.isSaved(media) ? "bookmark.fill" : "bookmark")
                }.buttonStyle(PlainButtonStyle())
            }
            .padding(18)
        }
        .frame(minHeight: 256)
        .clipShape(RoundedRectangle(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).stroke(LegacyTheme.outline))
    }

    private var streamSection: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Available Streams").font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: { failedDetails ? loadDetails() : loadStreams() }) {
                    LegacyIcon(symbol: "arrow.clockwise")
                }.buttonStyle(PlainButtonStyle()).disabled(busy).accessibilityLabel("Refresh streams")
            }
            Menu {
                ForEach(AudioLanguage.allCases) { option in Button(option.label) { language = option } }
                if language != .all {
                    Button(includeUnknown ? "Hide unknown audio" : "Include unknown audio") { includeUnknown.toggle() }
                }
            } label: { LegacyActionLabel(title: language.label, symbol: "waveform") }
            if busy { ProgressView().frame(maxWidth: .infinity).padding(22) }
            if let error { Text(error).foregroundColor(LegacyTheme.muted) }
            if !busy && streams.isEmpty && error == nil {
                Text(report.streams.isEmpty ? "No in-app streams available for this selection." : "No streams match your audio filter.")
                    .foregroundColor(LegacyTheme.muted)
            }
            ForEach(streams) { stream in
                HStack(spacing: 10) {
                    Button(action: { open([stream]) }) {
                        HStack(spacing: 12) {
                            Image(systemName: "play.circle.fill").font(.title)
                                .foregroundColor(LegacyTheme.accent)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(stream.name).font(.headline)
                                Text(stream.detail).font(.caption).foregroundColor(LegacyTheme.muted)
                                    .lineLimit(2)
                                let audio = stream.audioLanguages.compactMap { AudioLanguage(rawValue: $0)?.label }
                                Text(audio.isEmpty ? "Audio language unknown" : audio.joined(separator: " · "))
                                    .font(.caption).foregroundColor(LegacyTheme.accent)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12)
                        .padding(.leading, 13)
                        .padding(.trailing, stream.downloadableExtension == nil ? 13 : 0)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainButtonStyle())
                    .accessibilityIdentifier("legacy.stream.play")
                    if stream.downloadableExtension != nil {
                        let sourceID = DownloadedVideo.sourceID(media, episode: episode, stream: stream)
                        Button(action: { downloads.start(stream, media: media, episode: episode) }) {
                            LegacyIcon(symbol: downloads.completed.contains { $0.sourceID == sourceID } ? "checkmark" : "arrow.down")
                        }
                        .buttonStyle(PlainButtonStyle())
                        .padding(.trailing, 13)
                        .accessibilityLabel("Download \(stream.name)")
                        .disabled(downloads.active.contains { $0.id == sourceID } || downloads.completed.contains { $0.sourceID == sourceID })
                    }
                }
                .background(LegacyTheme.panel)
                .clipShape(RoundedRectangle(cornerRadius: 13))
            }
            BrowserSources(media: media, episode: episode)
        }
    }

    private func loadDetails() {
        fetching?.cancel()
        busy = true; error = nil; failedDetails = false
        fetching = Task {
            do {
                let result = try await library.source(for: initial).details(initial)
                try Task.checkCancellation()
                updated = result
                let last = library.history.first { $0.media.key == result.key && !$0.completed }?.episode?.id
                episode = result.episodes.first { $0.id == last } ?? result.episodes.first
                loadStreams()
            } catch {
                guard !Task.isCancelled else { return }
                if initial.type == "movie" { updated = initial; loadStreams() }
                else { self.error = error.localizedDescription; busy = false; failedDetails = true }
            }
        }
    }

    private func loadStreams() {
        resolving?.cancel()
        let title = media, chapter = episode
        report = StreamReport(); error = nil
        guard title.type != "series" || chapter != nil else { busy = false; return }
        busy = true
        resolving = Task {
            for await partial in library.reports(title, episode: chapter) {
                guard !Task.isCancelled else { return }
                report.merge(partial)
            }
            guard !Task.isCancelled else { return }
            busy = false
            let key = chapter?.id ?? title.key
            if autoPlay && !streams.isEmpty && attempted.insert(key).inserted { open(streams) }
        }
    }

    private func open(_ candidates: [Stream]) {
        attempted.insert(episode?.id ?? media.key)
        play(LegacyPlayback(media: media, episode: episode, streams: candidates))
    }
}

struct LegacyEpisodePicker: View {
    let episodes: [Episode]
    let select: (Episode) -> Void
    @Environment(\.presentationMode) private var presentation
    @State private var search = ""

    var body: some View {
        ZStack {
            LegacyBackdrop()
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Episodes").font(.largeTitle.weight(.bold))
                    Spacer()
                    Button("Done") { presentation.wrappedValue.dismiss() }
                }
                .padding(.horizontal, 22)
                TextField("Find an episode", text: $search).padding(13).background(LegacyTheme.panel)
                    .cornerRadius(12).padding(.horizontal, 22)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(episodes.filter {
                            search.isEmpty || "\($0.episode) \($0.title)".localizedCaseInsensitiveContains(search)
                        }) { episode in
                            Button { select(episode) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Season \(episode.season) · Episode \(episode.episode)")
                                        .font(.caption).foregroundColor(LegacyTheme.accent)
                                    Text(episode.title).font(.headline)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(13).background(LegacyTheme.panel).cornerRadius(12)
                            }.buttonStyle(PlainButtonStyle())
                        }
                    }.padding(.horizontal, 22)
                }
            }.padding(.top, 25)
        }
        .foregroundColor(LegacyTheme.ink).accentColor(LegacyTheme.accent)
    }
}
