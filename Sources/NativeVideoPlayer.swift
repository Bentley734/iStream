import SwiftUI
#if os(macOS)
import VLCKit
#elseif os(iOS)
import MobileVLCKit
#elseif os(tvOS)
import TVVLCKit
#endif

struct NativeVideoPlayer: View {
    let url: URL
    let startAt: Double
    let subtitleMode: VideoSubtitleMode
    let progress: (Double, Bool) -> Void
    let fallback: ((Double) -> Void)?
    var onFailure: ((Double?) -> Void)? = nil
    var preferredAudioLanguage: AudioLanguage = .all
    var httpReferer: URL? = nil
    var playbackTitle: String? = nil

    #if os(tvOS)
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @FocusState private var tvFocus: TVFocus?
    @State private var controlsDeadline: ContinuousClock.Instant?
    @State private var trackMenu: TVTrackMenu?

    private enum TVFocus { case reveal, play, close }

    private struct PlaybackRevealStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { configuration.label }
    }

    private enum TVTrackMenu: String, Identifiable {
        case audio = "Audio", subtitles = "Subtitles"
        var id: Self { self }
    }

    private var tvControlsVisible: Bool { controlsDeadline != nil }
    #endif

    #if os(macOS)
    @Environment(\.macVideoPresentation) private var presentation
    @State private var isFullscreen = false
    @State private var fullscreenFill = true
    #endif
    @State private var player = VLCMediaPlayer(options: ["--quiet", "--no-interact"])
    @State private var current = 0.0
    @State private var duration = 0.0
    @State private var seekable = false
    @State private var playing = false
    @State private var ready = false
    @State private var ended = false
    @State private var scrubbing = false
    @State private var scrubPosition = 0.0
    @State private var inlineFill = false
    @State private var framing = VideoFraming()
    @State private var subtitles: [SubtitleTrack] = []
    @State private var selectedSubtitle: Int32 = -1
    @State private var subtitleDefaultApplied = false
    @State private var subtitleCount = -1
    @State private var audioTracks: [SubtitleTrack] = []
    @State private var selectedAudio: Int32 = -1
    @State private var audioSelectionIsFinal = false

    private struct SubtitleTrack: Identifiable, Equatable {
        let id: Int32
        let name: String
    }

    private var fillsViewport: Bool {
        #if os(macOS)
        if isFullscreen { return fullscreenFill }
        #endif
        return inlineFill
    }

    var body: some View {
        playerLayout
            .task(id: url) { await play() }
            .onDisappear {
                if ready { progress(current, ended) }
                player.stop()
                player.media = nil
            }
    }

    @ViewBuilder private var playerLayout: some View {
        #if os(tvOS)
        tvPlayer
        #else
        VStack(spacing: 8) {
            drawable.frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    if !ready { ProgressView("Opening video…").allowsHitTesting(false) }
                }
            controls
        }
        #endif
    }

    #if os(tvOS)
    private var tvPlayer: some View {
        ZStack(alignment: .bottom) {
            drawable
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            if !ready { ProgressView("Opening video…").frame(maxHeight: .infinity) }

            if tvControlsVisible {
                tvControls
                    .padding(20)
                    .transition(.opacity)
            } else {
                Button(action: showTVControls) {
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlaybackRevealStyle())
                .focusEffectDisabled()
                .focused($tvFocus, equals: .reveal)
                .accessibilityLabel("Show playback controls")
                .accessibilityIdentifier("tv.playback.reveal")
                .onMoveCommand { _ in showTVControls() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            TVPlaybackRemoteActivity(onActivity: showTVControls)
        }
        .defaultFocus($tvFocus, tvControlsVisible ? (ready ? .play : .close) : .reveal)
        .task(id: tvControlsVisible) {
            tvFocus = tvControlsVisible ? (ready ? .play : .close) : .reveal
        }
        .task(id: controlsDeadline) {
            guard let controlsDeadline, trackMenu == nil, !voiceOverEnabled else { return }
            try? await ContinuousClock().sleep(until: controlsDeadline)
            guard !Task.isCancelled else { return }
            hideTVControls()
        }
        .onPlayPauseCommand {
            toggle()
            showTVControls()
        }
        .onExitCommand {
            if tvControlsVisible { hideTVControls() }
            else { dismiss() }
        }
        .sheet(item: $trackMenu, onDismiss: showTVControls) { menu in
            tvTracks(menu)
        }
    }

    private var tvControls: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 18) {
                if let playbackTitle {
                    Text(playbackTitle).font(.headline).lineLimit(1)
                }
                Spacer(minLength: 12)
                TVActionButton(title: "Close", icon: "xmark") { dismiss() }
                    .focused($tvFocus, equals: .close)
            }
            HStack(spacing: 14) {
                Text(time(current)).monospacedDigit()
                ProgressView(value: min(current, duration), total: max(1, duration))
                    .accessibilityLabel("Playback position")
                Text(time(duration)).monospacedDigit()
            }
            HStack(spacing: 14) {
                TVActionButton(title: "Back 10s", icon: "gobackward.10") { seek(current - 10) }
                    .disabled(!seekable)
                TVActionButton(title: playing ? "Pause" : "Play", icon: playing ? "pause.fill" : "play.fill",
                               action: toggle)
                    .focused($tvFocus, equals: .play)
                    .disabled(!ready)
                TVActionButton(title: "Forward 10s", icon: "goforward.10") { seek(current + 10) }
                    .disabled(!seekable)
                Spacer(minLength: 12)
                if audioTracks.count > 1 {
                    TVActionButton(title: "Audio", icon: "waveform") { trackMenu = .audio }
                }
                if !subtitles.isEmpty {
                    TVActionButton(title: "Subtitles", icon: "captions.bubble") { trackMenu = .subtitles }
                }
                TVActionButton(title: fillsViewport ? "Fit Video" : "Fill Screen",
                               icon: fillsViewport ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                               action: toggleFill)
            }
            .focusSection()
        }
        .padding(22)
        .foregroundStyle(.white)
        .background(.black.opacity(0.82), in: .rect(cornerRadius: 24))
        .accessibilityIdentifier("tv.playback.controls")
    }

    private func tvTracks(_ menu: TVTrackMenu) -> some View {
        let tracks = menu == .audio ? audioTracks : [SubtitleTrack(id: -1, name: "Off")] + subtitles
        let selected = menu == .audio ? selectedAudio : selectedSubtitle
        return VStack(alignment: .leading, spacing: 16) {
            Text(menu.rawValue).font(.title.bold())
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(tracks) { track in
                        TVRailButton(title: track.name, icon: menu == .audio ? "waveform" : "captions.bubble",
                                     selected: selected == track.id) {
                            if menu == .audio { selectAudioManually(track.id) }
                            else {
                                player.currentVideoSubTitleIndex = track.id
                                selectedSubtitle = track.id
                            }
                        }
                    }
                }
                .padding(8)
            }
            .frame(height: min(CGFloat(tracks.count * 70 + 16), 450))
            .focusSection()
            TVActionButton(title: "Done", icon: "checkmark") { trackMenu = nil }
        }
        .frame(width: 650)
        .padding(30)
        .onExitCommand { trackMenu = nil }
    }

    private func showTVControls() {
        guard trackMenu == nil else { return }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        if tvControlsVisible { controlsDeadline = deadline }
        else { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { controlsDeadline = deadline } }
    }

    private func hideTVControls() {
        guard trackMenu == nil else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { controlsDeadline = nil }
    }
    #endif

    #if !os(tvOS)
    private var controls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Button("Back 10 seconds", systemImage: "gobackward.10") { seek(current - 10) }
                    .labelStyle(.iconOnly).disabled(!seekable)
                Button(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill", action: toggle)
                    .labelStyle(.iconOnly).disabled(!ready)
                Button("Forward 10 seconds", systemImage: "goforward.10") { seek(current + 10) }
                    .labelStyle(.iconOnly).disabled(!seekable)
                Text(time(current)).monospacedDigit()
                Slider(value: Binding(get: { scrubbing ? scrubPosition : min(current, max(duration, 1)) },
                                      set: { scrubPosition = $0; if !scrubbing { seek($0) } }),
                       in: 0...max(duration, 1)) { Text("Playback position") }
                onEditingChanged: { editing in
                    if editing { scrubPosition = current }
                    else { seek(scrubPosition) }
                    scrubbing = editing
                }.disabled(!seekable || duration <= 0)
                Text(time(duration)).monospacedDigit()
                Button(fillsViewport ? "Fit Video" : "Fill Screen",
                       systemImage: fillsViewport ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                    toggleFill()
                }
                .labelStyle(.iconOnly)
                .help(fillsViewport ? "Fit Video" : "Fill Screen")
            }
            .font(.callout)
            .padding(.horizontal, 16).padding(.bottom, 10)
            HStack {
                if audioTracks.count > 1 {
                    Picker("Audio", selection: Binding(get: { selectedAudio }, set: {
                        selectAudioManually($0)
                    })) {
                        ForEach(audioTracks) { Text($0.name).tag($0.id) }
                    }
                }
                if !subtitles.isEmpty {
                    Picker("Subtitles", selection: Binding(
                        get: { selectedSubtitle },
                        set: { player.currentVideoSubTitleIndex = $0; selectedSubtitle = $0 }
                    )) {
                        Text("Off").tag(Int32(-1))
                        ForEach(subtitles) { Text($0.name).tag($0.id) }
                    }
                }
                if let fallback { Button("Use Compatibility Mode") { fallback(current) } }
            }
            .font(.callout).padding(.horizontal, 16).padding(.bottom, 8)
        }
    }
    #endif

    private func toggleFill() {
        let fill = !fillsViewport
        #if os(macOS)
        if isFullscreen { fullscreenFill = fill }
        else { inlineFill = fill }
        #else
        inlineFill = fill
        #endif
        framing.setFill(fill, player: player)
    }

    @ViewBuilder private var drawable: some View {
        #if os(macOS)
        if let presentation {
            MacVideoSurface<MacVLCViewport>(presentation: presentation, make: {
                let view = MacVLCViewport()
                view.onResize = { size in framing.resize(to: size, player: player) }
                player.drawable = view
                return view
            }, release: { view in
                if player.drawable as? NSView === view { player.drawable = nil }
            }, togglePlayback: toggle, fullscreenChanged: { fullscreen in
                isFullscreen = fullscreen
                framing.setFill(fullscreen ? fullscreenFill : inlineFill, player: player)
            },
               fullscreenControls: AnyView(controls.padding(.top, 12).environment(\.colorScheme, .dark)),
               playing: playing, scrubbing: scrubbing)
        }
        #else
        VideoDrawable(player: player, framing: framing)
        #endif
    }

    private func play() async {
        if url.isFileURL && !FileManager.default.isReadableFile(atPath: url.path) {
            reportFailure(resume: nil)
            return
        }
        player.media = makeMedia()
        player.play()
        let start = ContinuousClock.now
        var lastReport = start
        var awaitingSeek = startAt >= 5
        var startedVideo = false
        while !Task.isCancelled {
            let elapsed = Double(player.time.value?.intValue ?? 0) / 1_000
            playing = player.isPlaying
            if playing || (elapsed > 0 && player.hasVideoOut) { ready = true }
            if player.hasVideoOut && (playing || elapsed > 0) { startedVideo = true }
            switch player.state {
            case .playing, .paused: ready = true
            case .ended:
                if !startedVideo && current < 1 {
                    reportFailure(resume: nil)
                    return
                }
                if !ended { progress(current, true) }
                ended = true
            case .error:
                reportFailure(resume: startedVideo && !awaitingSeek ? max(current, elapsed) : nil)
                return
            case .stopped where !ended && ContinuousClock.now - start > .seconds(2):
                // VLC can settle in Stopped without reporting Error for an unavailable input.
                reportFailure(resume: startedVideo && !awaitingSeek ? max(current, elapsed) : nil)
                return
            default: break
            }
            if elapsed > 0 || (!ended && ready) { current = max(0, elapsed) }
            let length = Double(player.media?.length.value?.intValue ?? 0) / 1_000
            if length > 0 { duration = length }
            seekable = player.isSeekable
            if ready && !ended { updateSubtitles(); updateAudio() }
            if awaitingSeek, ready, seekable, duration > 0 {
                awaitingSeek = false
                if startAt < duration { seek(startAt) }
            }
            if ready, !awaitingSeek, !ended, ContinuousClock.now - lastReport >= .seconds(5) {
                lastReport = ContinuousClock.now
                progress(current, false)
            }
            if !startedVideo && ContinuousClock.now - start > .seconds(30) {
                reportFailure(resume: nil)
                return
            }
            do { try await Task.sleep(for: .milliseconds(250)) }
            catch { return }
        }
    }

    private func reportFailure(resume: Double?) {
        guard !Task.isCancelled else { return }
        if let fallback { fallback(resume ?? current) }
        else { onFailure?(resume) }
    }

    private func toggle() {
        guard ready else { return }
        if playing { player.pause() }
        else {
            if ended {
                player.media = makeMedia()
                ended = false
                current = 0
                subtitleDefaultApplied = false
                subtitleCount = -1
                audioSelectionIsFinal = false
            }
            player.play()
        }
    }

    private func makeMedia() -> VLCMedia {
        let media = VLCMedia(url: url)
        if let httpReferer, ["https", "http"].contains(httpReferer.scheme) {
            media.addOption(":http-referrer=" + httpReferer.absoluteString)
        }
        if preferredAudioLanguage != .all {
            media.addOption(":audio-language=" + preferredAudioLanguage.rawValue)
        }
        return media
    }
    private func updateAudio() {
        let ids = player.audioTrackIndexes as? [NSNumber] ?? []
        let names = player.audioTrackNames as? [String] ?? []
        let tracks: [SubtitleTrack] = ids.enumerated().compactMap { index, id in
            guard id.int32Value >= 0 else { return nil }
            return SubtitleTrack(id: id.int32Value, name: names.indices.contains(index) ? names[index] : "Audio \(index + 1)")
        }
        if tracks != audioTracks { audioTracks = tracks }
        applyPreferredAudio()
        let current = player.currentAudioTrackIndex
        if current != selectedAudio { selectedAudio = current }
    }

    private func applyPreferredAudio() {
        guard !audioSelectionIsFinal, preferredAudioLanguage != .all, audioTracks.count > 1 else { return }

        var languageTags: [Int32: String] = [:]
        for metadata in player.media?.tracksInformation as? [[String: Any]] ?? [] {
            guard metadata[VLCMediaTracksInformationType] as? String == VLCMediaTracksInformationTypeAudio,
                  let id = metadata[VLCMediaTracksInformationId] as? NSNumber,
                  let language = metadata[VLCMediaTracksInformationLanguage] as? String else { continue }
            languageTags[id.int32Value] = language
        }
        let matches = audioTracks.filter {
            preferredAudioLanguage.matchesAudioTrack(languageTag: languageTags[$0.id], name: $0.name)
        }
        let currentTrack = player.currentAudioTrackIndex
        if matches.contains(where: { $0.id == currentTrack }) {
            audioSelectionIsFinal = true
        } else if let match = matches.first {
            player.currentAudioTrackIndex = match.id
        }
        // Streaming inputs can expose additional tracks after playback starts.
        // Keep checking until VLC confirms a match or the viewer chooses a track.
    }

    private func selectAudioManually(_ track: Int32) {
        audioSelectionIsFinal = true
        player.currentAudioTrackIndex = track
        selectedAudio = player.currentAudioTrackIndex
    }

    private func updateSubtitles() {
        let count = Int(player.numberOfSubtitlesTracks)
        if count != subtitleCount {
            subtitleCount = count
            let ids = player.videoSubTitlesIndexes as? [NSNumber] ?? []
            let names = player.videoSubTitlesNames as? [String] ?? []
            subtitles = ids.enumerated().compactMap { index, number in
                guard number.int32Value >= 0 else { return nil }
                let name = names.indices.contains(index) ? names[index] : "Track \(index + 1)"
                return SubtitleTrack(id: number.int32Value, name: name)
            }
        }
        if !subtitleDefaultApplied, !subtitles.isEmpty {
            if subtitleMode == .off { player.currentVideoSubTitleIndex = -1 }
            subtitleDefaultApplied = true
        }
        let track = player.currentVideoSubTitleIndex
        selectedSubtitle = subtitles.contains { $0.id == track } ? track : -1
    }

    private func seek(_ seconds: Double) {
        guard seekable else { return }
        current = min(max(0, seconds), max(duration, 0))
        player.time = VLCTime(int: Int32(clamping: Int(current * 1_000)))
    }

    private func time(_ seconds: Double) -> String {
        let total = Int(max(seconds, 0))
        if total >= 3_600 { return String(format: "%d:%02d:%02d", total / 3_600, (total / 60) % 60, total % 60) }
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Give VLC the viewport's aspect ratio as a crop. Its automatic scaling then fills the view
/// without stretching the picture or changing the video drawable.
@MainActor
private final class VideoFraming {
    private var viewport = CGSize.zero
    private var fill = false
    private var appliedRatio: Int?

    func resize(to size: CGSize, player: VLCMediaPlayer) {
        viewport = size
        apply(to: player)
    }

    func setFill(_ fill: Bool, player: VLCMediaPlayer) {
        self.fill = fill
        apply(to: player)
    }

    private func apply(to player: VLCMediaPlayer) {
        let aspect = viewport.width / viewport.height
        let ratio = fill && aspect.isFinite && (0.001...1000).contains(aspect)
            ? Int((aspect * 1000).rounded()) : nil
        guard ratio != appliedRatio else { return }
        appliedRatio = ratio
        if let ratio {
            "\(ratio):1000".withCString { player.videoCropGeometry = UnsafeMutablePointer(mutating: $0) }
        } else {
            player.videoCropGeometry = nil
        }
    }
}

#if os(macOS)
extension EnvironmentValues {
    @Entry var macVideoPresentation: MacVideoPresentation?
}

private final class MacVLCViewport: VLCVideoView {
    var onResize: ((CGSize) -> Void)?

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        onResize?(newSize)
    }
}
#else
private struct VideoDrawable: UIViewRepresentable {
    let player: VLCMediaPlayer
    let framing: VideoFraming

    final class Viewport: UIView {
        var onResize: ((CGSize) -> Void)?
        override func layoutSubviews() {
            super.layoutSubviews()
            onResize?(bounds.size)
        }
    }

    func makeUIView(context: Context) -> Viewport {
        let view = Viewport()
        view.backgroundColor = .black
        view.onResize = { size in framing.resize(to: size, player: player) }
        player.drawable = view
        return view
    }

    func updateUIView(_ view: Viewport, context: Context) {}

    func makeCoordinator() -> VLCMediaPlayer { player }

    static func dismantleUIView(_ view: Viewport, coordinator: VLCMediaPlayer) {
        if coordinator.drawable as? UIView === view { coordinator.drawable = nil }
    }
}
#endif
