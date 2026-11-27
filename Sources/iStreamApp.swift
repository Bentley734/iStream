import SwiftUI
#if !os(macOS)
import AVFAudio
#endif

@main
struct iStreamApp: App {
    @StateObject private var library = LibraryStore()
    init() {
        #if !os(macOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
    }
    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(library).environmentObject(library.plex).preferredColorScheme(.dark)

                #if os(macOS)
                .frame(minWidth: 900, minHeight: 620)
                #endif
        }
    }
}

enum Section: String, CaseIterable, Identifiable {
    case movies = "Movies", series = "TV Shows", saved = "Watchlist", history = "Continue Watching", sources = "Sources", appearance = "Settings"
    var id: Self { self }
    var icon: String {
        switch self {
        case .movies: "film"
        case .series: "tv"
        case .saved: "bookmark"
        case .history: "play.circle"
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
    @State private var selection: Section? = .movies
    var body: some View {
        root.tint(appearance.accent).foregroundStyle(appearance.text)
    }
    private var root: some View {
        #if os(tvOS)
        TabView {
            ForEach(Section.allCases) { section in
                NavigationStack { content(section) }.tabItem { Label(section.rawValue, systemImage: section.icon) }
            }
        }
        #elseif os(macOS)
        HStack(spacing: 0) {
            desktopSidebar.frame(width: 216)
            NavigationStack { content(selection ?? .movies).id(selection).pageTransition(on: selection) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped().musicGlass(appearance, radius: 22).clipShape(RoundedRectangle(cornerRadius: 22)).padding(7)
        }.background { StreamBackground() }
        #else
        NavigationSplitView {
            List(Section.allCases, selection: $selection) { section in
                Label(section.rawValue, systemImage: section.icon)
                    .font(.headline).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10).musicGlass(appearance, radius: 14, interactive: true).tag(section)
                    .listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            .scrollContentBackground(.hidden)
            .background { StreamBackground() }
            .navigationTitle("iStream")
            .navigationSplitViewColumnWidth(min: 180, ideal: 220)
        } detail: {
            NavigationStack { content(selection ?? .movies).id(selection).pageTransition(on: selection) }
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
                        ForEach([Section.movies, .series, .saved, .history]) { sidebarButton($0) }
                    }
                }.padding(24)
            }.frame(maxHeight: .infinity)
            VStack(alignment: .leading, spacing: 10) {
                sidebarButton(.sources)
                sidebarButton(.appearance)
            }.padding(.horizontal, 24).padding(.bottom, 24).padding(.top, 10)
        }.musicGlass(appearance, radius: 20).padding(7)
    }
    private func sidebarButton(_ section: Section) -> some View {
        Button { selection = section } label: {
            Label { Text(section.rawValue).lineLimit(2) } icon: { Image(systemName: section.icon).frame(width: 20) }
                .font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 11).padding(.vertical, 10)
                .foregroundStyle(selection == section ? appearance.accent : appearance.text)
                .background(selection == section ? appearance.accent.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(.interaction, RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain).glassHover()
            .accessibilityAddTraits(selection == section ? [.isSelected] : [])
    }
    @ViewBuilder private func content(_ section: Section) -> some View {
        if section == .sources { SourcesView() }
        else if section == .appearance { AppearanceView() }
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
            Text(media.title).font(.headline).lineLimit(2).frame(width: posterWidth, height: 44, alignment: .topLeading)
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
    var body: some View {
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
                if !local {
                    Picker("Catalog", selection: $catalogOrigin) {
                        Text("Discover").tag("discover")
                        Text("Plex Library").tag("plex")
                    }.pickerStyle(.segmented)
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
        .searchable(text: $query, prompt: "Search \(section.rawValue)")
        .onChange(of: plex.linked) { _, linked in if !linked && catalogOrigin == "plex" { catalogOrigin = "discover" } }
        .task(id: "\(section.rawValue)|\(query)|\(revision)|\(catalogOrigin)|\(plex.stateKey)") { await load() }
    }
    private func posterGrid(availableWidth: CGFloat) -> some View {
        let layout = VideoPosterGridLayout(availableWidth: availableWidth)
        return LazyVGrid(columns: layout.columns, spacing: 18) {
            ForEach(shown, id: \.key) { media in
                NavigationLink { DetailsView(initial: media) } label: {
                    PosterView(media: media, posterWidth: layout.posterWidth)
                }.buttonStyle(.plain)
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
        case .saved: return "Your next movie night starts here."
        case .history: return "Pick up where you left off."
        case .sources, .appearance: return ""
        }
    }
    private func load() async {
        guard !local else { return }
        let generation = UUID()
        catalogGeneration = generation
        loading = true; error = nil; items = []; hasMore = false; loadingMore = false
        do {
            if !query.isEmpty { try await Task.sleep(for: .milliseconds(350)) }
            let provider: any MediaProvider = catalogOrigin == "plex" ? PlexProvider(client: plex.client, selection: plex.selection) : library.provider
            let result = try await provider.catalog(type: section == .series ? "series" : "movie", query: query)
            try Task.checkCancellation()
            guard generation == catalogGeneration else { return }
            items = result; hasMore = catalogOrigin == "plex" && result.count >= 100; loading = false
        } catch is CancellationError { }
        catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription; loading = false
        }
    }
    private func loadMore() async {
        guard catalogOrigin == "plex", hasMore, !loadingMore else { return }
        let generation = catalogGeneration
        loadingMore = true
        do {
            let result = try await plex.client.catalog(selection: plex.selection, type: section == .series ? "series" : "movie", query: query, offset: items.count)
            guard generation == catalogGeneration else { return }
            var seen = Set(items.map(\.key))
            items += result.filter { seen.insert($0.key).inserted }
            hasMore = result.count >= 100
        } catch { if generation == catalogGeneration { self.error = error.localizedDescription } }
        if generation == catalogGeneration { loadingMore = false }
    }

}

// Ported from iPlex's fixed-width poster-grid layout: artwork cannot exceed its grid cell.
struct VideoPosterGridLayout {
    let columns: [GridItem]
    let posterWidth: CGFloat
    init(availableWidth: CGFloat) {
        let preferred: CGFloat = 150
        let spacing: CGFloat = 18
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
            #if !os(macOS)
            StreamBackground()
            #endif
        }
    }
}
