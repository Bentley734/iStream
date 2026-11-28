import SwiftUI

struct Playback: Identifiable {
    let id = UUID()
    let media: Media
    let episode: Episode?
    let stream: Stream
    // A nil list denotes a manually chosen source, including local downloads.
    var nextRankedStreams: [Stream]? = nil
}

struct DetailsView: View {
    @MusicAppearance private var appearance
    @AppStorage("iStreamAudioLanguage") private var audioLanguage = AudioLanguage.all
    @AppStorage("iStreamIncludeUnknownAudio") private var includeUnknown = false
    @AppStorage(PlaybackQuality.autoPlayPreferenceKey) private var autoPlayHighestQuality = false
    let initial: Media
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var downloads: DownloadStore
    @EnvironmentObject private var plex: PlexStore
    @State private var detail: Media?
    @State private var detailLoaded = false
    @State private var selectedEpisode: String?
    @State private var report = StreamReport()
    @State private var error: String?
    @State private var loading = true
    @State private var playback: Playback?
    @State private var startedPlayback = Set<String>()
    @State private var revision = 0
    @State private var showSourceStatus = false
    #if os(tvOS)
    @Environment(\.dismiss) private var dismiss
    @State private var choosingEpisode = false
    @State private var choosingAudio = false
    @State private var selectedSeason: Int?

    private var orderedEpisodes: [Episode] {
        media.episodes.sorted {
            ($0.season == 0 ? Int.max : $0.season, $0.episode, $0.id)
                < ($1.season == 0 ? Int.max : $1.season, $1.episode, $1.id)
        }
    }
    #endif
    var media: Media { detail ?? initial }
    var episode: Episode? { media.episodes.first { $0.id == selectedEpisode } }
    var requestKey: String { "\(library.disabledAnimeSites.sorted().joined(separator: ","))|\(plex.stateKey)|\(detailLoaded)|\(media.tmdbID ?? 0)|\(library.websites.filter(\.enabled).map(\.id).joined())|\(selectedEpisode ?? "movie")|\(revision)|\(library.addons.filter(\.enabled).map(\.id).joined())" }
    var visibleStreams: [Stream] {
        PlaybackQuality.ordered(report.streams.filter { audioLanguage.matches($0, includeUnknown: includeUnknown) })
    }
    var body: some View {
        detailLayout
        .task {
            do {
                detail = try await library.source(for: initial).details(initial)
                detailLoaded = true
                if media.type == "series" && media.episodes.isEmpty { loading = false }
                let previousEpisode = library.history.first { $0.media.key == initial.key && !$0.completed }?.episode?.id
                #if os(tvOS)
                selectedEpisode = media.episodes.first { $0.id == previousEpisode }?.id ?? orderedEpisodes.first?.id
                #else
                selectedEpisode = media.episodes.first { $0.id == previousEpisode }?.id ?? media.episodes.first?.id
                #endif
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription; loading = false }
            }
        }
        .task(id: requestKey) { await loadStreams() }
        #if os(macOS)
        .sheet(item: $playback) { PlaybackView(playback: $0).environmentObject(library) }
        #else
        .fullScreenCover(item: $playback) { PlaybackView(playback: $0).environmentObject(library) }
        #endif
    }
    @ViewBuilder private var detailLayout: some View {
        #if os(tvOS)
        tvDetail
            .toolbar(.hidden, for: .navigationBar)
            .onExitCommand { dismiss() }
            .fullScreenCover(isPresented: $choosingEpisode) { episodeBrowser }
            .sheet(isPresented: $choosingAudio) { audioSettings }
        #else
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                hero
                if !media.summary.isEmpty { Text(media.summary).foregroundStyle(.secondary) }
                if media.type == "series" {
                    if media.episodes.isEmpty && !loading { Text("No episodes are available for this series.").foregroundStyle(.secondary) }
                    else if !media.episodes.isEmpty {
                        Picker("Episode", selection: $selectedEpisode) {
                            ForEach(media.episodes) { e in
                                Text("S\(e.season) · E\(e.episode) — \(e.title)").tag(Optional(e.id))
                            }
                        }
                    }
                }
                HStack {
                    Text("Available streams").font(.title2.bold())
                    Spacer()
                    Button("Refresh", systemImage: "arrow.clockwise") { revision += 1 }.disabled(loading)
                }
                Picker("Audio language", selection: $audioLanguage) {
                    ForEach(AudioLanguage.allCases) { Text($0.label).tag($0) }
                }
                if audioLanguage != .all {
                    Toggle("Include unknown audio language", isOn: $includeUnknown)
                    Text(includeUnknown ? "Showing \(audioLanguage.label) audio and streams without an audio-language tag." : "Only streams tagged with \(audioLanguage.label) audio are shown.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                streamResults
                BrowserSources(media: media, episode: episode)
            }.padding(28)
        }
        .streamPageBackground().navigationTitle(media.title)
        #endif
    }

    @ViewBuilder private var streamResults: some View {
        if loading { ProgressView("Checking sources…") }
        if !loading && visibleStreams.isEmpty && !report.streams.isEmpty {
            Text("No streams are tagged with the chosen audio language. Select All languages to see every result.").foregroundStyle(.secondary)
        }
        if let error { Text(error).foregroundStyle(.orange) }
        ForEach(visibleStreams) { stream in
            HStack(spacing: 12) {
            Button {
                startPlayback(with: stream)
            } label: {
                HStack(spacing: 16) {
                    Image(systemName: "play.circle.fill").font(.title)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(stream.name).font(.headline)
                        Text(stream.detail).font(.caption).lineLimit(3).foregroundStyle(.secondary)
                        Text(stream.audioLanguages.isEmpty ? "Audio language unknown" : stream.audioLanguages.compactMap(AudioLanguage.init(rawValue:)).map(\.label).joined(separator: " · "))
                            .font(.caption2).foregroundStyle(appearance.accent)
                        if let record = library.record(media, episode: episode), !record.completed {
                            Text("Resume at \(Int(record.seconds) / 60):\(String(format: "%02d", Int(record.seconds) % 60))").font(.caption).foregroundStyle(.mint)
                        }
                    }
                    Spacer()
                }.padding(20).contentShape(Rectangle())
            }
            #if os(tvOS)
            .buttonStyle(TVFocusStyle())
            #else
            .buttonStyle(.plain)
            #endif
                downloadControl(for: stream).padding(.trailing, 16)
            }.musicGlass(appearance, radius: 18, interactive: true)
        }
        #if os(tvOS)
        if !loading && visibleStreams.isEmpty && report.streams.isEmpty && error == nil {
            ContentUnavailableView("No streams available", systemImage: "play.slash",
                                   description: Text(media.provider == "anime"
                                    ? "No Anime source returned a stream Apple TV can play."
                                    : "Try refreshing or select another episode."))
        }
        #endif
        if !report.messages.isEmpty {
            Button { showSourceStatus.toggle() } label: {
                Label("Source status (\(report.messages.count))", systemImage: showSourceStatus ? "chevron.down" : "chevron.right")
            }
            #if os(tvOS)
            .buttonStyle(.bordered)
            #else
            .buttonStyle(.plain)
            #endif
            if showSourceStatus {
                ForEach(Array(report.messages.enumerated()), id: \.offset) { _, message in
                    Text(message).font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    #if os(tvOS)
    private var tvDetail: some View {
        VStack(alignment: .leading, spacing: 20) {
            TVActionButton(title: "Back to Browse", icon: "chevron.backward") { dismiss() }
            HStack(alignment: .top, spacing: 36) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        artwork.frame(width: 136, height: 204).clipShape(.rect(cornerRadius: 12))
                        information
                        if media.type == "series" {
                            if let episode {
                                Text("S\(episode.season) · E\(episode.episode) — \(episode.title)")
                                    .font(.callout).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            TVActionButton(title: "Choose Episode", icon: "list.bullet") {
                                selectedSeason = episode?.season
                                choosingEpisode = true
                            }
                            .disabled(media.episodes.isEmpty)
                            if detailLoaded && media.episodes.isEmpty {
                                Text("No episodes are available.").font(.callout).foregroundStyle(.secondary)
                            }
                        }
                        if !media.summary.isEmpty {
                            Text(media.summary).font(.callout).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                }
                .frame(width: 480)
                .focusSection()
                VStack(alignment: .leading, spacing: 16) {
                    Text("Available Streams").font(.system(size: 46, weight: .bold))
                        .accessibilityAddTraits(.isHeader)
                    HStack(spacing: 18) {
                        TVActionButton(title: "Audio: " + audioLanguage.label, icon: "waveform") { choosingAudio = true }
                        TVActionButton(title: "Refresh", icon: "arrow.clockwise") { revision += 1 }
                            .disabled(loading)
                    }
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) { streamResults }
                            .padding(14)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .focusSection()
            }
        }
        .padding(24)
        .background { StreamBackground() }
    }

    private var episodeBrowser: some View {
        let seasons = Set(media.episodes.map(\.season)).sorted {
            ($0 == 0 ? Int.max : $0) < ($1 == 0 ? Int.max : $1)
        }
        return VStack(alignment: .leading, spacing: 20) {
            TVActionButton(title: "Done", icon: "chevron.backward") { choosingEpisode = false }
            Text("Choose Episode").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: 36) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(seasons, id: \.self) { season in
                            TVRailButton(title: season == 0 ? "Specials" : "Season \(season)", icon: "tv",
                                         selected: (selectedSeason ?? seasons.first) == season) {
                                selectedSeason = season
                            }
                        }
                    }.padding(12)
                }.frame(width: 300).focusSection()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(orderedEpisodes.filter { $0.season == (selectedSeason ?? seasons.first) }) { item in
                            TVRailButton(title: "\(item.episode). \(item.title)", icon: "play",
                                         selected: selectedEpisode == item.id) {
                                selectedEpisode = item.id
                                choosingEpisode = false
                            }
                        }
                    }.padding(12)
                }.focusSection()
            }
        }
        .padding(28)
        .background { StreamBackground() }
        .onExitCommand { choosingEpisode = false }
    }

    private var audioSettings: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("Stream Audio").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            Picker("Audio language", selection: $audioLanguage) {
                ForEach(AudioLanguage.allCases) { Text($0.label).tag($0) }
            }.pickerStyle(.menu)
            Toggle("Include streams with unknown audio", isOn: $includeUnknown)
                .disabled(audioLanguage == .all)
            Button("Done") { choosingAudio = false }.buttonStyle(.bordered)
        }
        .padding(36)
        .onExitCommand { choosingAudio = false }
    }
    #endif
    @ViewBuilder private func downloadControl(for stream: Stream) -> some View {
        if stream.downloadableExtension != nil {
            let id = DownloadedVideo.sourceID(media, episode: episode, stream: stream)
            if downloads.active.contains(where: { $0.id == id }) {
                Button("Cancel download", systemImage: "xmark.circle") { downloads.cancel(id) }
                    .labelStyle(.iconOnly)
            } else if downloads.completed.contains(where: { $0.sourceID == id }) {
                Image(systemName: "checkmark.circle").accessibilityLabel("Downloaded")
            } else {
                Button("Download \(stream.name)", systemImage: "arrow.down.circle") {
                    downloads.start(stream, media: media, episode: episode)
                }.labelStyle(.iconOnly)
            }
        }
    }
    private var hero: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 24) {
                artwork.frame(width: 132, height: 198).clipShape(RoundedRectangle(cornerRadius: 12))
                information.frame(minWidth: 290)
            }.padding(24)
            VStack(alignment: .leading, spacing: 16) {
                artwork.frame(width: 132, height: 198).clipShape(RoundedRectangle(cornerRadius: 12))
                information
            }.padding(18)
        }
        .frame(maxWidth: 750, alignment: .leading).musicGlass(appearance, radius: 20).padding(20)
        .frame(maxWidth: .infinity, minHeight: 350, alignment: .bottomLeading)
        .background {
            GeometryReader { geometry in
                Group {
                    if media.plex != nil { PlexArtwork(media: media, backdrop: true).scaledToFill() }
                    else { AsyncImage(url: media.backdrop ?? media.poster) { $0.resizable().scaledToFill() } placeholder: { Color.clear } }
                }.frame(width: geometry.size.width, height: geometry.size.height).clipped()
                    .overlay(LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.7)], startPoint: .top, endPoint: .bottom))
            }
        }.clipShape(RoundedRectangle(cornerRadius: 24))
    }
    private var information: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(media.title).font(.largeTitle.bold())
            Text(media.year).foregroundStyle(.secondary)
            Button { library.toggleSaved(media) } label: {
                Label(library.isSaved(media) ? "Saved to Watchlist" : "Add to Watchlist", systemImage: library.isSaved(media) ? "bookmark.fill" : "bookmark")
            }.buttonStyle(.bordered)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private var artwork: some View {
        if media.plex != nil { PlexArtwork(media: media).scaledToFit() }
        else {
            AsyncImage(url: media.poster) { $0.resizable().scaledToFit() } placeholder: {
                RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.08))
            }
        }
    }
    private func startPlayback(with stream: Stream, nextRankedStreams: [Stream]? = nil) {
        startedPlayback.insert(episode?.id ?? media.key)
        playback = Playback(media: media, episode: episode, stream: stream, nextRankedStreams: nextRankedStreams)
    }

    private func loadStreams() async {
        guard detailLoaded, media.type != "series" || episode != nil else { return }
        loading = true; error = nil; report = StreamReport()
        do {
            for await partial in library.reports(media, episode: episode) {
                try Task.checkCancellation()
                report.merge(partial)
            }
            try Task.checkCancellation()
            loading = false
            if autoPlayHighestQuality, playback == nil, !startedPlayback.contains(episode?.id ?? media.key) {
                let ranked = visibleStreams
                if let first = ranked.first {
                    startPlayback(with: first, nextRankedStreams: Array(ranked.dropFirst()))
                }
            }
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription; loading = false
        }
    }
}

struct PlaybackView: View {
    @AppStorage("iStreamAudioLanguage") private var audioLanguage = AudioLanguage.all
    let playback: Playback
    @EnvironmentObject private var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var failed = false
    @State private var attempt = UUID()
    @State private var rankedIndex = 0
    @State private var resumeOverride: Double?
    #if os(tvOS)
    @State private var vlcAttempt: UUID?
    #endif
    #if os(macOS)
    @State private var presentation = MacVideoPresentation()
    #endif
    var body: some View {
        #if os(tvOS)
        Group {
            if failed {
                failureMessage
                    .onExitCommand { dismiss() }
            } else {
                player.id(attempt)
            }
        }
        .background { Color.black.ignoresSafeArea() }
        #elseif os(iOS)
        Group {
            if failed {
                VStack(spacing: 0) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                    failureMessage
                }
            } else {
                player.id(attempt)
            }
        }
        .background { Color.black.ignoresSafeArea() }
        #else
        VStack(spacing: 0) {
            HStack {
                Button("Close", systemImage: "xmark") { dismiss() }
                Text(playback.media.title).font(.headline).lineLimit(1)
                Spacer()
                #if os(macOS)
                Button("Fullscreen", systemImage: "arrow.up.left.and.arrow.down.right") {
                    presentation.show(.fullscreen, title: playback.media.title)
                }
                Button("Float", systemImage: "pip") { presentation.show(.floating, title: playback.media.title) }
                #endif
            }.padding()
            if failed {
                failureMessage
            } else {
                player.id(attempt)
            }
        }
        .background { Color.black.ignoresSafeArea() }
        #if os(macOS)
        .frame(minWidth: 820, minHeight: 540)
        .onDisappear { presentation.end() }
        #endif
        #endif
    }
    private var currentStream: Stream {
        guard rankedIndex > 0, let ranked = playback.nextRankedStreams else { return playback.stream }
        return ranked[rankedIndex - 1]
    }

    private func handleFailure(position: Double?, for failedAttempt: UUID) {
        guard attempt == failedAttempt, !failed else { return }
        if let position, position.isFinite, position >= 5 {
            resumeOverride = position
            library.update(playback.media, episode: playback.episode, seconds: position, completed: false)
        }
        if let ranked = playback.nextRankedStreams, rankedIndex < ranked.count {
            rankedIndex += 1
            attempt = UUID()
        } else {
            failed = true
        }
    }

    private var failureMessage: some View {
        let automatic = playback.nextRankedStreams != nil
        return VStack(spacing: 18) {
            Text(automatic ? "No eligible streams could be played." : "This stream could not be played.").font(.title2)
            Text(automatic ? "Retry the ranked sources or return to the stream list." : "Try another source or retry this stream.")
                .foregroundStyle(.secondary)
            Button(automatic ? "Retry Ranked Sources" : "Retry") {
                rankedIndex = 0
                attempt = UUID()
                failed = false
            }
            #if os(tvOS)
            Button("Close") { dismiss() }
            #endif
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var player: some View {
        let source = currentStream
        let activeAttempt = attempt
        let start = resumeOverride ?? library.record(playback.media, episode: playback.episode)
            .flatMap { $0.completed ? nil : $0.seconds } ?? 0
        let progress: (Double, Bool) -> Void = { seconds, completed in
            guard attempt == activeAttempt, !failed else { return }
            library.update(playback.media, episode: playback.episode, seconds: seconds, completed: completed)
        }
        #if os(tvOS)
        if vlcAttempt != activeAttempt, AppleTVPlayer.supports(source) {
            AppleTVPlayer(source: source, title: playback.media.title, startAt: start, audioLanguage: audioLanguage,
                          progress: progress, fallback: { position in
                              guard activeAttempt == attempt, !failed else { return }
                              if let position, position >= 5 { resumeOverride = position }
                              vlcAttempt = activeAttempt
                          })
        } else {
            vlcPlayer(source, startAt: start, progress: progress, attempt: activeAttempt)
        }
        #else
        vlcPlayer(source, startAt: start, progress: progress, attempt: activeAttempt)
        #endif
    }

    private func vlcPlayer(_ source: Stream, startAt: Double, progress: @escaping (Double, Bool) -> Void,
                           attempt: UUID) -> some View {
        NativeVideoPlayer(url: source.url, startAt: startAt, subtitleMode: .automatic, progress: progress, fallback: nil,
                          onFailure: { position in handleFailure(position: position, for: attempt) },
                          preferredAudioLanguage: audioLanguage, httpReferer: source.referer,
                          playbackTitle: playback.media.title, sourceAudioLanguages: source.audioLanguages)
        #if os(macOS)
        .environment(\.macVideoPresentation, presentation)
        #endif
    }
}
