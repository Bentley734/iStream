import Combine
import MobileVLCKit
import SwiftUI
import UIKit

struct LegacyPlayback: Identifiable {
    let id = UUID()
    let media: Media
    let episode: Episode?
    let streams: [Stream]
}

struct LegacyPlayer: View {
    let playback: LegacyPlayback
    let onClose: () -> Void
    @EnvironmentObject private var library: LibraryStore
    @AppStorage("iStreamAudioLanguage") private var language = AudioLanguage.all
    @StateObject private var player = LegacyPlaybackState()
    @State private var lastActivity = ProcessInfo.processInfo.systemUptime
    @State private var trackMenu: TrackMenu?
    @GestureState private var touchingSlider = false
    private let ticks = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()

    private enum TrackMenu: String, Identifiable {
        case audio = "Audio tracks", subtitles = "Subtitles"
        var id: Self { self }
    }

    var body: some View {
        ZStack {
            Color.black.edgesIgnoringSafeArea(.all)
            LegacyVideoSurface(player: player.engine, fill: player.fill).edgesIgnoringSafeArea(.all)
                .allowsHitTesting(false)
            if player.ready && !player.failed {
                Button(action: toggleControls) {
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PlainButtonStyle())
                .accessibilityLabel("Show playback controls")
                .accessibilityHidden(player.controls)
                .edgesIgnoringSafeArea(.all)
            }
            if player.controls || player.failed || !player.ready {
                VStack(spacing: 12) {
                    header
                    Spacer()
                    if player.failed {
                        LegacyEmpty(title: "Playback unavailable", message: "Try again or choose another stream.", symbol: "exclamationmark.triangle")
                        Button("Retry") { player.retry() }.padding(.bottom)
                    } else if !player.ready { ProgressView("Opening video…") }
                    else { transport }
                    Spacer()
                    if player.ready && !player.failed { footer }
                }
                .padding(16)
                .background(LinearGradient(gradient: Gradient(colors: [.black.opacity(0.75), .clear, .black.opacity(0.83)]),
                                           startPoint: .top, endPoint: .bottom)
                    .edgesIgnoringSafeArea(.all)
                    .allowsHitTesting(false))
                .allowsHitTesting(trackMenu == nil)
                .accessibilityHidden(trackMenu != nil)
            }
            if let trackMenu {
                Color.black.opacity(0.55).edgesIgnoringSafeArea(.all)
                    .onTapGesture(perform: closeTrackMenu)
                    .accessibilityHidden(true)
                trackChoices(trackMenu)
            }
        }
        .foregroundColor(.white)
        .accentColor(LegacyTheme.accent)
        .onAppear {
            let record = library.record(playback.media, episode: playback.episode)
            player.open(playback.streams, preference: language, resume: record?.completed == false ? record?.seconds ?? 0 : 0)
        }
        .onDisappear { persist(); player.engine.stop(); player.engine.media = nil }
        .onChange(of: player.ready) { _ in recordActivity() }
        .onChange(of: trackMenu) { _ in recordActivity() }
        .onReceive(NotificationCenter.default.publisher(for: UIAccessibility.voiceOverStatusDidChangeNotification)) { _ in recordActivity() }
        .onReceive(ticks) { _ in
            if let completed = player.tick(preference: language) {
                library.update(playback.media, episode: playback.episode, seconds: player.time, completed: completed)
            }
            if player.controls, player.ready, !player.failed, !player.ended, !player.scrubbing, !touchingSlider,
               trackMenu == nil, !UIAccessibility.isVoiceOverRunning, ProcessInfo.processInfo.systemUptime - lastActivity >= 3 {
                player.controls = false
            }
        }
    }

    private func recordActivity() {
        lastActivity = ProcessInfo.processInfo.systemUptime
    }

    private func toggleControls() {
        recordActivity()
        player.controls.toggle()
    }

    private func trackChoices(_ menu: TrackMenu) -> some View {
        let tracks = menu == .audio ? player.audio : [PlaybackTrack(id: -1, name: "Off")] + player.subtitles
        let selected = menu == .audio ? player.engine.currentAudioTrackIndex : player.engine.currentVideoSubTitleIndex

        return VStack(alignment: .leading, spacing: 12) {
            Text(menu.rawValue).font(.headline).accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(tracks) { track in
                        Button {
                            if menu == .audio { player.selectAudio(track.id) }
                            else { player.selectSubtitle(track.id) }
                            closeTrackMenu()
                        } label: {
                            HStack {
                                Text(track.name)
                                Spacer()
                                if selected == track.id { Image(systemName: "checkmark").foregroundColor(LegacyTheme.accent) }
                            }
                            .padding(10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PlainButtonStyle())
                        .accessibilityAddTraits(selected == track.id ? .isSelected : [])
                    }
                }
            }
            .frame(height: min(CGFloat(tracks.count) * 48, 240))
            Button("Done", action: closeTrackMenu)
        }
        .padding(20)
        .background(LegacyTheme.panel)
        .cornerRadius(18)
        .frame(maxWidth: 400)
        .padding(24)
    }

    private func closeTrackMenu() {
        trackMenu = nil
        recordActivity()
    }

    private var header: some View {
        HStack {
            Button(action: onClose) { LegacyIcon(symbol: "xmark") }
                .accessibilityLabel("Close playback")
            VStack(alignment: .leading) {
                Text(playback.media.title).font(.headline).lineLimit(2)
                if let stream = player.active { Text(stream.name).font(.caption).foregroundColor(LegacyTheme.muted) }
            }
            Spacer()
            if player.ready && !player.failed {
                Button(action: toggleControls) { LegacyIcon(symbol: "chevron.up") }
                    .accessibilityLabel("Hide controls")
            }
        }
        .buttonStyle(PlainButtonStyle())
    }

    private var transport: some View {
        HStack(spacing: 30) {
            Button(action: { recordActivity(); player.seek(player.time - 10) }) { Image(systemName: "gobackward.10") }
                .accessibilityLabel("Back ten seconds")
            Button(action: { recordActivity(); player.toggle() }) { Image(systemName: player.playing ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 58)) }
                .accessibilityLabel(player.playing ? "Pause" : "Play")
            Button(action: { recordActivity(); player.seek(player.time + 10) }) { Image(systemName: "goforward.10") }
                .accessibilityLabel("Forward ten seconds")
        }.font(.system(size: 26)).buttonStyle(PlainButtonStyle())
    }

    private var footer: some View {
        VStack(spacing: 7) {
            Slider(value: Binding(get: { player.scrubbing ? player.scrub : player.time }, set: {
                player.scrub = $0
                recordActivity()
            }), in: 0...max(1, player.length), onEditingChanged: { editing in
                recordActivity()
                if editing { player.scrub = player.time }
                player.scrubbing = editing
                if !editing { player.seek(player.scrub) }
            })
            .simultaneousGesture(DragGesture(minimumDistance: 0).updating($touchingSlider) { _, touched, _ in
                touched = true
            })
            .onChange(of: touchingSlider) { _ in recordActivity() }
            .disabled(!player.engine.isSeekable)
            .accessibilityLabel("Playback position")
            HStack {
                Text(clock(player.time)).font(.system(.caption, design: .monospaced))
                Spacer()
                Text(clock(player.length)).font(.system(.caption, design: .monospaced))
            }.font(.caption)
            HStack(spacing: 12) {
                Button(action: { trackMenu = .audio }) { LegacyIcon(symbol: "waveform") }
                    .accessibilityLabel("Audio tracks")
                    .disabled(player.audio.isEmpty)
                Button(action: { trackMenu = .subtitles }) { LegacyIcon(symbol: "captions.bubble") }
                    .accessibilityLabel("Subtitles")
                    .disabled(player.subtitles.isEmpty)
                Spacer()
                Button(action: { recordActivity(); player.fill.toggle() }) {
                    LegacyIcon(symbol: player.fill ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                }.accessibilityLabel(player.fill ? "Fit video" : "Fill screen")
            }.buttonStyle(PlainButtonStyle())
        }
    }

    private func clock(_ value: Double) -> String {
        let whole = Int(max(0, value))
        return whole >= 3600 ? String(format: "%d:%02d:%02d", whole / 3600, whole / 60 % 60, whole % 60)
            : String(format: "%d:%02d", whole / 60, whole % 60)
    }

    private func persist() {
        if player.ready {
            library.update(playback.media, episode: playback.episode, seconds: player.time, completed: player.ended)
        }
    }
}

@MainActor
final class LegacyPlaybackState: ObservableObject {
    let engine = VLCMediaPlayer(options: ["--quiet", "--no-interact", "--no-video-title-show"])
    @Published var controls = true
    @Published var playing = false
    @Published var ready = false
    @Published var failed = false
    @Published var ended = false
    @Published var time = 0.0
    @Published var length = 0.0
    @Published var fill = false
    @Published var audio: [PlaybackTrack] = []
    @Published var subtitles: [PlaybackTrack] = []
    @Published var active: Stream?
    var scrub = 0.0
    var scrubbing = false
    private var streams: [Stream] = []
    private var index = 0
    private var resume = 0.0
    private var preference = AudioLanguage.all
    private var audioChosen = false
    private var subtitleChosen = false
    private var started = Date()
    private var lastRecorded = Date()

    func open(_ streams: [Stream], preference: AudioLanguage, resume: Double) {
        self.streams = streams; self.preference = preference; self.resume = resume
        retry()
    }

    func retry() { index = 0; start() }

    private func start() {
        guard streams.indices.contains(index) else { failed = true; return }
        engine.stop()
        let stream = streams[index]
        active = stream
        let media = VLCMedia(url: stream.url)
        if let referer = stream.referer { media.addOption(":http-referrer=" + referer.absoluteString) }
        if preference != .all { media.addOption(":audio-language=" + preference.rawValue) }
        engine.media = media
        audio = []; subtitles = []; playing = false; ready = false; failed = false; ended = false
        time = 0; length = 0; audioChosen = false; subtitleChosen = false
        started = Date(); lastRecorded = started
        engine.play()
    }

    func tick(preference: AudioLanguage) -> Bool? {
        guard active != nil, !failed, !ended else { return nil }
        playing = engine.isPlaying
        if engine.hasVideoOut && playing { ready = true }
        if engine.state == .error || (engine.state == .stopped && Date().timeIntervalSince(started) > 2)
            || (!ready && Date().timeIntervalSince(started) > 30) {
            if ready && time >= 5 { resume = time }
            index += 1
            start()
            return nil
        }
        if engine.state == .ended {
            if !ready { index += 1; start(); return nil }
            ended = true; controls = true; return true
        }
        guard ready else { return nil }
        time = max(0, Double(engine.time.value?.intValue ?? 0) / 1000)
        length = max(0, Double(engine.media?.length.value?.intValue ?? 0) / 1000)
        if resume >= 5, engine.isSeekable, length > 0 {
            let position = resume
            resume = 0
            if position < length { seek(position) }
        }
        updateTracks(preference)
        if resume < 5 && Date().timeIntervalSince(lastRecorded) >= 5 {
            lastRecorded = Date()
            return false
        }
        return nil
    }

    private func updateTracks(_ preferred: AudioLanguage) {
        let visibleAudio = engine.playbackTracks(audio: true)
        let visibleSubtitles = engine.playbackTracks(audio: false)
        if audio != visibleAudio { audio = visibleAudio }
        if subtitles != visibleSubtitles { subtitles = visibleSubtitles }
        if !audioChosen, preferred != .all,
           let track = audio.first(where: { $0.knownLanguage == preferred }), engine.currentAudioTrackIndex != track.id {
            engine.currentAudioTrackIndex = track.id
        }
        if !subtitleChosen {
            let desired = PlaybackSubtitles.automatic(preference: preferred,
                audio: audio.first { $0.id == engine.currentAudioTrackIndex }, audioCount: audio.count,
                sourceLanguages: active?.audioLanguages ?? [], subtitles: subtitles)
            if engine.currentVideoSubTitleIndex != desired { engine.currentVideoSubTitleIndex = desired }
        }
    }

    func selectAudio(_ id: Int32) { audioChosen = true; engine.currentAudioTrackIndex = id }
    func selectSubtitle(_ id: Int32) { subtitleChosen = true; engine.currentVideoSubTitleIndex = id }

    func seek(_ value: Double) {
        guard engine.isSeekable else { return }
        time = min(max(0, value), length)
        engine.time = VLCTime(int: Int32(clamping: Int(time * 1000)))
    }

    func toggle() {
        if ended { resume = 0; start() }
        else if playing { engine.pause() }
        else { engine.play() }
    }
}

private struct LegacyVideoSurface: UIViewRepresentable {
    let player: VLCMediaPlayer
    let fill: Bool

    final class Surface: UIView {
        weak var player: VLCMediaPlayer?
        var fill = false
        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.width > 0, bounds.height > 0 else { return }
            if fill {
                "\(Int(bounds.width)):\(Int(bounds.height))".withCString {
                    player?.videoCropGeometry = UnsafeMutablePointer(mutating: $0)
                }
            } else { player?.videoCropGeometry = nil }
            player?.scaleFactor = 0
        }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.backgroundColor = .black
        view.player = player
        player.drawable = view
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        if view.fill != fill { view.fill = fill; view.setNeedsLayout() }
    }

    func makeCoordinator() -> VLCMediaPlayer { player }

    static func dismantleUIView(_ view: Surface, coordinator: VLCMediaPlayer) {
        if coordinator.drawable as? UIView === view { coordinator.drawable = nil }
    }
}
