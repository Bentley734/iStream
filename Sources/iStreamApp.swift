import SwiftUI
#if !os(macOS)
import AVFAudio
#endif

@main
struct iStreamApp: App {
    @StateObject private var library = LibraryStore()
    @StateObject private var downloads = DownloadStore()
    #if os(macOS)
    @StateObject private var updates = MacAppUpdates()
    #endif
    init() {
        #if os(macOS)
        MacAppUpdates.recordLaunchingProcess()
        #else
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
    }
    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(library).environmentObject(library.plex)
                .environmentObject(downloads).preferredColorScheme(.dark)
                .alert("Downloads", isPresented: Binding(get: { downloads.failure != nil },
                       set: { if !$0 { downloads.failure = nil } })) {
                    Button("OK") { downloads.failure = nil }
                } message: {
                    Text(downloads.failure ?? "")
                }

                #if os(macOS)
                .environmentObject(updates)
                .task { updates.acknowledgeLaunch() }
                .frame(minWidth: 900, minHeight: 620)
                #endif
        }
    }
}

enum Section: String, CaseIterable, Identifiable {
    case movies = "Movies", series = "TV Shows", anime = "Anime", saved = "Watchlist", history = "Continue Watching", downloads = "Downloads", sources = "Sources", appearance = "Settings"
    var id: Self { self }
    var icon: String {
        switch self {
        case .movies: "film"
        case .series: "tv"
        case .anime: "sparkles.tv"
        case .saved: "bookmark"
        case .history: "play.circle"
        case .downloads: "arrow.down.circle"
        case .sources: "antenna.radiowaves.left.and.right"
        case .appearance: "gearshape"
        }
    }
}

struct StreamBackground: View {
    @AppStorage("iStreamAnimatedBackground") private var animated = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var body: some View {
        ZStack {
            Color(red: 0.025, green: 0.04, blue: 0.09)
            if !reduceTransparency {
                if animated { AnimatedGradientBackdrop() }
                else {
                    LinearGradient(colors: [.indigo.opacity(0.5), .black, .teal.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }
        }.ignoresSafeArea().allowsHitTesting(false)
    }
}

struct RootView: View {
    @MusicAppearance private var appearance
    @State private var selection: Section = .movies
    @State private var detailPath: [Media] = []
    #if os(tvOS)
    @FocusState private var focusedSection: Section?
    #endif
    #if os(iOS)
    @State private var compactColumn: NavigationSplitViewColumn = .sidebar
    #endif
    var body: some View {
        root.tint(appearance.accent).foregroundStyle(appearance.text)
    }
    private var root: some View {
        #if os(tvOS)
        NavigationStack(path: $detailPath) {
            HStack(alignment: .top, spacing: 32) {
                TVNavigationRail(title: "iStream") {
                    ForEach(Section.allCases) { section in
                        TVRailButton(title: section.rawValue, icon: section.icon, selected: selection == section) {
                            selection = section
                        }
                        .focused($focusedSection, equals: section)
                        .accessibilityIdentifier("tv.section." + section.rawValue)
                    }
                }
                content(selection)
                    .id(selection)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .focusSection()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .defaultFocus($focusedSection, selection)
            .onExitCommand(perform: focusedSection == nil ? { focusedSection = selection } : nil)
            .navigationDestination(for: Media.self) { DetailsView(initial: $0) }
            .toolbar(.hidden, for: .navigationBar)
        }
        .background { StreamBackground() }
        #elseif os(macOS)
        HStack(spacing: 0) {
            desktopSidebar.frame(width: 216)
            NavigationStack(path: $detailPath) { navigationContent(selection) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped().musicGlass(appearance, radius: 22).clipShape(RoundedRectangle(cornerRadius: 22)).padding(7)
        }.background { StreamBackground() }
        #else
        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            List(Section.allCases) { section in
                sidebarButton(section)
                    .listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            .scrollContentBackground(.hidden)
            .background { StreamBackground() }
            .navigationTitle("iStream")
            .navigationSplitViewColumnWidth(min: 180, ideal: 220)
            .simultaneousGesture(TapGesture().onEnded { closeDetails() })
        } detail: {
            NavigationStack(path: $detailPath) { navigationContent(selection) }
        }
        #endif
    }
    private var desktopSidebar: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 7) {
                        Image(systemName: "play.rectangle.fill").font(.system(size: 25))
                        Text("iStream").font(.system(size: 29, weight: .semibold, design: .rounded))
                    }.foregroundStyle(appearance.text).padding(.bottom, 10)
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach([Section.movies, .series, .anime, .saved, .history, .downloads]) { sidebarButton($0) }
                    }
                }.padding(24)
            }.frame(maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 10) {
                sidebarButton(.sources)
                sidebarButton(.appearance)
            }.padding(.horizontal, 24).padding(.bottom, 24).padding(.top, 10)
        }.musicGlass(appearance, radius: 20).padding(7)
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { closeDetails() })
    }
    private func sidebarButton(_ section: Section) -> some View {
        Button {
            closeDetails()
            selection = section
            #if os(iOS)
            compactColumn = .detail
            #endif
        } label: {
            Label { Text(section.rawValue).lineLimit(2) } icon: { Image(systemName: section.icon).frame(width: 20) }
                .font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 11).padding(.vertical, 10)
                .foregroundStyle(selection == section ? appearance.accent : appearance.text)
                .background(selection == section ? appearance.accent.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(.interaction, RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain).glassHover()
            .accessibilityAddTraits(selection == section ? [.isSelected] : [])
    }

    private func closeDetails() {
        if !detailPath.isEmpty { detailPath.removeAll() }
    }

    private func navigationContent(_ section: Section) -> some View {
        content(section)
            .id(section)
            .pageTransition(on: section)
            .navigationDestination(for: Media.self) { DetailsView(initial: $0) }
    }

    @ViewBuilder private func content(_ section: Section) -> some View {
        if section == .sources { SourcesView() }
        else if section == .appearance { AppearanceView() }
        else if section == .downloads { DownloadsView() }
        else { CatalogView(section: section) }
    }
}

struct PosterView: View {
    @MusicAppearance private var appearance
    let media: Media
    var posterWidth: CGFloat = 150
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            poster
                .frame(width: posterWidth, height: posterWidth * 1.5).clipped().clipShape(RoundedRectangle(cornerRadius: 14))
            #if os(tvOS)
            Text(media.title).font(.system(size: 25, weight: .semibold)).lineLimit(2)
                .frame(width: posterWidth, height: 62, alignment: .topLeading)
            #else
            Text(media.title).font(.headline).lineLimit(2).frame(width: posterWidth, height: 44, alignment: .topLeading)
            #endif
            Text(media.year).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }.frame(width: posterWidth, alignment: .leading).padding(8).musicGlass(appearance, radius: 14, interactive: true).contentShape(Rectangle())
    }
    @ViewBuilder private var poster: some View {
        if media.plex != nil { PlexArtwork(media: media).scaledToFill() }
        else {
            AsyncImage(url: media.poster) { image in image.resizable().scaledToFill() }
                placeholder: {
                    Rectangle().fill(.white.opacity(0.06)).overlay {
                        Image(systemName: "film").font(.largeTitle).foregroundStyle(.secondary)
                    }
                }
        }
    }
}

struct CatalogView: View {
    @EnvironmentObject private var plex: PlexStore
    @AppStorage private var catalogOrigin: String
    @AppStorage("iStreamMovieCategory") private var movieCategory = MovieCategory.all
    @AppStorage(MovieCategory.visibilityPreferenceKey) private var showMovieCategories = true
    @MusicAppearance private var appearance
    let section: Section
    @EnvironmentObject private var library: LibraryStore
    @State private var query = ""
    @State private var items: [Media] = []
    @State private var loading = false
    @State private var error: String?
    @State private var revision = 0
    @State private var hasMore = false
    @State private var loadingMore = false
    @State private var animePage = 1
    @State private var catalogGeneration = UUID()
    init(section: Section) {
        self.section = section
        _catalogOrigin = AppStorage(wrappedValue: "discover", "iStreamCatalogOrigin.\(section.rawValue)")
    }
    var local: Bool { section == .saved || section == .history }
    var shown: [Media] {
        let list: [Media]
        if section == .saved { list = library.watchlist }
        else if section == .history {
            var seen = Set<String>()
            list = library.history.filter { !$0.completed && seen.insert($0.media.key).inserted }.map(\.media)
        } else { return items }
        return query.isEmpty ? list : list.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }
    private var hasMovieCategories: Bool { showMovieCategories && section == .movies && catalogOrigin == "discover" }
    private var activeCategory: MovieCategory { hasMovieCategories && query.isEmpty ? movieCategory : .all }
    private var searchPrompt: String { hasMovieCategories ? "Search all movies" : "Search " + section.rawValue }

    private var categoryPicker: some View {
        Picker("Movie Category", selection: $movieCategory) {
            ForEach(MovieCategory.allCases) { category in Text(category.rawValue).tag(category) }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("movie.category")
    }

    var body: some View {
        catalog
            .onChange(of: plex.linked) { _, linked in if !linked && catalogOrigin == "plex" { catalogOrigin = "discover" } }
            .task(id: "\(section.rawValue)|\(query)|\(revision)|\(catalogOrigin)|\(activeCategory.rawValue)|\(plex.stateKey)") { await load() }
    }

    private var catalog: some View {
        #if os(tvOS)
        VStack(alignment: .leading, spacing: 20) {
            Text(section.rawValue).font(.system(size: 56, weight: .bold)).accessibilityAddTraits(.isHeader)
            HStack(spacing: 18) {
                TextField(searchPrompt, text: $query)
                    .accessibilityIdentifier("tv.catalog.search")
                if !local && section != .anime {
                    Picker("Catalog", selection: $catalogOrigin) {
                        Text("Discover").tag("discover")
                        Text("Plex Library").tag("plex")
                    }
                    .pickerStyle(.menu)
                }
                if hasMovieCategories && query.isEmpty { categoryPicker }
            }
            .focusSection()
            GeometryReader { viewport in
                ScrollView {
                    VStack(alignment: .leading, spacing: 30) {
                        if loading { ProgressView("Loading titles…") }
                        if let error {
                            Text(error).foregroundStyle(.secondary)
                            Button("Try Again") { revision += 1 }.buttonStyle(.bordered)
                        }
                        if shown.isEmpty && !loading && error == nil {
                            ContentUnavailableView("No titles yet", systemImage: section.icon,
                                description: Text(local ? subtitle : "Try another search."))
                                .frame(minHeight: 320)
                        }
                        posterGrid(availableWidth: max(1, viewport.size.width - 28))
                        if hasMore {
                            Button(loadingMore ? "Loading…" : "Load More") { Task { await loadMore() } }
                                .buttonStyle(.bordered).disabled(loadingMore || loading)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .focusSection()
        }
        .padding(.top, 20)
        .padding(.horizontal, 12)
        #else
        GeometryReader { viewport in
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(section.rawValue).font(.largeTitle.bold())
                        Text(subtitle).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }.padding(.top, 6)
                if !local && section != .anime {
                    Picker("Catalog", selection: $catalogOrigin) {
                        Text("Discover").tag("discover")
                        Text("Plex Library").tag("plex")
                    }.pickerStyle(.segmented)
                }
                if hasMovieCategories && query.isEmpty { categoryPicker }
                if loading { ProgressView("Loading titles…").frame(maxWidth: .infinity).padding(40) }
                if let error {
                    VStack(spacing: 14) {
                        Text(error).foregroundStyle(.secondary)
                        Button("Try Again") { revision += 1 }
                    }.frame(maxWidth: .infinity).padding(30)
                }
                if shown.isEmpty && !loading && error == nil {
                    ContentUnavailableView("No titles yet", systemImage: section.icon,
                                           description: Text(local ? "Titles you save or start watching appear here." : "Try another search."))
                }
                posterGrid(availableWidth: max(1, viewport.size.width - 56))
                if hasMore {
                    Button(loadingMore ? "Loading…" : "Load More") { Task { await loadMore() } }.disabled(loadingMore || loading)
                        .frame(maxWidth: .infinity).padding()
                }
            }.padding(28)
        }
        }
        .streamPageBackground()
        .navigationTitle(section.rawValue)
        .searchable(text: $query, prompt: searchPrompt)
        #endif
    }
    private func posterGrid(availableWidth: CGFloat) -> some View {
        let layout = VideoPosterGridLayout(availableWidth: availableWidth)
        return LazyVGrid(columns: layout.columns, spacing: 18) {
            ForEach(shown, id: \.key) { media in
                NavigationLink(value: media) {
                    PosterView(media: media, posterWidth: layout.posterWidth)
                }
                #if os(tvOS)
                .buttonStyle(.card)
                .accessibilityIdentifier("tv.poster." + media.key)
                #else
                .buttonStyle(.plain)
                #endif
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    var subtitle: String {
        switch section {
        case .movies, .series:
            if catalogOrigin == "plex" {
                let id = plex.selection.library(type: section == .series ? "series" : "movie")
                return plex.libraries.first(where: { $0.id == id }).map { "Plex · " + $0.name } ?? "Choose your library in Sources → Plex."
            }
            return "Browse your Plex library or discover titles from your streaming sources."
        case .anime: return "Browse and search anime series and movies."
        case .saved: return "Your next movie night starts here."
        case .history: return "Pick up where you left off."
        case .downloads, .sources, .appearance: return ""
        }
    }
    private func load() async {
        guard !local else { return }
        let generation = UUID()
        catalogGeneration = generation
        loading = true; error = nil; items = []; hasMore = false; loadingMore = false; animePage = 1
        do {
            if !query.isEmpty { try await Task.sleep(for: .milliseconds(350)) }
            let type = section == .series ? "series" : "movie"
            let result: [Media]
            var moreAnime = false
            if section == .anime {
                (result, moreAnime) = try await library.anime.page(query: query, number: 1)
            } else if catalogOrigin == "plex" {
                result = try await plex.client.catalog(selection: plex.selection, type: type, query: query)
            } else {
                result = try await library.provider.catalog(type: type, query: query, movieCategory: activeCategory)
            }
            try Task.checkCancellation()
            guard generation == catalogGeneration else { return }
            items = result; hasMore = section == .anime ? moreAnime : catalogOrigin == "plex" && result.count >= 100; loading = false
        } catch is CancellationError { }
        catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription; loading = false
        }
    }
    private func loadMore() async {
        guard section == .anime || catalogOrigin == "plex", hasMore, !loadingMore else { return }
        let generation = catalogGeneration
        loadingMore = true
        do {
            let result: [Media]
            let more: Bool
            if section == .anime {
                (result, more) = try await library.anime.page(query: query, number: animePage + 1)
            } else {
                result = try await plex.client.catalog(selection: plex.selection, type: section == .series ? "series" : "movie", query: query, offset: items.count)
                more = result.count >= 100
            }
            guard generation == catalogGeneration else { return }
            var seen = Set(items.map(\.key))
            items += result.filter { seen.insert($0.key).inserted }
            hasMore = more
            if section == .anime { animePage += 1 }
        } catch { if generation == catalogGeneration { self.error = error.localizedDescription } }
        if generation == catalogGeneration { loadingMore = false }
    }

}

// Ported from iPlex's fixed-width poster-grid layout: artwork cannot exceed its grid cell.
struct VideoPosterGridLayout {
    let columns: [GridItem]
    let posterWidth: CGFloat
    init(availableWidth: CGFloat) {
        #if os(tvOS)
        let preferred: CGFloat = 208
        let spacing: CGFloat = 26
        #else
        let preferred: CGFloat = 150
        let spacing: CGFloat = 18
        #endif
        let count = max(1, Int((availableWidth + spacing) / (preferred + spacing)))
        let fitted = floor((availableWidth - CGFloat(count - 1) * spacing) / CGFloat(count))
        let cardWidth = max(32, min(fitted, floor(preferred * 1.3)))
        posterWidth = max(16, cardWidth - 16)
        columns = Array(repeating: GridItem(.fixed(cardWidth), spacing: spacing, alignment: .top), count: count)
    }
}

extension View {
    func streamPageBackground() -> some View {
        background {
            #if os(iOS)
            StreamBackground()
            #endif
        }
    }
}
