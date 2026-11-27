import SwiftUI

struct UpdatesView: View {
    #if os(macOS)
    @EnvironmentObject private var updates: MacAppUpdates
    @EnvironmentObject private var downloads: DownloadStore
    #else
    @State private var checking = false
    @State private var status = ""
    @State private var release: PublishedRelease?
    #endif

    var body: some View {
        GlassPanel(title: "App updates") {
            Text("iStream \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown")")
                .font(.caption).foregroundStyle(.secondary)
            #if os(macOS)
            Button(updates.buttonTitle, action: updates.act)
                .disabled(updates.installing || (updates.ready && !downloads.active.isEmpty))
            if !updates.status.isEmpty { Text(updates.status).font(.caption).foregroundStyle(.secondary) }
            if updates.ready && !downloads.active.isEmpty {
                Text("Wait for active video downloads before restarting.").font(.caption).foregroundStyle(.secondary)
            }
            #else
            Button(checking ? "Checking for Updates…" : "Check for Updates") { Task { await check() } }.disabled(checking)
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
            if let release {
                #if os(tvOS)
                Text("Get the Apple TV build at \(release.page.absoluteString).").font(.caption)
                #else
                Link("Open GitHub Release", destination: release.page)
                #endif
                Text("This build requires device signing before installation.").font(.caption).foregroundStyle(.secondary)
            }
            #endif
        }
    }

    #if !os(macOS)
    private func check() async {
        guard !checking, let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String else { return }
        checking = true
        release = nil
        status = ""
        defer { checking = false }
        do {
            let request = URLRequest(url: PublishedRelease.endpoint, cachePolicy: .reloadIgnoringLocalCacheData)
            let data = try await HTTPClient().data(request, timeout: 15)
            #if os(tvOS)
            let platform = PublishedRelease.Platform.tvOS
            #else
            let platform = PublishedRelease.Platform.iOS
            #endif
            release = try PublishedRelease.newer(in: data, than: version, platform: platform)
            status = release.map { "iStream \($0.version) is available." } ?? "iStream \(version) is up to date."
        } catch {
            status = error.localizedDescription
        }
    }
    #endif
}
