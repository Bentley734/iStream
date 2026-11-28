#if os(tvOS)
import AVKit
import Combine
import SwiftUI

/// Uses Apple's video output for the formats AVFoundation supports. Sources that
/// need an HTTP referer go to VLC, since AVPlayer has no public referer API.
struct AppleTVPlayer: View {
    let source: Stream
    let title: String
    let startAt: Double
    let audioLanguage: AudioLanguage
    let progress: (Double, Bool) -> Void
    let fallback: (Double?) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var session = Session()

    static func supports(_ stream: Stream) -> Bool {
        guard stream.referer == nil else { return false }
        let url = stream.url
        let format = (stream.fileExtension ?? url.pathExtension).lowercased()
        let fileFormats = ["mp4", "m4v", "mov"]
        if url.isFileURL { return fileFormats.contains(format) }
        return ["https", "http"].contains(url.scheme ?? "") && (format == "m3u8" || fileFormats.contains(format))
    }

    var body: some View {
        Surface(session: session, close: { dismiss() })
            .ignoresSafeArea()
            .task { await play() }
            .task {
                do { try await Task.sleep(for: .seconds(30)) }
                catch { return }
                if !session.started { fallBack() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime).receive(on: DispatchQueue.main)) { notification in
                guard let item = notification.object as? AVPlayerItem, item === session.player.currentItem, !session.failed else { return }
                session.completed = true
                progress(position ?? 0, true)
            }
            .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime).receive(on: DispatchQueue.main)) { notification in
                if let item = notification.object as? AVPlayerItem, item === session.player.currentItem { fallBack() }
            }
            .onDisappear {
                if session.started, !session.failed, !session.completed, let position { progress(position, false) }
                session.player.pause()
                session.player.replaceCurrentItem(with: nil)
            }
    }

    private var position: Double? {
        let seconds = session.player.currentTime().seconds
        return seconds.isFinite && seconds >= 0 ? seconds : nil
    }

    private func play() async {
        let player = session.player
        let asset = AVURLAsset(url: source.url)
        let item = AVPlayerItem(asset: asset)
        let titleItem = AVMutableMetadataItem()
        titleItem.identifier = .commonIdentifierTitle
        titleItem.value = title as NSString
        item.externalMetadata = [titleItem]
        player.replaceCurrentItem(with: item)

        while !Task.isCancelled && !session.failed && item.status == .unknown {
            do { try await Task.sleep(for: .milliseconds(200)) }
            catch { return }
        }
        guard !Task.isCancelled, !session.failed else { return }
        guard item.status == .readyToPlay else { fallBack(); return }

        await selectInitialTracks(item, asset: asset)
        guard !Task.isCancelled, !session.failed else { return }
        if startAt >= 5, item.duration.seconds.isFinite, startAt < item.duration.seconds {
            await player.seek(to: CMTime(seconds: startAt, preferredTimescale: 600))
        }
        guard !Task.isCancelled, !session.failed else { return }
        let initialPosition = position ?? 0
        player.play()

        var lastReport = ContinuousClock.now
        var lastPosition = initialPosition
        var bufferingSince: ContinuousClock.Instant?
        while !Task.isCancelled && !session.failed {
            if item.status == .failed { fallBack(); return }
            if player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
                if let bufferingSince, ContinuousClock.now - bufferingSince >= .seconds(30) {
                    fallBack()
                    return
                }
                if bufferingSince == nil { bufferingSince = .now }
            } else {
                bufferingSince = nil
            }
            if let position {
                if !session.started, abs(position - initialPosition) > 0.25, session.controller?.isReadyForDisplay == true {
                    session.started = true
                }
                if session.started, !session.completed, abs(position - lastPosition) >= 1,
                   ContinuousClock.now - lastReport >= .seconds(5) {
                    lastReport = .now
                    lastPosition = position
                    progress(position, false)
                }
            }
            do { try await Task.sleep(for: .milliseconds(500)) }
            catch { return }
        }
    }

    private func selectInitialTracks(_ item: AVPlayerItem, asset: AVURLAsset) async {
        let audio = try? await asset.loadMediaSelectionGroup(for: .audible)
        let captions = try? await asset.loadMediaSelectionGroup(for: .legible)
        guard !Task.isCancelled, !session.failed else { return }

        func matches(_ option: AVMediaSelectionOption, language: AudioLanguage) -> Bool {
            language.matchesAudioTrack(languageTag: option.extendedLanguageTag, name: option.displayName)
        }

        var spoken: AudioLanguage?
        if let audio {
            if audioLanguage != .all,
               let choice = audio.options.first(where: { matches($0, language: audioLanguage) }) {
                item.select(choice, in: audio)
            }
            if let current = item.currentMediaSelection.selectedMediaOption(in: audio) ?? audio.defaultOption ?? audio.options.first {
                spoken = AudioLanguage.allCases.first { matches(current, language: $0) }
            }
        }

        guard let captions else { return }
        let preferred: AudioLanguage = audioLanguage == .all ? .en : audioLanguage
        if spoken == nil, (audio?.options.count ?? 0) <= 1 {
            let tagged = Set(source.audioLanguages.compactMap(AudioLanguage.init(rawValue:)).filter { $0 != .all })
            if tagged.count == 1 { spoken = tagged.first }
        }
        let translated = spoken != nil && spoken != preferred
            ? captions.options.first { matches($0, language: preferred) } : nil
        item.select(translated, in: captions)
    }

    private func fallBack() {
        guard !session.failed, !session.completed else { return }
        session.failed = true
        session.player.pause()
        fallback(session.started ? position : nil)
    }

    @MainActor
    private final class Session: ObservableObject {
        let player = AVPlayer()
        weak var controller: AVPlayerViewController?
        var started = false
        var completed = false
        var failed = false

        init() {
            player.appliesMediaSelectionCriteriaAutomatically = false
            player.automaticallyWaitsToMinimizeStalling = true
        }
    }

    private struct Surface: UIViewControllerRepresentable {
        let session: Session
        let close: () -> Void

        func makeUIViewController(context: Context) -> AVPlayerViewController {
            let controller = AVPlayerViewController()
            controller.delegate = context.coordinator
            controller.appliesPreferredDisplayCriteriaAutomatically = true
            controller.player = session.player
            session.controller = controller
            context.coordinator.installControls(on: controller)
            return controller
        }

        func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
            context.coordinator.close = close
        }

        func makeCoordinator() -> Coordinator { Coordinator(close: close) }

        static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: Coordinator) {
            controller.player = nil
            controller.delegate = nil
        }

        @MainActor
        final class Coordinator: NSObject, AVPlayerViewControllerDelegate {
            var close: () -> Void

            init(close: @escaping () -> Void) { self.close = close }

            func playerViewControllerShouldDismiss(_ playerViewController: AVPlayerViewController) -> Bool {
                close()
                return false
            }

            func installControls(on controller: AVPlayerViewController) {
                let fill = controller.videoGravity == .resizeAspectFill
                let resize = UIAction(title: fill ? "Fit Video" : "Fill Screen",
                                      image: UIImage(systemName: fill ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")) { [weak self, weak controller] _ in
                    guard let controller else { return }
                    controller.videoGravity = fill ? .resizeAspect : .resizeAspectFill
                    self?.installControls(on: controller)
                }
                let dismiss = UIAction(title: "Close", image: UIImage(systemName: "xmark")) { [weak self] _ in self?.close() }
                controller.transportBarCustomMenuItems = [resize, dismiss]
            }
        }
    }
}
#endif
