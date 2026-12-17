import AVFoundation
import Observation
import OSLog

private let logger = Logger(subsystem: "Relay", category: "AttachmentVideoPlayback")

/// Owns one video bubble's looping player, so the loading indicator covers
/// both the download and AVFoundation's preparation. Actual playback (not
/// just a ready item) ends the initial loading state. A player whose videos
/// all failed goes back to the failed state, where the bubble offers a retry.
@MainActor
@Observable
final class AttachmentVideoPlayback {
    /// Every load gets a new player: once iOS's media services restart, players
    /// made before that never play again.
    private(set) var player: AVQueuePlayer?
    private(set) var isReadyForPlayback = false
    private(set) var hasFailed = false

    @ObservationIgnored private var loadingTask: Task<Void, Never>?
    /// Bumped by `stop()` so a superseded preparation can't touch the player.
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var loadedSource: String?
    @ObservationIgnored private var looper: AVPlayerLooper?
    @ObservationIgnored private var looperObservation: NSKeyValueObservation?
    @ObservationIgnored private var currentItemObservation: NSKeyValueObservation?
    @ObservationIgnored private var itemStatusObservation: NSKeyValueObservation?
    @ObservationIgnored private var playbackObservation: NSKeyValueObservation?

    func load(source: String, muted: Bool) async {
        // The preparation task outlives SwiftUI task restarts; a repeat
        // request joins it instead of dropping the request or fetching twice.
        if loadedSource == source, let loadingTask {
            await loadingTask.value
            return
        }
        if let player, !hasFailed, loadedSource == source {
            player.play()
            return
        }
        stop()
        loadedSource = source
        let generation = generation
        let task = Task<Void, Never> { [weak self] in
            await self?.prepare(source: source, muted: muted, generation: generation)
        }
        loadingTask = task
        await task.value
        if self.generation == generation { loadingTask = nil }
    }

    func stop() {
        generation = UUID()
        loadingTask?.cancel()
        loadingTask = nil
        looperObservation = nil
        currentItemObservation = nil
        itemStatusObservation = nil
        playbackObservation = nil
        looper?.disableLooping()
        looper = nil
        player?.pause()
        player?.removeAllItems()
        player = nil
        isReadyForPlayback = false
        hasFailed = false
        loadedSource = nil
    }

    private func prepare(source: String, muted: Bool, generation: UUID) async {
        guard let url = await MatrixMedia.temporaryFile(for: source, fileExtension: "mp4") else {
            fail(generation)
            return
        }
        do {
            try Task.checkCancellation()
            let asset = AVURLAsset(url: url)
            guard try await asset.load(.isPlayable) else {
                fail(generation)
                return
            }
            try Task.checkCancellation()
            guard self.generation == generation else { return }
            let player = AVQueuePlayer()
            player.isMuted = muted
            let looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(asset: asset))
            self.looper = looper
            looperObservation = looper.observe(\.status) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.updateReadiness() }
            }
            // The looper swaps items, so follow each new item's status.
            currentItemObservation = player.observe(\.currentItem, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.observeCurrentItem() }
            }
            playbackObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.updateReadiness() }
            }
            self.player = player
            player.play()
        } catch is CancellationError {
            // A row that left the viewport can reuse its cached file next time.
        } catch {
            fail(generation)
        }
    }

    private func fail(_ generation: UUID) {
        if self.generation == generation { hasFailed = true }
    }

    private func observeCurrentItem() {
        itemStatusObservation = player?.currentItem?.observe(\.status, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.updateReadiness() }
        }
        updateReadiness()
    }

    private func updateReadiness() {
        guard let player, let looper else { return }
        // The queue drops items that fail, so a video that can't play on ends
        // as an empty queue rather than a failed item.
        let hasRunOut = player.items().isEmpty && (isReadyForPlayback || looper.status == .failed)
        if player.status == .failed || player.currentItem?.status == .failed || hasRunOut {
            if !hasFailed {
                let error = player.currentItem?.error ?? looper.error ?? player.error
                logger.error("Video stopped playing: \(String(describing: error), privacy: .public)")
            }
            hasFailed = true
            isReadyForPlayback = false
        } else if player.currentItem?.status == .readyToPlay, player.timeControlStatus == .playing {
            isReadyForPlayback = true
        }
    }
}
