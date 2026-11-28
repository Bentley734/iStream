import SwiftUI
import UIKit

struct LegacyHome: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var plex: PlexStore
    @EnvironmentObject private var downloads: DownloadStore
    @AppStorage(MovieCategory.visibilityPreferenceKey) private var showCategories = true
    @State private var tab = LegacyTab.movies
    @State private var search = ""
    @State private var category = MovieCategory.all
    @State private var usePlex = false
    @State private var results: [Media] = []
    @State private var loading = false
    @State private var failure: String?
    @State private var loadingTask: Task<Void, Never>?
    @State private var detail: Media?
    @State private var playback: LegacyPlayback?
    @State private var showSettings = false
    @State private var more = false
    @State private var page = 1

    var body: some View {
        ZStack {
            LegacyBackdrop()
            VStack(spacing: 0) {
                masthead
                TabView(selection: $tab) {
                    ForEach(LegacyTab.allCases) { destination in
                        Group {
                            if destination == .library {
                                LegacyLibrary(open: openDetails, play: showPlayer)
                            } else if destination == tab {
                                catalog
                            } else {
                                Color.clear
                            }
                        }
                        .tabItem { Label(destination.rawValue, systemImage: destination.symbol) }
                        .tag(destination)
                    }
                }
            }
            .opacity(detail == nil && playback == nil ? 1 : 0)
            .allowsHitTesting(detail == nil && playback == nil)
            .accessibilityHidden(detail != nil || playback != nil)

            if let detail {
                LegacyDetails(initial: detail, onBack: { self.detail = nil }, play: showPlayer)
                    .id(detail.key)
                    .opacity(playback == nil ? 1 : 0)
                    .allowsHitTesting(playback == nil)
                    .accessibilityHidden(playback != nil)
            }

            if let playback {
                LegacyPlayer(playback: playback, onClose: { self.playback = nil })
                    .id(playback.id)
            }
        }
        .foregroundColor(LegacyTheme.ink)
        .accentColor(LegacyTheme.accent)
        .onAppear { refresh() }
        .onChange(of: tab) { _ in
            search = ""
            refresh()
        }
        .onChange(of: search) { _ in refresh(debounce: true) }
        .onChange(of: category) { _ in refresh() }
        .onChange(of: showCategories) { _ in refresh() }
        .onChange(of: usePlex) { _ in refresh() }
        .onChange(of: plex.stateKey) { _ in if usePlex { refresh() } }
        .sheet(isPresented: $showSettings) { LegacySettings().environmentObject(library).environmentObject(plex) }
    }

    private var masthead: some View {
        HStack(spacing: 11) {
            Image(systemName: "play.fill")
                .font(.system(size: 15, weight: .heavy))
                .frame(width: 34, height: 34)
                .foregroundColor(LegacyTheme.background)
                .background(LegacyTheme.accent)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            Text("iStream").font(.system(size: 24, weight: .heavy, design: .rounded))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button(action: { showSettings = true }) { LegacyIcon(symbol: "gearshape") }
                .buttonStyle(PlainButtonStyle()).accessibilityLabel("Settings")
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 8)
    }

    private var catalog: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(tab.rawValue).font(.largeTitle.weight(.bold)).accessibilityAddTraits(.isHeader)
                searchBar
                HStack(spacing: 8) {
                    if tab != .anime && plex.linked {
                        Menu {
                            Button("Discover") { usePlex = false }
                            Button("Plex Library") { usePlex = true }
                        } label: { LegacyActionLabel(title: usePlex ? "Plex Library" : "Discover", symbol: "rectangle.stack") }
                    }
                    if tab == .movies && !usePlex && showCategories && search.isEmpty {
                        Menu {
                            ForEach(MovieCategory.allCases) { option in
                                Button(option.label) { category = option }
                            }
                        } label: { LegacyActionLabel(title: category.label, symbol: "line.horizontal.3.decrease") }
                    }
                }
                if !search.isEmpty || results.isEmpty { status }
                if let featured = results.first, search.isEmpty {
                    feature(featured)
                    if results.count > 1 {
                        Text(usePlex ? "Your Library" : "Browse \(tab.rawValue)")
                            .font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
                    }
                }
                let grid = search.isEmpty ? Array(results.dropFirst()) : results
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 138, maximum: 203), spacing: 14, alignment: .top)], spacing: 18) {
                    ForEach(grid, id: \.key) { media in poster(media) }
                }
                if !results.isEmpty && search.isEmpty { status }
                if more {
                    Button(action: loadMore) {
                        LegacyActionLabel(title: "Load More", symbol: "arrow.down.circle")
                            .frame(maxWidth: .infinity)
                    }.disabled(loading)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 12)
            .padding(.bottom, 26)
            .frame(maxWidth: 1050)
            .frame(maxWidth: .infinity)
        }
        .id(tab)
    }

    private var searchBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").foregroundColor(LegacyTheme.accent)
            TextField("Search \(tab.rawValue)", text: $search)
                .autocapitalization(.none).disableAutocorrection(true)
                .accessibilityIdentifier("legacy.search")
            if !search.isEmpty {
                Button(action: { search = "" }) {
                    Image(systemName: "xmark.circle.fill").padding(5)
                }.accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 48)
        .background(LegacyTheme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(LegacyTheme.outline))
    }

    @ViewBuilder private var status: some View {
        if loading { ProgressView().frame(maxWidth: .infinity).padding(22) }
        if let failure {
            VStack(spacing: 12) {
                Text(failure).foregroundColor(LegacyTheme.muted).multilineTextAlignment(.center)
                Button("Try Again") { refresh() }
            }.frame(maxWidth: .infinity).padding(16)
        } else if !loading && results.isEmpty {
            LegacyEmpty(title: "No titles found", message: "Try another search.", symbol: "magnifyingglass")
        }
    }

    private func feature(_ media: Media) -> some View {
        Button(action: { openDetails(media) }) {
            ZStack(alignment: .bottomLeading) {
                LegacyArtwork(media: media, backdrop: true)
                LinearGradient(gradient: Gradient(colors: [.clear, LegacyTheme.background.opacity(0.32), LegacyTheme.background]),
                               startPoint: .top, endPoint: .bottom)
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 7) {
                        if !media.year.isEmpty { Text(media.year).font(.caption.weight(.semibold)).foregroundColor(LegacyTheme.accent) }
                        Text(media.title).font(.system(size: 29, weight: .bold)).lineLimit(3)
                    }
                    Spacer(minLength: 12)
                    Image(systemName: "arrow.up.right").font(.system(size: 16, weight: .bold))
                        .foregroundColor(LegacyTheme.background)
                        .frame(width: 40, height: 40)
                        .background(LegacyTheme.accent).clipShape(Circle())
                }.padding(17)
            }
            .frame(height: 248)
            .clipShape(RoundedRectangle(cornerRadius: 19))
            .overlay(RoundedRectangle(cornerRadius: 19).stroke(LegacyTheme.outline).allowsHitTesting(false))
            .contentShape(RoundedRectangle(cornerRadius: 19))
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(media.title)
        .accessibilityIdentifier("legacy.feature")
    }

    private func poster(_ media: Media) -> some View {
        Button(action: { openDetails(media) }) {
            VStack(alignment: .leading, spacing: 8) {
                Color.clear.aspectRatio(2 / 3, contentMode: .fit)
                    .overlay(LegacyArtwork(media: media))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                Text(media.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !media.year.isEmpty {
                    Text(media.year).font(.caption).foregroundColor(LegacyTheme.muted)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(media.title)
        .accessibilityIdentifier("legacy.poster")
    }

    private func openDetails(_ media: Media) {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        detail = media
    }

    private func showPlayer(_ playback: LegacyPlayback) {
        self.playback = playback
    }

    private func refresh(debounce: Bool = false) {
        loadingTask?.cancel()
        results = []; more = false; page = 1
        request(offset: 0, debounce: debounce)
    }

    private func loadMore() {
        guard !loading else { return }
        request(offset: results.count)
    }

    private func request(offset: Int, debounce: Bool = false) {
        guard tab != .library else { loading = false; return }
        let destination = tab
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let filter = showCategories ? category : .all
        let fromPlex = usePlex && plex.linked
        let next = offset == 0 ? 1 : page + 1
        loading = true; failure = nil
        loadingTask = Task {
            do {
                if debounce { try await Task.sleep(nanoseconds: 300_000_000) }
                let items: [Media]
                let hasMore: Bool
                if destination == .anime {
                    (items, hasMore) = try await library.anime.page(query: query, number: next)
                } else if fromPlex {
                    items = try await plex.client.catalog(selection: plex.selection, type: destination.mediaType, query: query, offset: offset)
                    hasMore = items.count >= 100
                } else {
                    items = try await library.provider.catalog(type: destination.mediaType, query: query, movieCategory: filter)
                    hasMore = false
                }
                try Task.checkCancellation()
                var seen = Set(results.map(\.key))
                results.append(contentsOf: items.filter { seen.insert($0.key).inserted })
                more = hasMore; page = next; loading = false
            } catch {
                guard !Task.isCancelled else { return }
                failure = error.localizedDescription
                loading = false
            }
        }
    }
}
