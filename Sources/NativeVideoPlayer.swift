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
    var sourceAudioLanguages: [String] = []

    #if os(tvOS)
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @FocusState private var tvFocus: TVFocus?
    @State private var tvControlsVisible = false
    @State private var trackMenu: TVTrackMenu?
    @State private var lastTrackMenu: TVTrackMenu?

    private enum TVFocus: Hashable { case reveal, play, close, audio, subtitles, track(Int32), done }

    private struct PlaybackRevealStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { configuration.label }
    }

    private enum TVTrackMenu: String {
        case audio = "Audio", subtitles = "Subtitles"
        var control: TVFocus { self == .audio ? .audio : .subtitles }
    }
    #endif

    #if os(iOS)
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @State private var phoneControlsVisible = true
    @State private var phoneTrackMenu: PhoneTrackMenu?
    @GestureState private var touchingSlider = false

    private enum PhoneTrackMenu: String {
        case audio = "Audio", subtitles = "Subtitles"
    }

    private var phoneControlsCanHide: Bool {
        phoneControlsVisible && ready && !ended && !scrubbing && !touchingSlider &&
            phoneTrackMenu == nil && !voiceOverEnabled
    }
    #endif

    #if os(macOS)
    @Environment(\.macVideoPresentation) private var presentation
    @State private var isFullscreen = false
    @State private var fullscreenFill = true
    #endif
    @StateObject private var session = PlaybackSession()
    private var player: VLCMediaPlayer { session.player }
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
    @State private var subtitles: [PlaybackTrack] = []
    @State private var selectedSubtitle: Int32 = -1
    @State private var subtitleChosenManually = false
    @State private var audioTracks: [PlaybackTrack] = []
    @State private var selectedAudio: Int32 = -1
    @State private var audioSelectionIsFinal = false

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
                if ready { progress(session.position, ended) }
                player.stop()
                player.media = nil
            }
    }

    @ViewBuilder private var playerLayout: some View {
        #if os(tvOS)
        tvPlayer
        #elseif os(iOS)
        phonePlayer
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

            if let trackMenu {
                tvTracks(trackMenu)
                    .padding(.trailing, 32)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            } else if tvControlsVisible {
                tvControls
                    .padding(20)
                    .transition(.opacity)
                    .task {
                        tvFocus = lastTrackMenu?.control ?? (ready ? .play : .close)
                    }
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
        .task(id: tvControlsVisible && trackMenu == nil && !voiceOverEnabled) {
            guard tvControlsVisible, trackMenu == nil, !voiceOverEnabled else { return }
            while !Task.isCancelled {
                let deadline = session.lastRemoteActivity.advanced(by: .seconds(5))
                if deadline <= .now {
                    hideTVControls()
                    return
                }
                do { try await ContinuousClock().sleep(until: deadline) }
                catch { return }
            }
        }
        .onPlayPauseCommand {
            toggle()
            showTVControls()
        }
        .onExitCommand {
            if trackMenu != nil { closeTVTrackMenu() }
            else if tvControlsVisible { hideTVControls() }
            else { dismiss() }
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
                TVActionButton(title: "Back 10s", icon: "gobackward.10") { seek(session.position - 10) }
                    .disabled(!seekable)
                TVActionButton(title: playing ? "Pause" : "Play", icon: playing ? "pause.fill" : "play.fill",
                               action: toggle)
                    .focused($tvFocus, equals: .play)
                    .disabled(!ready)
                TVActionButton(title: "Forward 10s", icon: "goforward.10") { seek(session.position + 10) }
                    .disabled(!seekable)
                Spacer(minLength: 12)
                if audioTracks.count > 1 {
                    TVActionButton(title: "Audio", icon: "waveform") { showTVTrackMenu(.audio) }
                        .focused($tvFocus, equals: .audio)
                }
                if !subtitles.isEmpty {
                    TVActionButton(title: "Subtitles", icon: "captions.bubble") { showTVTrackMenu(.subtitles) }
                        .focused($tvFocus, equals: .subtitles)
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
        let tracks = menu == .audio ? audioTracks : [PlaybackTrack(id: -1, name: "Off")] + subtitles
        let selected = menu == .audio ? selectedAudio : selectedSubtitle
        return VStack(alignment: .leading, spacing: 16) {
            Text(menu.rawValue).font(.title.bold())
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(tracks) { track in
                        TVRailButton(title: track.name, icon: menu == .audio ? "waveform" : "captions.bubble",
                                     selected: selected == track.id) {
                            if menu == .audio { selectAudioManually(track.id) }
                            else { selectSubtitleManually(track.id) }
                        }
                        .focused($tvFocus, equals: .track(track.id))
                        .accessibilityIdentifier("tv.playback.track.\(track.id)")
                    }
                }
                .padding(8)
            }
            .frame(height: min(CGFloat(tracks.count * 70 + 16), 450))
            .focusSection()
            TVActionButton(title: "Done", icon: "checkmark", action: closeTVTrackMenu)
                .focused($tvFocus, equals: .done)
        }
        .frame(width: 650)
        .padding(30)
        .foregroundStyle(.white)
        .background(Color(white: 0.085), in: .rect(cornerRadius: 24))
        .task(id: menu) {
            tvFocus = tracks.contains { $0.id == selected } ? .track(selected) : .done
        }
    }

    private func showTVTrackMenu(_ menu: TVTrackMenu) {
        updateAudio()
        updateSubtitles()
        trackMenu = menu
    }

    private func closeTVTrackMenu() {
        guard let menu = trackMenu else { return }
        session.lastRemoteActivity = .now
        current = session.position.rounded(.down)
        lastTrackMenu = menu
        trackMenu = nil
    }

    private func showTVControls() {
        session.lastRemoteActivity = .now
        guard trackMenu == nil, !tvControlsVisible else { return }
        current = session.position.rounded(.down)
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { tvControlsVisible = true }
        tvFocus = ready ? .play : .close
    }

    private func hideTVControls() {
        guard trackMenu == nil else { return }
        lastTrackMenu = nil
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { tvControlsVisible = false }
        tvFocus = .reveal
    }
    #endif

    #if os(iOS)
    private var phonePlayer: some View {
        ZStack {
            drawable
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            if ready {
                Button {
                    phoneControlsVisible.toggle()
                    recordControlActivity()
                } label: {
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show playback controls")
                .accessibilityHidden(phoneControlsVisible)
                .ignoresSafeArea()
            } else {
                ProgressView("Opening video…").allowsHitTesting(false)
            }

            if phoneControlsVisible || !ready {
                VStack(spacing: 0) {
                    HStack {
                        Button("Close", systemImage: "xmark") { dismiss() }
                        if let playbackTitle { Text(playbackTitle).font(.headline).lineLimit(1) }
                        Spacer()
                    }
                    .padding()
                    .background {
                        LinearGradient(colors: [.black.opacity(0.8), .clear], startPoint: .top, endPoint: .bottom)
                            .ignoresSafeArea(edges: .top)
                            .allowsHitTesting(false)
                    }
                    Spacer()
                    if ready {
                        controls
                            .background {
                                LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                                    .ignoresSafeArea(edges: .bottom)
                                    .allowsHitTesting(false)
                            }
                    }
                }
                .allowsHitTesting(phoneTrackMenu == nil)
                .accessibilityHidden(phoneTrackMenu != nil)
            }

            if let phoneTrackMenu {
                Color.black.opacity(0.55)
                    .ignoresSafeArea()
                    .onTapGesture(perform: closePhoneTrackMenu)
                    .accessibilityHidden(true)
                phoneTracks(phoneTrackMenu)
            }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .task(id: phoneControlsCanHide) {
            guard phoneControlsCanHide else { return }
            recordControlActivity()
            while !Task.isCancelled {
                let deadline = session.lastPhoneActivity.advanced(by: .seconds(3))
                if deadline <= .now {
                    phoneControlsVisible = false
                    return
                }
                do { try await ContinuousClock().sleep(until: deadline) }
                catch { return }
            }
        }
        .onChange(of: ended) { _, finished in
            if finished { phoneControlsVisible = true }
        }
    }

    private func phoneTracks(_ menu: PhoneTrackMenu) -> some View {
        let tracks = menu == .audio ? audioTracks : [PlaybackTrack(id: -1, name: "Off")] + subtitles
        let selected = menu == .audio ? selectedAudio : selectedSubtitle
        return VStack(alignment: .leading, spacing: 12) {
            Text(menu.rawValue).font(.headline).accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(tracks) { track in
                        Button {
                            if menu == .audio { selectAudioManually(track.id) }
                            else { selectSubtitleManually(track.id) }
                            closePhoneTrackMenu()
                        } label: {
                            HStack {
                                Text(track.name)
                                Spacer()
                                if selected == track.id { Image(systemName: "checkmark") }
                            }
                            .padding(10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected == track.id ? .isSelected : [])
                    }
                }
            }
            .frame(height: min(CGFloat(tracks.count) * 48, 240))
            Button("Done", action: closePhoneTrackMenu)
        }
        .padding(20)
        .background(.regularMaterial, in: .rect(cornerRadius: 18))
        .frame(maxWidth: 400)
        .padding(24)
    }

    private func closePhoneTrackMenu() {
        phoneTrackMenu = nil
        recordControlActivity()
    }
    #endif

    #if !os(tvOS)
    private var controls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                transportButton("Back 10 seconds", icon: "gobackward.10") { seek(current - 10) }
                    .disabled(!seekable)
                transportButton(playing ? "Pause" : "Play", icon: playing ? "pause.fill" : "play.fill", action: toggle)
                    .disabled(!ready)
                transportButton("Forward 10 seconds", icon: "goforward.10") { seek(current + 10) }
                    .disabled(!seekable)
                Text(time(current)).monospacedDigit()
                Slider(value: Binding(get: { scrubbing ? scrubPosition : min(current, max(duration, 1)) },
                                      set: {
                                          recordControlActivity()
                                          scrubPosition = $0
                                          if !scrubbing { seek($0) }
                                      }),
                       in: 0...max(duration, 1)) { Text("Playback position") }
                onEditingChanged: { editing in
                    recordControlActivity()
                    if editing { scrubPosition = current }
                    else { seek(scrubPosition) }
                    scrubbing = editing
                }
                #if os(iOS)
                .simultaneousGesture(DragGesture(minimumDistance: 0).updating($touchingSlider) { _, isTouching, _ in
                    isTouching = true
                })
                #endif
                .disabled(!seekable || duration <= 0)
                Text(time(duration)).monospacedDigit()
                transportButton(fillsViewport ? "Fit Video" : "Fill Screen",
                                icon: fillsViewport ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                                action: toggleFill)
                .help(fillsViewport ? "Fit Video" : "Fill Screen")
            }
            .font(.callout)
            .padding(.horizontal, 16).padding(.bottom, 10)
            HStack {
                #if os(iOS)
                if audioTracks.count > 1 {
                    Button("Audio", systemImage: "waveform") { phoneTrackMenu = .audio }
                }
                if !subtitles.isEmpty {
                    Button("Subtitles", systemImage: "captions.bubble") { phoneTrackMenu = .subtitles }
                }
                #else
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
                        set: selectSubtitleManually
                    )) {
                        Text("Off").tag(Int32(-1))
                        ForEach(subtitles) { Text($0.name).tag($0.id) }
                    }
                }
                #endif
                if let fallback { Button("Use Compatibility Mode") { fallback(current) } }
            }
            .font(.callout).padding(.horizontal, 16).padding(.bottom, 8)
        }
    }
    private func transportButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button {
            recordControlActivity()
            action()
        } label: {
            #if os(iOS)
            Label(title, systemImage: icon)
                .labelStyle(.iconOnly)
                .frame(minWidth: 34, minHeight: 44)
                .contentShape(Rectangle())
            #else
            Label(title, systemImage: icon).labelStyle(.iconOnly)
            #endif
        }
    }
    #endif

    private func recordControlActivity() {
        #if os(iOS)
        session.lastPhoneActivity = .now
        #endif
    }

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
        var lastReportedPosition = startAt
        #if os(tvOS)
        var nextTrackRefresh = start
        #endif
        var awaitingSeek = startAt >= 5
        var startedVideo = false
        while !Task.isCancelled {
            let elapsed = Double(player.time.value?.intValue ?? 0) / 1_000
            let active = player.isPlaying
            let video = player.hasVideoOut
            let state = player.state
            if playing != active { playing = active }
            if !ready && (active || (elapsed > 0 && video) || state == .playing || state == .paused) { ready = true }
            if video && (active || elapsed > 0) { startedVideo = true }
            switch state {
            case .ended:
                if !startedVideo && session.position < 1 {
                    reportFailure(resume: nil)
                    return
                }
                if !ended {
                    progress(session.position, true)
                    ended = true
                }
            case .error:
                reportFailure(resume: startedVideo && !awaitingSeek ? max(session.position, elapsed) : nil)
                return
            case .stopped where !ended && ContinuousClock.now - start > .seconds(2):
                // VLC can settle in Stopped without reporting Error for an unavailable input.
                reportFailure(resume: startedVideo && !awaitingSeek ? max(session.position, elapsed) : nil)
                return
            default: break
            }
            if elapsed > 0 || (!ended && ready) { session.position = max(0, elapsed) }
            #if os(tvOS)
            if tvControlsVisible, trackMenu == nil {
                let seconds = session.position.rounded(.down)
                if current != seconds { current = seconds }
            }
            #else
            if current != session.position { current = session.position }
            #endif
            let length = Double(player.media?.length.value?.intValue ?? 0) / 1_000
            if length > 0 && duration != length { duration = length }
            let canSeek = player.isSeekable
            if seekable != canSeek { seekable = canSeek }
            if ready && !ended {
                #if os(tvOS)
                if ContinuousClock.now >= nextTrackRefresh {
                    updateAudio()
                    updateSubtitles()
                    nextTrackRefresh = .now.advanced(by: .seconds(1))
                }
                #else
                updateAudio()
                updateSubtitles()
                #endif
            }
            if awaitingSeek, ready, seekable, duration > 0 {
                awaitingSeek = false
                if startAt < duration { seek(startAt) }
            }
            if ready, !awaitingSeek, !ended, session.position != lastReportedPosition,
               ContinuousClock.now - lastReport >= .seconds(5) {
                lastReport = .now
                lastReportedPosition = session.position
                progress(session.position, false)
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
        if let fallback { fallback(resume ?? session.position) }
        else { onFailure?(resume) }
    }

    private func toggle() {
        guard ready else { return }
        if playing { player.pause() }
        else {
            if ended {
                player.media = makeMedia()
                ended = false
                session.position = 0
                current = 0
                subtitleChosenManually = false
                audioSelectionIsFinal = false
            }
            player.play()
        }
    }

    private func makeMedia() -> VLCMedia {
        let media = VLCMedia(url: url)
        #if os(tvOS)
        if !url.isFileURL { media.addOption(":network-caching=2000") }
        #endif
        if let httpReferer, ["https", "http"].contains(httpReferer.scheme) {
            media.addOption(":http-referrer=" + httpReferer.absoluteString)
        }
        if preferredAudioLanguage != .all {
            media.addOption(":audio-language=" + preferredAudioLanguage.rawValue)
        }
        return media
    }
    private func updateAudio() {
        let tracks = player.playbackTracks(audio: true)
        if tracks != audioTracks { audioTracks = tracks }
        applyPreferredAudio()
        let current = player.currentAudioTrackIndex
        if current != selectedAudio { selectedAudio = current }
    }

    private func applyPreferredAudio() {
        guard !audioSelectionIsFinal, preferredAudioLanguage != .all, audioTracks.count > 1 else { return }

        let matches = audioTracks.filter { $0.knownLanguage == preferredAudioLanguage }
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
        if player.currentAudioTrackIndex != track { player.currentAudioTrackIndex = track }
        selectedAudio = player.currentAudioTrackIndex
    }

    private func selectSubtitleManually(_ track: Int32) {
        subtitleChosenManually = true
        if player.currentVideoSubTitleIndex != track { player.currentVideoSubTitleIndex = track }
        selectedSubtitle = track
    }

    private func updateSubtitles() {
        let tracks = player.playbackTracks(audio: false)
        if subtitles != tracks { subtitles = tracks }
        if !subtitleChosenManually {
            let audio = audioTracks.first { $0.id == selectedAudio }
            let desired = subtitleMode == .off ? -1 : PlaybackSubtitles.automatic(
                preference: preferredAudioLanguage, audio: audio, audioCount: audioTracks.count,
                sourceLanguages: sourceAudioLanguages, subtitles: subtitles)
            if player.currentVideoSubTitleIndex != desired { player.currentVideoSubTitleIndex = desired }
        }
        let track = player.currentVideoSubTitleIndex
        let selection = subtitles.contains { $0.id == track } ? track : -1
        if selectedSubtitle != selection { selectedSubtitle = selection }
    }

    private func seek(_ seconds: Double) {
        guard seekable else { return }
        session.position = min(max(0, seconds), max(duration, 0))
        current = session.position
        player.time = VLCTime(int: Int32(clamping: Int(session.position * 1_000)))
    }

    private func time(_ seconds: Double) -> String {
        let total = Int(max(seconds, 0))
        if total >= 3_600 { return String(format: "%d:%02d:%02d", total / 3_600, (total / 60) % 60, total % 60) }
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

@MainActor
private final class PlaybackSession: ObservableObject {
    let player = VLCMediaPlayer(options: ["--quiet", "--no-interact"])
    var position = 0.0

    #if os(tvOS)
    var lastRemoteActivity = ContinuousClock.now
    #elseif os(iOS)
    var lastPhoneActivity = ContinuousClock.now
    #endif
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
