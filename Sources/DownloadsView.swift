import SwiftUI
#if !os(tvOS)
import UniformTypeIdentifiers

private struct DownloadExport: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .movie) { video in SentTransferredFile(video.url) }
    }
}
#endif

struct DownloadsView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var downloads: DownloadStore
    @State private var playback: Playback?
    @State private var itemToDelete: DownloadedVideo?
    #if !os(tvOS)
    @State private var export: DownloadExport?
    @State private var exporting = false
    #endif

    @State private var query = ""

    private var visibleDownloads: [DownloadedVideo] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return downloads.completed.filter { term.isEmpty || "\($0.title) \($0.source)".localizedCaseInsensitiveContains(term) }
    }

    var body: some View {
        VStack(spacing: 12) {
            #if os(tvOS)
            VStack(alignment: .leading, spacing: 20) {
                Text("Downloads").font(.system(size: 56, weight: .bold)).accessibilityAddTraits(.isHeader)
                search.accessibilityIdentifier("tv.downloads.search")
            }
            .padding(.horizontal, 12).padding(.top, 20)
            #else
            ViewThatFits(in: .horizontal) {
                HStack {
                    heading.fixedSize()
                    Spacer()
                    search.frame(width: 205)
                }
                VStack(alignment: .leading, spacing: 10) {
                    heading
                    search.frame(maxWidth: 205).frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(.horizontal, 28).padding(.vertical, 20)
            #endif

            if !downloads.active.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(downloads.active) { job in
                            HStack {
                                ProgressView().accessibilityLabel("Downloading")
                                Text(job.title)
                                Spacer()
                                Button("Cancel download", systemImage: "xmark.circle") { downloads.cancel(job.id) }
                                    .labelStyle(.iconOnly)
                            }
                        }
                    }.padding(.horizontal, 28)
                }
                #if os(tvOS)
                .frame(maxHeight: min(250, CGFloat(downloads.active.count) * 80))
                #else
                .frame(maxHeight: min(170, CGFloat(downloads.active.count) * 50))
                #endif
            }

            if visibleDownloads.isEmpty {
                ContentUnavailableView(downloads.completed.isEmpty ? "No downloads yet" : "No matching downloads",
                                       systemImage: "arrow.down.circle",
                                       description: downloads.completed.isEmpty ? Text("Use the download button next to a compatible stream.") : nil)
                    .frame(maxWidth: 440)
                    .padding(.horizontal, 20)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(visibleDownloads) { item in downloadRow(item) }
                    }.padding(.horizontal, 28).padding(.top, 12)
                }
                #if os(tvOS)
                .focusSection()
                #else
                .frame(maxWidth: 720, maxHeight: .infinity)
                #endif
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .streamPageBackground().navigationTitle("Downloads").onAppear { downloads.reload() }
        .confirmationDialog("Delete this download?", isPresented: Binding(get: { itemToDelete != nil },
                            set: { if !$0 { itemToDelete = nil } }), presenting: itemToDelete) { item in
            Button("Delete Download", role: .destructive) { downloads.delete(item); itemToDelete = nil }
        } message: { item in
            Text(item.title)
        }
        #if !os(tvOS)
        .fileExporter(isPresented: $exporting, item: export, contentTypes: [.movie],
                      defaultFilename: export?.url.lastPathComponent) { result in
            if case .failure(let error) = result { downloads.failure = error.localizedDescription }
            export = nil
        } onCancellation: {
            export = nil
        }
        #endif
        #if os(macOS)
        .sheet(item: $playback) { PlaybackView(playback: $0).environmentObject(library) }
        #else
        .fullScreenCover(item: $playback) { PlaybackView(playback: $0).environmentObject(library) }
        #endif
    }
    private var heading: some View {
        Text("Downloads").font(.largeTitle.bold())
    }

    private var search: some View {
        TextField("Search downloads", text: $query)
            #if !os(tvOS)
            .textFieldStyle(.roundedBorder)
            #endif
    }

    private func downloadRow(_ item: DownloadedVideo) -> some View {
        HStack {
            Button {
                if let file = downloads.file(for: item) {
                    let stream = Stream(id: item.id.uuidString, name: item.source, detail: "Downloaded video", url: file,
                                        audioLanguages: item.audioLanguages ?? [])
                    playback = Playback(media: item.media, episode: item.episode, stream: stream)
                } else {
                    downloads.reload()
                    downloads.failure = "This video is no longer on this device."
                }
            } label: {
                HStack {
                    Image(systemName: "play.circle.fill").font(.title)
                    VStack(alignment: .leading) {
                        Text(item.title).font(.headline)
                        Text("\(item.source) · \(ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }
            #if os(tvOS)
            .buttonStyle(.bordered)
            #else
            .buttonStyle(.plain)
            #endif
            #if !os(tvOS)
            if let file = downloads.file(for: item) {
                Button("Save a copy", systemImage: "square.and.arrow.up") {
                    export = DownloadExport(url: file)
                    exporting = true
                }.labelStyle(.iconOnly)
            }
            #endif
            Button("Delete download", systemImage: "trash", role: .destructive) { itemToDelete = item }
                .labelStyle(.iconOnly)
        }.padding(.vertical, 8)
    }

}
