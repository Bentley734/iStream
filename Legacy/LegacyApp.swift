import AVFoundation
import SwiftUI

@main
struct LegacyApp: App {
    @StateObject private var library = LibraryStore()
    @StateObject private var downloads = DownloadStore()

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    var body: some Scene {
        WindowGroup {
            LegacyHome()
                .environmentObject(library)
                .environmentObject(library.plex)
                .environmentObject(downloads)
                .preferredColorScheme(.dark)
                .alert(isPresented: Binding(get: { downloads.failure != nil },
                                            set: { if !$0 { downloads.failure = nil } })) {
                    Alert(title: Text("Downloads"), message: Text(downloads.failure ?? ""))
                }
        }
    }
}

enum LegacyTab: String, CaseIterable, Identifiable {
    case movies = "Movies", shows = "TV Shows", anime = "Anime", library = "Library"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .movies: return "film"
        case .shows: return "tv"
        case .anime: return "sparkles"
        case .library: return "bookmark"
        }
    }
    var mediaType: String { self == .shows ? "series" : "movie" }
}

enum LegacyTheme {
    static let ink = Color(red: 0.94, green: 0.96, blue: 0.98)
    static let muted = Color(red: 0.62, green: 0.69, blue: 0.75)
    static let accent = Color(red: 0.39, green: 0.91, blue: 0.76)
    static let background = Color(red: 0.035, green: 0.059, blue: 0.086)
    static let panel = Color(red: 0.080, green: 0.120, blue: 0.156)
    static let outline = Color.white.opacity(0.11)
}

struct LegacyBackdrop: View {
    var body: some View {
        ZStack {
            LegacyTheme.background
            RadialGradient(gradient: Gradient(colors: [Color(red: 0.09, green: 0.22, blue: 0.24), .clear]),
                           center: .topTrailing, startRadius: 15, endRadius: 370)
        }
        .edgesIgnoringSafeArea(.all)
    }
}

struct LegacyActionLabel: View {
    var title: String
    var symbol: String
    var prominent = false

    var body: some View {
        Label(title, systemImage: symbol)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 15)
            .padding(.vertical, 12)
            .foregroundColor(prominent ? LegacyTheme.background : LegacyTheme.ink)
            .background(prominent ? LegacyTheme.accent : LegacyTheme.panel)
            .clipShape(Capsule())
    }
}

struct LegacyIcon: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .semibold))
            .frame(width: 44, height: 44)
            .background(LegacyTheme.panel)
            .clipShape(Circle())
            .overlay(Circle().stroke(LegacyTheme.outline))
    }
}

struct LegacyEmpty: View {
    let title: String
    let message: String
    let symbol: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 27, weight: .light))
                .foregroundColor(LegacyTheme.accent)
            Text(title).font(.headline)
            if !message.isEmpty {
                Text(message).font(.subheadline).foregroundColor(LegacyTheme.muted)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: 360)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}

struct LegacyArtwork: View {
    let media: Media
    var backdrop = false
    @EnvironmentObject private var plex: PlexStore
    @State private var picture: UIImage?
    @State private var loader: Task<Void, Never>?
    private static let cache = NSCache<NSString, UIImage>()

    private var address: URL? { backdrop ? media.backdrop ?? media.poster : media.poster }
    private var key: String { media.plex == nil ? address?.absoluteString ?? media.key : "\(media.key)|\(backdrop)" }

    var body: some View {
        GeometryReader { area in
            ZStack {
                LinearGradient(gradient: Gradient(colors: [LegacyTheme.panel, LegacyTheme.background]),
                               startPoint: .topTrailing, endPoint: .bottomLeading)
                if let picture {
                    Image(uiImage: picture).resizable().scaledToFill()
                        .frame(width: area.size.width, height: area.size.height)
                } else {
                    Image(systemName: "film").font(.title)
                        .foregroundColor(LegacyTheme.muted.opacity(0.65))
                }
            }
            .frame(width: area.size.width, height: area.size.height)
            .clipped()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear(perform: load)
        .onChange(of: key) { _ in load() }
        .onDisappear { loader?.cancel() }
    }

    private func load() {
        loader?.cancel()
        let cacheKey = key as NSString
        picture = Self.cache.object(forKey: cacheKey)
        guard picture == nil else { return }
        loader = Task {
            let data: Data?
            if let reference = media.plex {
                data = try? await plex.client.artwork(reference, backdrop: backdrop)
            } else if let address, address.scheme == "https" {
                let request = URLRequest(url: address, timeoutInterval: 12)
                if let (bytes, response) = try? await URLSession.shared.streamData(for: request),
                   let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) {
                    data = bytes
                } else { data = nil }
            } else { data = nil }
            guard !Task.isCancelled, let data, let value = UIImage(data: data) else { return }
            Self.cache.setObject(value, forKey: cacheKey)
            picture = value
        }
    }
}
