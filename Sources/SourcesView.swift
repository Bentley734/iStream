import SwiftUI

struct GlassPanel<Content: View>: View {
    @MusicAppearance private var appearance
    let title: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            content()
        }.frame(maxWidth: .infinity, alignment: .leading).padding(24).musicGlass(appearance, radius: 20)
    }
}

struct SourcesView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var plex: PlexStore
    @MusicAppearance private var appearance
    @AppStorage("iStreamAudioLanguage") private var language = AudioLanguage.all
    @AppStorage("iStreamIncludeUnknownAudio") private var includeUnknown = false
    @State private var input = ""
    @State private var showAnimeSources = false
    @State private var installing = false
    @State private var message: String?
    private func animeSourceControls(_ sites: [AnimeSite]) -> some View {
        ForEach(sites) { site in
            Toggle(site.name + (site.adapter == nil ? " · Browser" : ""), isOn: Binding(
                get: { !library.disabledAnimeSites.contains(site.id) },
                set: { enabled in
                    if enabled { library.disabledAnimeSites.remove(site.id) }
                    else { library.disabledAnimeSites.insert(site.id) }
                }))
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Sources").font(.largeTitle.bold())
                Text("Choose where iStream finds your movies, TV shows, and anime.").foregroundStyle(.secondary)
                GlassPanel(title: "Plex") {
                    if plex.linked {
                        Toggle("Use Plex as a streaming source", isOn: $plex.selection.enabled)
                        Picker("Server", selection: Binding(get: { plex.selection.serverID }, set: { id in Task { await plex.selectServer(id) } })) {
                            Text("Choose a server").tag("")
                            ForEach(plex.servers) { Text($0.name).tag($0.id) }
                        }
                        Picker("Movies library", selection: Binding(get: { plex.selection.movieLibraryID }, set: { plex.selection.movieLibraryID = $0; plex.rememberLibraries() })) {
                            Text("Choose a movie library").tag("")
                            ForEach(plex.movieLibraries) { Text($0.name).tag($0.id) }
                        }
                        Picker("TV Shows library", selection: Binding(get: { plex.selection.tvLibraryID }, set: { plex.selection.tvLibraryID = $0; plex.rememberLibraries() })) {
                            Text("Choose a TV library").tag("")
                            ForEach(plex.tvLibraries) { Text($0.name).tag($0.id) }
                        }
                        Text("Use the Plex Library catalog in Movies or TV Shows to browse the assigned library. Matching Plex titles also appear in Discover’s stream choices.").font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Button("Refresh servers") { Task { await plex.refresh() } }.disabled(plex.busy)
                            Button("Disconnect Plex", role: .destructive) { Task { await plex.disconnect() } }
                        }
                    } else if let pin = plex.pin {
                        Text(pin.code).font(.system(size: 42, weight: .bold, design: .monospaced)).textCase(.uppercase)
                        Text("Visit plex.tv/link on your phone or computer and enter this code.")
                        #if !os(tvOS)
                        Link("Open Plex Link", destination: URL(string: "https://plex.tv/link")!)
                        #endif
                        Button("Cancel linking") { plex.cancelLink() }
                    } else {
                        Text("Link your Plex account, choose a server, and assign separate movie and TV libraries.")
                        Button("Link Plex Account", systemImage: "link") { plex.beginLink() }.disabled(plex.busy)
                    }
                    if plex.busy { ProgressView("Connecting to Plex…") }
                    if let message = plex.message { Text(message).font(.callout).foregroundStyle(.secondary) }
                }
                GlassPanel(title: "Website sources") {
                    ForEach($library.websites) { $website in
                        Toggle(website.name, isOn: $website.enabled)
                    }
                    Text("Sources from FMHY’s video list. Available streams appear as each source responds.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                GlassPanel(title: "Anime sources") {
                    #if os(tvOS)
                    animeSourceControls(library.animeSites.filter { $0.adapter != nil })
                    #else
                    DisclosureGroup("Manage Anime Sources", isExpanded: $showAnimeSources) {
                        animeSourceControls(library.animeSites)
                    }
                    #endif
                }
                GlassPanel(title: "Stream language") {
                    Picker("Audio language", selection: $language) {
                        ForEach(AudioLanguage.allCases) { Text($0.label).tag($0) }
                    }
                    Toggle("Include unknown audio language", isOn: $includeUnknown)
                    Text("Filters use audio-language tags supplied by the source. Subtitle languages do not count as audio matches.").font(.caption).foregroundStyle(.secondary)
                }
                GlassPanel(title: "Streaming add-ons") {
                    TextField("HTTPS or stremio:// manifest URL", text: $input)
                        #if os(iOS)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        #endif
                    Button(installing ? "Installing…" : "Install Add-on") {
                        installing = true; message = nil
                        Task {
                            do { try await library.add(input); input = ""; message = "Add-on installed." }
                            catch { message = error.localizedDescription }
                            installing = false
                        }
                    }.disabled(installing || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
                    ForEach($library.addons) { $addon in
                        HStack {
                            Toggle(addon.name, isOn: $addon.enabled)
                            Button("Remove", role: .destructive) { library.addons.removeAll { $0.id == addon.id } }
                        }
                    }
                    Text("Direct HTTP and HTTPS streams are supported. Torrent-only streams, external webpages, and add-ons requiring custom request headers are unavailable.").font(.caption).foregroundStyle(.secondary)
                }
                GlassPanel(title: "About iStream") {
                    Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown") · Development preview")
                    Text("Movie and TV discovery uses Cinemeta. Watchlist, appearance, language, and library choices are saved on this device.")
                    #if !os(tvOS)
                    Link("FMHY · Video sources", destination: URL(string: "https://fmhy.net/video")!)
                    Link("Stremio add-on directory", destination: URL(string: "https://stremio-addons.net")!)
                    #endif
                    Text("VLC playback uses VideoLAN’s VLCKit. License and source information are included with the app.").font(.caption).foregroundStyle(.secondary)
                }
            }.frame(maxWidth: 900).padding(28).frame(maxWidth: .infinity)
        }.streamPageBackground().navigationTitle("Sources")
    }
}
