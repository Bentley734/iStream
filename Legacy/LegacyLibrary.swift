import SwiftUI

struct LegacyLibrary: View {
    let open: (Media) -> Void
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var downloads: DownloadStore
    @State private var shelf = Shelf.watchlist
    @State private var playback: LegacyPlayback?
    @State private var removing: DownloadedVideo?

    private enum Shelf: String, CaseIterable, Identifiable {
        case watchlist = "Watchlist", history = "History", downloads = "Downloads"
        var id: Self { self }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Library").font(.largeTitle.weight(.bold)).padding(.horizontal, 22).padding(.top, 12)
            Picker("Library", selection: $shelf) {
                ForEach(Shelf.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(SegmentedPickerStyle()).padding(.horizontal, 22)
            if shelf == .downloads { downloaded }
            else {
                let items = shelf == .watchlist ? library.watchlist : Array(library.history.filter { !$0.completed }.map(\.media)
                    .reduce(into: [Media]()) { result, item in
                        if !result.contains(where: { $0.key == item.key }) { result.append(item) }
                    })
                if items.isEmpty {
                    LegacyEmpty(title: shelf == .watchlist ? "Your watchlist is empty" : "No videos in progress",
                                message: shelf == .watchlist ? "Save a title to find it here." : "Resume movies and episodes you start watching.",
                                symbol: shelf == .watchlist ? "bookmark" : "play.circle")
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(items, id: \.key) { media in
                                Button(action: { open(media) }) { row(media, title: media.title, detail: media.year) }
                                    .buttonStyle(PlainButtonStyle())
                            }
                        }.padding(.horizontal, 22).padding(.bottom, 18)
                    }
                }
            }
        }
        .frame(maxWidth: 720)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .fullScreenCover(item: $playback) { LegacyPlayer(playback: $0).environmentObject(library) }
        .alert(item: $removing) { record in
            Alert(title: Text("Delete download?"), message: Text(record.title),
                  primaryButton: .destructive(Text("Delete")) { downloads.delete(record) }, secondaryButton: .cancel())
        }
    }

    private var downloaded: some View {
        Group {
            if downloads.completed.isEmpty && downloads.active.isEmpty {
                LegacyEmpty(title: "No downloads yet", message: "Download a compatible stream to watch it offline.",
                            symbol: "arrow.down.circle")
                    .accessibilityIdentifier("legacy.downloads.empty")
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(downloads.active) { job in
                            HStack {
                                ProgressView().accessibilityLabel("Downloading")
                                Text(job.title).lineLimit(2)
                                Spacer()
                                Button("Cancel") { downloads.cancel(job.id) }
                            }
                            .padding(12).background(LegacyTheme.panel).cornerRadius(13)
                        }
                        ForEach(downloads.completed) { record in
                            HStack(spacing: 8) {
                                Button(action: { play(record) }) {
                                    row(record.media, title: record.title, detail: record.source)
                                }.buttonStyle(PlainButtonStyle())
                                Button(action: { removing = record }) { LegacyIcon(symbol: "trash") }
                                    .buttonStyle(PlainButtonStyle()).accessibilityLabel("Delete \(record.title)")
                            }
                        }
                    }.padding(.horizontal, 22).padding(.bottom, 18)
                }
            }
        }
    }

    private func play(_ record: DownloadedVideo) {
        guard let url = downloads.file(for: record) else {
            downloads.failure = "This download is missing. Remove it and download it again."
            return
        }
        let file = Stream(id: record.id.uuidString, name: "Downloaded video", detail: record.source, url: url,
                          audioLanguages: record.audioLanguages ?? [])
        playback = LegacyPlayback(media: record.media, episode: record.episode, streams: [file])
    }

    private func row(_ media: Media, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            LegacyArtwork(media: media).frame(width: 46, height: 59).cornerRadius(7)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).lineLimit(2).font(.headline)
                if !detail.isEmpty { Text(detail).font(.caption).foregroundColor(LegacyTheme.muted) }
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundColor(LegacyTheme.muted)
        }.padding(10).background(LegacyTheme.panel).cornerRadius(13)
    }
}

struct LegacySettings: View {
    @Environment(\.presentationMode) private var presentation
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var plex: PlexStore
    @AppStorage("iStreamAudioLanguage") private var language = AudioLanguage.all
    @AppStorage("iStreamIncludeUnknownAudio") private var includeUnknown = false
    @AppStorage(PlaybackQuality.autoPlayPreferenceKey) private var autoPlay = false
    @AppStorage(MovieCategory.visibilityPreferenceKey) private var showCategories = true
    @State private var addonInput = ""
    @State private var addonMessage = ""
    @State private var installing = false

    var body: some View {
        ZStack {
            LegacyBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack {
                        Text("Settings").font(.largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button("Done") { presentation.wrappedValue.dismiss() }
                    }
                    panel("Playback") {
                        Menu {
                            ForEach(AudioLanguage.allCases) { option in Button(option.label) { language = option } }
                        } label: { settingLabel("Audio language", language.label) }
                        Toggle("Include streams with unknown audio", isOn: $includeUnknown).disabled(language == .all)
                        Toggle("Autoplay highest quality", isOn: $autoPlay)
                        Text("Subtitles start off when the audio matches your preferred language.")
                            .font(.footnote).foregroundColor(LegacyTheme.muted)
                    }
                    panel("Browse") { Toggle("Show movie categories", isOn: $showCategories) }
                    panel("Plex") { plexSettings }
                    panel("Streaming Sources") {
                        DisclosureGroup("Movies and TV Shows") {
                            ForEach(library.websites.indices, id: \.self) { index in
                                Toggle(library.websites[index].name, isOn: $library.websites[index].enabled)
                                    .padding(.vertical, 4)
                            }
                        }
                        DisclosureGroup("Anime") {
                            ForEach(library.animeSites) { site in
                                Toggle(site.name, isOn: Binding(get: { !library.disabledAnimeSites.contains(site.id) },
                                    set: { enabled in
                                        if enabled { library.disabledAnimeSites.remove(site.id) }
                                        else { library.disabledAnimeSites.insert(site.id) }
                                    })).padding(.vertical, 4)
                            }
                        }
                    }
                    panel("Add-ons") {
                        TextField("Manifest URL", text: $addonInput)
                            .autocapitalization(.none).disableAutocorrection(true).keyboardType(.URL)
                        Button(installing ? "Adding…" : "Add Source", action: add)
                            .disabled(installing || addonInput.trimmingCharacters(in: .whitespaces).isEmpty)
                        if !addonMessage.isEmpty { Text(addonMessage).font(.caption).foregroundColor(LegacyTheme.muted) }
                        ForEach(library.addons) { addon in
                            HStack {
                                Toggle(addon.name, isOn: Binding(get: {
                                    library.addons.first { $0.id == addon.id }?.enabled ?? false
                                }, set: { enabled in
                                    if let index = library.addons.firstIndex(where: { $0.id == addon.id }) {
                                        library.addons[index].enabled = enabled
                                    }
                                }))
                                Button(action: { library.addons.removeAll { $0.id == addon.id } }) {
                                    Image(systemName: "trash").padding(8)
                                }.accessibilityLabel("Remove \(addon.name)")
                            }
                        }
                    }
                    Link("GitHub Releases", destination: URL(string: PublishedRelease.repository + "/releases")!)
                }.padding(22).frame(maxWidth: 660).frame(maxWidth: .infinity)
            }
        }
        .foregroundColor(LegacyTheme.ink).accentColor(LegacyTheme.accent)
    }

    @ViewBuilder private var plexSettings: some View {
        if plex.linked {
            Toggle("Use Plex as a source", isOn: $plex.selection.enabled)
            Menu {
                ForEach(plex.servers) { server in Button(server.name) { Task { await plex.selectServer(server.id) } } }
            } label: { settingLabel("Server", plex.servers.first { $0.id == plex.selection.serverID }?.name ?? "Choose") }
            plexLibrary("Movies library", choices: plex.movieLibraries, selected: $plex.selection.movieLibraryID)
            plexLibrary("TV library", choices: plex.tvLibraries, selected: $plex.selection.tvLibraryID)
            Button("Refresh servers") { Task { await plex.refresh() } }.disabled(plex.busy)
            Button("Disconnect Plex") { Task { await plex.disconnect() } }.disabled(plex.busy)
        } else if let pin = plex.pin {
            Text(pin.code).font(.system(.largeTitle, design: .monospaced).bold())
            Link("Open plex.tv/link", destination: URL(string: "https://plex.tv/link")!)
            Button("Cancel") { plex.cancelLink() }
        } else {
            Button("Link Plex Account") { plex.beginLink() }.disabled(plex.busy)
        }
        if plex.busy { ProgressView() }
        if let message = plex.message { Text(message).font(.footnote).foregroundColor(LegacyTheme.muted) }
    }

    private func plexLibrary(_ title: String, choices: [PlexLibrary], selected: Binding<String>) -> some View {
        Menu {
            Button("None") { selected.wrappedValue = ""; plex.rememberLibraries() }
            ForEach(choices) { item in
                Button(item.name) { selected.wrappedValue = item.id; plex.rememberLibraries() }
            }
        } label: { settingLabel(title, choices.first { $0.id == selected.wrappedValue }?.name ?? "Choose") }
    }

    private func panel<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(title).font(.headline).foregroundColor(LegacyTheme.accent).accessibilityAddTraits(.isHeader)
            content()
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(16).background(LegacyTheme.panel).cornerRadius(15)
    }

    private func settingLabel(_ title: String, _ selection: String) -> some View {
        HStack {
            Text(title).foregroundColor(LegacyTheme.ink)
            Spacer()
            Text(selection).foregroundColor(LegacyTheme.accent)
            Image(systemName: "chevron.down").font(.caption)
        }
    }

    private func add() {
        installing = true; addonMessage = ""
        Task {
            defer { installing = false }
            do { try await library.add(addonInput); addonInput = "" }
            catch { addonMessage = error.localizedDescription }
        }
    }
}
