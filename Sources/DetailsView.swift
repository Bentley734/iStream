import SwiftUI

struct Playback: Identifiable {
    let id = UUID()
    let media: Media
    let episode: Episode?
    let stream: Stream
}

struct DetailsView: View {
    @MusicAppearance private var appearance
    @AppStorage("iStreamAudioLanguage") private var audioLanguage = AudioLanguage.all
    @AppStorage("iStreamIncludeUnknownAudio") private var includeUnknown = false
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
    @State private var revision = 0
    @State private var showSourceStatus = false
    var media: Media { detail ?? initial }
    var episode: Episode? { media.episodes.first { $0.id == selectedEpisode } }
    var requestKey: String { "\(plex.stateKey)|\(detailLoaded)|\(media.tmdbID ?? 0)|\(library.websites.filter(\.enabled).map(\.id).joined())|\(selectedEpisode ?? "movie")|\(revision)|\(library.addons.filter(\.enabled).map(\.id).joined())" }
    var visibleStreams: [Stream] { report.streams.filter { audioLanguage.matches($0, includeUnknown: includeUnknown) } }
    var body: some View {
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
                #if !os(tvOS)
                BrowserSources(media: media, episode: episode)
                #endif
                if loading { ProgressView("Checking sources…") }
                if !loading && visibleStreams.isEmpty && !report.streams.isEmpty {
                    Text("No streams are tagged with the chosen audio language. Select All languages to see every result.").foregroundStyle(.secondary)
                }
                if let error { Text(error).foregroundStyle(.orange) }
                ForEach(visibleStreams) { stream in
                    HStack(spacing: 12) {
                    Button {
                        playback = Playback(media: media, episode: episode, stream: stream)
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
                    }.buttonStyle(.plain)
                        downloadControl(for: stream).padding(.trailing, 16)
                    }.musicGlass(appearance, radius: 18, interactive: true)
                }
                if !report.messages.isEmpty {
                    Button { showSourceStatus.toggle() } label: {
                        Label("Source status (\(report.messages.count))", systemImage: showSourceStatus ? "chevron.down" : "chevron.right")
                    }.buttonStyle(.plain)
                    if showSourceStatus {
                        ForEach(Array(report.messages.enumerated()), id: \.offset) { _, message in
                            Text(message).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
            }.padding(28)
        }
        .streamPageBackground().navigationTitle(media.title)
        .task {
            do {
                detail = try await library.source(for: initial).details(initial)
                detailLoaded = true
                if media.type == "series" && media.episodes.isEmpty { loading = false }
                selectedEpisode = library.history.first { $0.media.key == initial.key && !$0.completed }?.episode?.id ?? media.episodes.first?.id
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
    @State private var retry = UUID()
    #if os(macOS)
    @State private var presentation = MacVideoPresentation()
    #endif
    var body: some View {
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
                VStack(spacing: 18) {
                    Text("This stream could not be played.").font(.title2)
                    Text("Try another source or retry this stream.").foregroundStyle(.secondary)
                    Button("Retry") { retry = UUID(); failed = false }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                player.id(retry)
            }
        }
        .background(.black)
        #if os(macOS)
        .frame(minWidth: 820, minHeight: 540)
        .onDisappear { presentation.end() }
        #endif
    }
    private var player: some View {
        NativeVideoPlayer(url: playback.stream.url,
                          startAt: library.record(playback.media, episode: playback.episode).flatMap { $0.completed ? nil : $0.seconds } ?? 0,
                          subtitleMode: .automatic,
                          progress: { seconds, completed in
                              library.update(playback.media, episode: playback.episode, seconds: seconds, completed: completed)
                          }, fallback: nil, onFailure: { failed = true },
                          preferredAudioLanguage: audioLanguage == .all ? nil : audioLanguage.rawValue, httpReferer: playback.stream.referer)
        #if os(macOS)
        .environment(\.macVideoPresentation, presentation)
        #endif
    }
}
